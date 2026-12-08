{ lib, outputs, ... }:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (_: {
  llmnrDisabled = true;
  nodeExporterEnabled = true;
  exportersNotGloballyOpen = true;
  serverScrapeBeforeDrop = true;
  nodeFirewallClosed = true;
  smartctlFirewallClosed = true;
})
