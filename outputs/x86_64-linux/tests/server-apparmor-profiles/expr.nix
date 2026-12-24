{ lib, outputs, ... }:
let
  config = outputs.nixosConfigurations.Server-NixOS.config;
in
{
  enforceProfiles = config.modules.base.hardening."stage-2".enforceProfiles;
  monitoringProcessMetrics = lib.all
    (
      name:
      let
        policy = config.security.apparmor.policies.${name};
      in
      policy.state == "enforce"
      && lib.hasInfix "owner /proc/[0-9]*/{stat,io,limits} r," policy.profile
      && lib.hasInfix "owner /proc/[0-9]*/fd/ r," policy.profile
      && lib.hasInfix "/sys/fs/cgroup/system.slice/${name}.service/cpu.stat r," policy.profile
      && lib.hasInfix "/sys/fs/cgroup/system.slice/${name}.service/memory.max r," policy.profile
    )
    [ "victoriametrics" "vmalert" ];
}
