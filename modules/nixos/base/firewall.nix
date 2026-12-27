{ mylib
, config
, lib
, ...
}:
let
  configLib = mylib.withConfig config;
  inherit (config.networking.nftables) earlyInputRules earlyForwardRules;
  beforeDefaults = rules: lib.optionalString (rules != "") (lib.trim rules + "\n    ");
  # Apply these drops before established traffic and all service-specific
  # accepts. Interface names also cover changing IPv6 prefixes.
  forwardGuards = lib.concatStringsSep "\n    " (
    [ "ct state invalid drop" ]
    ++ lib.concatMap
      (iface: [
        ''iifname "${iface}" counter drop''
        ''oifname "${iface}" counter drop''
      ])
      config.networking.nftables.localOnlyInterfaces
  );
  exporters = config.services.prometheus.exporters;
  monitoringPorts = lib.unique (
    lib.optional exporters.node.enable exporters.node.port
    ++ lib.optional exporters.smartctl.enable exporters.smartctl.port
  );
  monitoringPortSet = lib.concatStringsSep ", " (map toString monitoringPorts);
  # Server-NixOS is the only remote scraper. SLK comes from the host index.
  # The Tailscale address is this node's stable tailnet IPv4.
  serverSlk = mylib.hosts.server-nixos.networks.slk-net.IPv4;
  serverTailscale = "100.64.1.250";
in
{
  options.networking.nftables = {
    earlyInputRules = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Interface restrictions before generic established, ICMP and service accepts.";
    };
    earlyForwardRules = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Interface restrictions after local-only drops and before state and routing accepts.";
    };
    localOnlyInterfaces = lib.mkOption {
      type = lib.types.listOf (lib.types.strMatching "[a-zA-Z0-9_.-]{1,15}");
      default = [ ];
      description = ''
        Interfaces for host traffic only. Block forwarding in both directions
        and exclude routes through these interfaces from SLK OSPF exports.
      '';
    };
    extraInputRules = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = ''
        Extra inet filter input rules inserted before the default drop.
        Service modules should set this instead of opening a separate table.
      '';
    };
    extraForwardRules = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = ''
        Extra inet filter forward rules inserted before the default drop.
        Service modules should set this instead of opening a separate table.
      '';
    };
  };

  config = {
    networking.firewall.enable = lib.mkDefault false;

    networking.nftables = {
      enable = configLib.this.features.firewall.enable;
      # Only replace the table managed here. Flushing the complete ruleset also
      # removes dynamic NAT tables installed by Podman/Netavark.
      flushRuleset = false;
      tables.filter = {
        family = "inet";
        content = ''
          # Check out https://wiki.nftables.org/ for better documentation.
          # Block all incoming connections traffic except SSH and "ping".
          chain input {
              type filter hook input priority 0;

              # Drop routing loops between ZeroTier and Tailscale
              iifname "tailscale0" oifname "zt-slk0" drop
              iifname "zt-slk0" oifname "tailscale0" drop
              iifname "tailscale0" udp dport 9993 drop
              iifname "zt-slk0" udp dport 41641 drop

              # accept any localhost traffic
              iifname lo accept

              # Only Server-NixOS may read exporter metrics remotely, and only
              # from its own SLK or Tailscale address. Keep these ahead of
              # established traffic and any interface-wide accepts.
              ${lib.optionalString (monitoringPorts != [ ]) ''
                iifname "zt-slk0" ip saddr ${serverSlk} tcp dport { ${monitoringPortSet} } accept
                iifname "tailscale0" ip saddr ${serverTailscale} tcp dport { ${monitoringPortSet} } accept
                tcp dport { ${monitoringPortSet} } drop
              ''}

              ${beforeDefaults earlyInputRules}iifname dummy0 accept

              # accept traffic originated from us
              ct state {established, related} accept

              # ICMP
              # routers may also want: mld-listener-query, nd-router-solicit
              ip6 nexthdr icmpv6 icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } accept
              ip protocol icmp icmp type { destination-unreachable, router-advertisement, time-exceeded, parameter-problem } accept

              # allow "ping"
              ip6 nexthdr icmpv6 icmpv6 type echo-request accept
              ip protocol icmp icmp type echo-request accept

              # Accept ports defined in standard firewall options
              ${lib.optionalString (config.networking.firewall.allowedTCPPorts != [ ]) ''
                tcp dport { ${lib.concatStringsSep ", " (map toString config.networking.firewall.allowedTCPPorts)} } accept
              ''}
              ${lib.optionalString (config.networking.firewall.allowedUDPPorts != [ ]) ''
                udp dport { ${lib.concatStringsSep ", " (map toString config.networking.firewall.allowedUDPPorts)} } accept
              ''}

              ${config.networking.nftables.extraInputRules}

              # count and drop any other traffic
              counter drop
          }

          # Allow all outgoing connections.
          chain output {
            type filter hook output priority 0;
            accept
          }

          chain forward {
              type filter hook forward priority 0;

              # Drop routing loops between ZeroTier and Tailscale
              iifname "tailscale0" oifname "zt-slk0" drop
              iifname "zt-slk0" oifname "tailscale0" drop

              ${forwardGuards}
              ${beforeDefaults earlyForwardRules}ct state { established, related } accept

              ${config.networking.nftables.extraForwardRules}

              # Default-deny any forwarded traffic not allowed above.
              counter drop
          }
        '';
      };
    };

    deployment.healthChecks.requiredUnits = lib.optional config.networking.nftables.enable "nftables";
  };
}
