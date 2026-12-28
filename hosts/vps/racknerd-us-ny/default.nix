{ mylib
, disko
, ...
}:
let
  hostName = "RackNerd-US-NY";
in
{
  imports = [
    disko.nixosModules.default
    ../disko-config/vps-disko-fs.nix
    ../impermanence.nix
  ]
  ++ map mylib.relativeToRoot [
    "modules/nixos/server/dn42.nix"
    "modules/nixos/server/bird"
    "modules/nixos/server/bind.nix"
    "modules/nixos/server/proxy.nix"
  ];

  modules.base.hardening = {
    # Leave room for the early boot burst before auditd attaches.
    "stage-1".auditd.backlogLimit = 4096;
    "stage-2".enforceProfiles = [
      "named"
      "bird"
      "caddy"
      "sing-box"
      "zerotierone"
      "tailscale"
    ];
  };

  systemd.network = {
    enable = true;
    links."10-wan-alias" = {
      matchConfig.OriginalName = "ens3";
      linkConfig.AlternativeName = "wan";
    };
    networks."20-wan" = {
      matchConfig.Name = "en*";
      networkConfig.DHCP = "yes";
    };
  };
  networking = {
    inherit hostName;
    useNetworkd = true;
  };

  modules.server.proxy = {
    enable = true;
  };

  system.stateVersion = "24.11"; # Did you read the comment?
}
