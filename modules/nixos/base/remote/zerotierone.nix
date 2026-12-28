{ mylib
, config
, lib
, ...
}:
let
  configLib = mylib.withConfig config;

  slk-net = "b1078f34eb000001";
  interfaceName = "zt-slk0";

  isEnabled = configLib.this.features.zerotier.enable;
in
{
  services.zerotierone = {
    enable = isEnabled;
    joinNetworks = [ slk-net ];
    localConf = {
      settings = {
        interfacePrefixBlacklist = [
          "tailscale0"
          "dummy0"
          "ens19"
          "ens20"
        ];
      };
    };
  };

  # ssh-ingress.nix limits new SLK SSH connections to home sources. Web ports, ICMP,
  # and UDP 9993 stay open through the shared firewall. Exporter ports are
  # limited to Server-NixOS on this interface. Hosts that run BIRD allow
  # OSPF and forwarded SLK routes separately.

  deployment.healthChecks.requiredUnits = lib.optional isEnabled "zerotierone";

  systemd.services.zerotierone.preStart = lib.mkIf isEnabled ''
    mkdir -p /var/lib/zerotier-one
    echo "${slk-net}=${interfaceName}" > /var/lib/zerotier-one/devicemap
  '';
}
