{ lib, outputs, ... }:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (_: {
  dropsInvalidTraffic = true;
  allowsEstablishedTraffic = true;
  terminalDefaultDrop = true;
  noUnconditionalAccept = true;
  noBlanketZerotierAccess = true;
  dn42Scoped = true;
  noBlanketTailscaleAccess = true;
  tailscaleDirectPortOpen = true;
  lokiNetScoped = true;
  podmanScoped = true;
  preservesDynamicTables = true;
})
