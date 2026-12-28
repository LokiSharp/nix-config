{ lib, outputs, ... }:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (_: {
  distinctKeys = true;
  adminKeyTypes = true;
  datedAdminKeys = true;
  dailyUserKeys = true;
  rootUsesOnlyAdminKeys = true;
  dedicatedKeys = true;
  clientIdentity = true;
  normalUser = true;
  noExtraGroups = true;
  keyOnlyLogin = true;
  dedicatedShell = true;
  notNixTrusted = true;
  rootOnlyNixTrust = true;
  oneSudoCommand = true;
  helperOnly = true;
  skipsUserActivation = true;
  skipsVscodeWatcher = true;
})
