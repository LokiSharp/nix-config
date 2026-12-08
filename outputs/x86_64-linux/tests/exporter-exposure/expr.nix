{ lib
, mylib
, outputs
, ...
}:

let
  serverSlk = mylib.hosts.server-nixos.networks.slk-net.IPv4;
  serverTailscale = "100.64.1.250";
  established = "ct state {established, related} accept";
in
lib.mapAttrs
  (
    _name: system:
    let
      inherit (system) config;
      exporters = config.services.prometheus.exporters;
      ports = lib.unique (
        lib.optional exporters.node.enable exporters.node.port
        ++ lib.optional exporters.smartctl.enable exporters.smartctl.port
      );
      portSet = lib.concatStringsSep ", " (map toString ports);
      slkAccept = ''iifname "zt-slk0" ip saddr ${serverSlk} tcp dport { ${portSet} } accept'';
      tailscaleAccept = ''iifname "tailscale0" ip saddr ${serverTailscale} tcp dport { ${portSet} } accept'';
      dropRule = "tcp dport { ${portSet} } drop";
      ruleset = config.networking.nftables.tables.filter.content;
      beforeEstablished = lib.head (lib.splitString established ruleset);
      globallyClosed = port: !(builtins.elem port config.networking.firewall.allowedTCPPorts);
    in
    {
      llmnrDisabled = config.services.resolved.settings.Resolve.LLMNR == "no";
      nodeExporterEnabled = exporters.node.enable;
      exportersNotGloballyOpen = lib.all globallyClosed ports;
      serverScrapeBeforeDrop =
        lib.all (rule: lib.hasInfix rule beforeEstablished) [ slkAccept tailscaleAccept dropRule ]
        && lib.all
          (
            rule:
            lib.stringLength (lib.head (lib.splitString rule beforeEstablished))
            < lib.stringLength (lib.head (lib.splitString dropRule beforeEstablished))
          ) [ slkAccept tailscaleAccept ];
      nodeFirewallClosed = exporters.node.openFirewall == false;
      smartctlFirewallClosed = !exporters.smartctl.enable || exporters.smartctl.openFirewall == false;
    }
  )
  outputs.nixosConfigurations
