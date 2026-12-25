{ lib, outputs, ... }:
let
  check = _: system:
    let
      inherit (system) config;
      enabled = config.services.sing-box.enable;
      table = config.networking.nftables.tables.proxy_egress or null;
      unit = config.systemd.services.sing-box;
      svc = unit.serviceConfig;
      caps = [ "" "CAP_NET_BIND_SERVICE" ];
      policy = config.security.apparmor.policies.sing-box;
      template = builtins.fromJSON config.sops.templates."sing-box.json".content;
      rules = template.route.rules;
      blocked = (lib.last rules).ip_cidr;
    in
    {
      inherit enabled;
      scopedFirewall =
        if !enabled then
          table == null
        else
          table.enable && table.family == "inet"
          && lib.hasInfix ''meta skuid "sing-box" jump proxy_out'' table.content
          && lib.hasInfix "ip6 daddr @home6 counter reject" table.content
          && unit.unitConfig.AssertFileNotEmpty == "/var/lib/sing-box-egress/home-v6.nft"
          && builtins.elem "nftables.service" unit.requires
          && builtins.elem "nftables.service" unit.after;
      protectedNetworks = !enabled || (
        map (r: r.action) rules == [ "resolve" "reject" ]
          && lib.all (prefix: builtins.elem prefix blocked && lib.hasInfix prefix table.content) [
          "10.0.0.0/8"
          "100.64.0.0/10"
          "127.0.0.0/8"
          "169.254.0.0/16"
          "172.16.0.0/12"
          "192.168.0.0/16"
          "198.18.0.0/15"
          "2a0e:aa07:e220::/44"
          "fc00::/7"
          "fe80::/10"
        ]
      );
      bindOnly = !enabled || (
        svc.User == "sing-box" && svc.NoNewPrivileges
          && svc.AmbientCapabilities == caps && svc.CapabilityBoundingSet == caps
          && policy.state == "enforce"
          && !(lib.hasInfix "capability net_admin," policy.profile)
          && !(lib.hasInfix "capability net_raw," policy.profile)
      );
    };
in
lib.mapAttrs check outputs.nixosConfigurations
