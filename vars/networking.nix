{ lib }:
rec {
  mainGateway = "192.168.0.1";
  defaultGateway = "192.168.0.1";
  nameservers = [
    "192.168.0.1"
  ];
  prefixLength = 24;

  hostsAddr = {
    VM-NixOS = {
      iface = "enp6s18";
      ipv4 = "192.168.0.11";
    };
    Server-NixOS = {
      # Primary name from systemd's slot policy. enp6s18 is only an altname,
      # and nft iifname does not match altnames.
      iface = "ens18";
      ipv4 = "192.168.0.12";
    };
    Test-NixOS = {
      # Primary name from systemd's slot policy. enp6s18 is only an altname,
      # and nft iifname does not match altnames.
      iface = "ens18";
      ipv4 = "192.168.0.13";
    };
  };

  hostsInterface = lib.attrsets.mapAttrs
    (_key: val: {
      interfaces."${val.iface}" = {
        useDHCP = false;
        ipv4.addresses = [
          {
            inherit prefixLength;
            address = val.ipv4;
          }
        ];
      };
    })
    hostsAddr;

  ssh = {
    # define the host alias for remote builders
    # this config will be written to /etc/ssh/ssh_config
    # ''
    #   Host <name>
    #     HostName <ipAddr>
    #     Port 22
    #   ...
    # '';
    extraConfig = lib.attrsets.foldlAttrs
      (
        acc: host: val:
          acc
          + ''
            Host ${host}
              HostName ${val.ipv4}
              Port 22
          ''
      ) ""
      hostsAddr;

    # define the host key for remote builders so that nix can verify all the remote builders
    # this config will be written to /etc/ssh/ssh_known_hosts
    knownHosts =
      # Update only the values of the given attribute set.
      #
      #   mapAttrs
      #   (name: value: ("bar-" + value))
      #   { x = "a"; y = "b"; }
      #     => { x = "bar-a"; y = "bar-b"; }
      lib.attrsets.mapAttrs
        (host: value: {
          hostNames = [
            host
            hostsAddr.${host}.ipv4
          ];
          inherit (value) publicKey;
        })
        { };
  };
}
