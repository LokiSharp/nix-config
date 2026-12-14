{ lib, outputs, ... }:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (_: {
  dedicatedKeys = true;
  clientIdentity = true;
  normalUser = true;
  noExtraGroups = true;
  keyOnlyLogin = true;
  notNixTrusted = true;
  rootOnlyNixTrust = true;
  oneSudoCommand = true;
  helperOnly = true;
  skipsUserActivation = true;
  skipsVscodeWatcher = true;
})
