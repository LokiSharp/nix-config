{ lib, outputs, ... }:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (_: {
  dropsInvalidTraffic = true;
  allowsEstablishedTraffic = true;
  terminalDefaultDrop = true;
  noUnconditionalAccept = true;
  localOnlyBeforeAccept = true;
  localRoutesNotExported = true;
  noBlanketZerotierAccess = true;
  managementSshIsolation = true;
  ibgpIngressMatchesPeers = true;
  slkOspfAllowed = true;
  slkRoutedForward = true;
  dn42Scoped = true;
  dn42PeerRules = true;
  noBlanketTailscaleAccess = true;
  tailscaleDirectPortOpen = true;
  lokiNetScoped = true;
  podmanScoped = true;
  preservesDynamicTables = true;
})
