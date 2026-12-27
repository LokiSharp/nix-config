{ config, lib, myvars, ... }:
let
  inherit (config.networking.nftables) podmanInputRules podmanHttpsClients;
  inherit (myvars.networking) nonPublicIPv4 hostsAddr;
  uplink = hostsAddr.${config.networking.hostName}.iface;
  csv = lib.concatStringsSep ", ";
in
{
  options.networking.nftables = {
    podmanInputRules = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Explicit exceptions for containers connecting to services on their host.";
    };
    podmanHttpsClients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Fixed IPv4 addresses of containers that need outbound public HTTPS.";
    };
  };

  config.networking.nftables = lib.mkIf config.virtualisation.podman.enable {
    earlyInputRules = ''
      iifname "podman*" jump podman_input
    '';
    earlyForwardRules = ''
      iifname "podman*" jump podman_out
      ${lib.optionalString (podmanHttpsClients != [ ]) ''
        iifname "${uplink}" oifname "podman*" ip daddr { ${csv podmanHttpsClients} } ct direction reply ct state { established, related } accept
      ''}
      oifname "podman*" counter drop
    '';
    tables.filter.content = lib.mkBefore ''
      chain podman_input {
          ct state invalid counter drop
          # Netavark can renumber bridges. Require a return route on the
          # receiving bridge before trusting a container's fixed address.
          fib saddr . iif oif missing counter drop
          # Host-originated loopback port mappings return via input.
          ct direction reply ct state { established, related } accept
          ${podmanInputRules}
          counter drop
      }
      chain podman_out {
          fib saddr . iif oif missing counter drop
          ip daddr { ${csv nonPublicIPv4} } counter drop
          ${lib.optionalString (podmanHttpsClients != [ ]) ''
            oifname "${uplink}" ip saddr { ${csv podmanHttpsClients} } tcp dport 443 accept
          ''}
          counter drop
      }
    '';
  };
}
