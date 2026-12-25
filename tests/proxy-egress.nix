{ proxyConfig }:
let
  service = proxyConfig.systemd.services.sing-box;
  nft = proxyConfig.networking.nftables;
in
{
  name = "proxy-egress";
  requiredFeatures.kvm = false;
  globalTimeout = 360;

  nodes.machine = { lib, pkgs, ... }: {
    virtualisation = {
      memorySize = 2048;
      vlans = [ ];
      qemu.networkingOptions = lib.mkForce [ "-nic none" ];
    };
    environment.systemPackages = [ pkgs.curl pkgs.iproute2 pkgs.openssl pkgs.python3 pkgs.util-linux ];
    # The template contains SOPS placeholders. All identities are generated
    # in the isolated guest before either endpoint starts.
    environment.etc."proxy-template.json".text = proxyConfig.sops.templates."sing-box.json".content;
    networking = {
      firewall.enable = false;
      useDHCP = false;
      hosts = {
        "203.0.114.2" = [ "public.test" ];
        "192.168.123.2" = [ "private.test" ];
      };
      nftables = {
        enable = true;
        inherit (nft) preCheckRuleset;
        tables.proxy_egress = { inherit (nft.tables.proxy_egress) family content; };
      };
    };
    services.resolved.enable = true;
    security.apparmor = {
      enable = true;
      policies.sing-box = { inherit (proxyConfig.security.apparmor.policies.sing-box) profile state; };
    };
    services.sing-box.enable = true;
    systemd.services.sing-box = {
      wantedBy = lib.mkForce [ ];
      inherit (service) after requires;
      unitConfig = { inherit (service.unitConfig) AssertFileNotEmpty; };
      serviceConfig = {
        inherit (service.serviceConfig)
          AmbientCapabilities CapabilityBoundingSet NoNewPrivileges
          RestrictAddressFamilies RestrictNamespaces;
        ExecStart = lib.mkForce service.serviceConfig.ExecStart;
      };
    };
  };

  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("python3 -u ${./proxy-egress.py}", timeout=240)
  '';
}
