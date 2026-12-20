{ lib
, mylib
, disko
, ...
}:
let
  hostName = "MoeDove-TPE";
  peeringNetwork = interface: address: {
    inherit address;
    matchConfig.Name = interface;
    networkConfig = {
      DHCP = "no";
      IPv6AcceptRA = false;
      LinkLocalAddressing = "no";
      LLMNR = false;
      MulticastDNS = false;
    };
    linkConfig.RequiredForOnline = false;
  };
  peeringSysctl = interface: {
    "net.ipv4.conf.${interface}.arp_filter" = 1;
    "net.ipv4.conf.${interface}.arp_ignore" = 1;
    "net.ipv4.conf.${interface}.arp_announce" = 1;
    "net.ipv6.conf.${interface}.autoconf" = 0;
    "net.ipv6.conf.${interface}.accept_ra" = 0;
    "net.ipv6.conf.${interface}.router_solicitations" = 0;
    "net.ipv4.neigh.${interface}.base_reachable_time_ms" = 14400000;
    "net.ipv6.neigh.${interface}.base_reachable_time_ms" = 14400000;
  };
in
{
  imports = [
    disko.nixosModules.default
    ../disko-config/vps-disko-fs.nix
    ../impermanence.nix
    ./loki-net.nix
  ]
  ++ map mylib.relativeToRoot [
    "modules/nixos/server/dn42.nix"
    "modules/nixos/server/loki-net.nix"
    "modules/nixos/server/bird"
    "modules/nixos/server/bind.nix"
    "modules/nixos/server/proxy.nix"
  ];

  modules.base.hardening."stage-2".enforceProfiles = [
    "named"
    "bird"
    "caddy"
    "sing-box"
    "zerotierone"
    "tailscale"
  ];

  disko.devices.disk.main.device = lib.mkForce "/dev/sda";

  systemd.network = {
    enable = true;
    links = {
      "10-wan-alias" = {
        matchConfig.OriginalName = "ens18";
        linkConfig.AlternativeName = "wan";
      };
    };
    networks = {
      "20-wan" = {
        matchConfig.Name = "ens18";
        address = [
          "23.175.25.121/24"
          "2a13:a5c3:3130::121/64"
        ];
        routes = [
          { Gateway = "23.175.25.1"; }
          {
            Gateway = "2a13:a5c3:3130::1";
            GatewayOnLink = true;
          }
        ];
        linkConfig.RequiredForOnline = "routable";
      };
      "20-wan-chief" = peeringNetwork "ens19" [
        "113.21.83.178/30"
        "2405:7e00:1:7408:113:21:83:176/126"
      ];
      "20-wan-tpix" = peeringNetwork "ens20" [
        "203.163.223.106/23"
        "2406:d400:1:133:203:163:223:106/111"
      ];
    };
  };

  boot.kernel.sysctl = peeringSysctl "ens19" // peeringSysctl "ens20";

  networking = {
    inherit hostName;
    useNetworkd = true;
  };

  modules.server.proxy = {
    enable = true;
  };

  system.stateVersion = "24.11"; # Did you read the comment?
}
