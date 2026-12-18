{ lib, outputs, ... }:
lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (_: {
  auditMetrics = true;
  auditdEnabled = true;
  kernelAuditEnabled = true;
  auditBacklogLimitConfigured = true;
  localAuditRulesServiceEnabled = true;
  systemdSessionSetupExcluded = true;
})
