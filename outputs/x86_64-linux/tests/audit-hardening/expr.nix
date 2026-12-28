{ lib, outputs, ... }:
lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (
  name:
  let
    config = outputs.nixosConfigurations.${name}.config;
    kernelParams = config.boot.kernelParams;
    backlog = if builtins.elem name [ "RackNerd-US-NY" "OVH-CA-EAST-BHS" ] then 4096 else 1024;
    systemdExe = "${config.systemd.package}/lib/systemd/systemd";
    systemdSyscallExclusion =
      "-a never,exit -F arch=b64 -S mount,umount2,fsopen,fsconfig,fsmount,fspick,open_tree,move_mount,mount_setattr,unshare,setns -F exe=${systemdExe}";
  in
  {
    auditMetrics = builtins.elem "audit-metrics.timer" config.deployment.healthChecks.requiredUnits;
    auditdEnabled = config.security.auditd.enable;
    kernelAuditEnabled = builtins.elem "audit=1" kernelParams;
    auditBacklogLimitConfigured =
      lib.filter (lib.hasPrefix "audit_backlog_limit=") kernelParams == [ "audit_backlog_limit=${toString backlog}" ];
    localAuditRulesServiceEnabled = config.systemd.services.audit-rules-local.enable;
    systemdSessionSetupExcluded =
      builtins.elem systemdSyscallExclusion config.security.audit.rules;
  }
)
