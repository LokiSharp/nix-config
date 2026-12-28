{ lib, mylib, myvars, self, ... }:
let
  identity = file: {
    IdentityFile = "~/.ssh/${file}";
    IdentitiesOnly = true;
    ForwardAgent = false;
  };
  admin = file: identity file // { HostKeyAlgorithms = "^ssh-mldsa44-ed25519"; };
  ed25519 = identity "id_ed25519";

  homeHosts = lib.mapAttrsToList
    (name: addr: {
      "${name} ${lib.toLower name} ${addr.ipv4}" = admin "id_mldsa44_ed25519" // {
        HostName = addr.ipv4;
      };
      "rescue-${name} rescue-${lib.toLower name}" = ed25519 // {
        HostName = addr.ipv4;
        ControlPath = "none";
      };
    })
    myvars.networking.hostsAddr;

  vpsHosts = map
    (name:
      let
        host = mylib.hosts.${lib.toLower name};
        inherit ((self.colmena.${name} { inherit name; }).deployment) targetHost targetPort;
        addresses = lib.filter (ip: ip != "") [
          host.public.IPv4
          host.public.IPv6
          host.public.IPv6Alt
        ] ++ lib.optionals host.features.zerotier.enable [
          host.networks.slk-net.IPv4
          host.networks.slk-net.IPv6
        ];
        vps = admin "id_mldsa44_ed25519_vps" // { Port = targetPort; };
      in
      {
        "${name} ${lib.toLower name}" = vps // { HostName = targetHost; };
        ${lib.concatStringsSep " " ([ targetHost ] ++ addresses)} = vps;
        "rescue-${name} rescue-${lib.toLower name} rescue-${targetHost}" = identity "id_ed25519_vps" // {
          HostName = targetHost;
          Port = targetPort;
          ControlPath = "none";
        };
      })
    (lib.filter (name: mylib.hosts.${lib.toLower name}.kind == "vps") (builtins.attrNames self.nixosConfigurations));
in
{
  services.ssh-agent = {
    enable = true;
    defaultMaximumIdentityLifetime = 8 * 60 * 60;
  };

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;

    settings = lib.mergeAttrsList (homeHosts ++ vpsHosts) // {
      "github.com gitlab.com bitbucket.com bitbucket.org" = ed25519;
      "*".AddKeysToAgent = "yes";
    };
  };
}
