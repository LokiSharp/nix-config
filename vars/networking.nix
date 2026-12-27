{ lib }:
rec {
  mainGateway = "192.168.0.1";
  defaultGateway = "192.168.0.1";
  nameservers = [
    "192.168.0.1"
  ];
  prefixLength = 24;

  # Protected destinations shared by the proxy and container egress rules.
  nonPublicIPv4 = [
    "0.0.0.0/8"
    "10.0.0.0/8"
    "100.64.0.0/10" # Tailscale and shared address space
    "127.0.0.0/8"
    "169.254.0.0/16" # includes link-local cloud metadata
    "172.16.0.0/12" # includes DN42
    "192.0.0.0/24"
    "192.0.2.0/24"
    "192.168.0.0/16"
    "198.18.0.0/15" # includes SLK
    "198.51.100.0/24"
    "203.0.113.0/24"
    "224.0.0.0/4"
    "240.0.0.0/4"
  ];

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
