{ config
, lib
, myvars
, pkgs
, ...
}:

with lib;

let
  cfg = config.modules.base.hardening;
  auditRules = import ./audit-rules {
    inherit
      config
      lib
      myvars
      pkgs
      ;
  };
  auditRulesFile = pkgs.writeText "audit-local.rules" ''
    ${lib.concatStringsSep "\n" auditRules}
  '';
  auditctl = lib.getExe' pkgs.audit "auditctl";
in
{
  config = mkIf (cfg.enable && cfg."stage-1".enable) (mkMerge [
    (mkIf cfg."stage-1".auditd.enable {
      # Security Auditing
      security = {
        auditd = {
          enable = true;
          settings = {
            # Bound local audit log usage while retaining enough history for
            # incident review. max_log_file is measured in MiB.
            max_log_file = 64;
            num_logs = 10;
            max_log_file_action = "ROTATE";

            # Warn before the persistent log filesystem becomes critically full.
            # Keep the host available at the final threshold, but stop auditd from
            # consuming the remaining space.
            space_left = "10%";
            space_left_action = "SYSLOG";
            admin_space_left = "5%";
            admin_space_left_action = "SUSPEND";
            disk_full_action = "SUSPEND";
            disk_error_action = "SYSLOG";
          };
          # The filter plugin is disabled by default. Its generated argument line
          # exceeds auditd's parser limit when it contains Nix store paths.
          plugins.filter.args = mkForce null;
        };
        audit = {
          rules = auditRules;
          # Keep audit enabled from early boot, but avoid the NixOS audit rules
          # loader when no rules are configured. It reloads control parameters like
          # -b at switch time, which can fail once audit is already active.
          enable = mkForce false;
        };
      };
      boot.kernelParams = [
        "audit=1"
        "audit_backlog_limit=${toString cfg."stage-1".auditd.backlogLimit}"
      ];
      environment.systemPackages = [ pkgs.audit ];
      deployment.healthChecks.requiredUnits = [ "auditd" "audit-metrics.timer" ];
      systemd = {
        timers.audit-metrics = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "1min";
            OnUnitActiveSec = "1min";
            AccuracySec = "10s";
          };
        };
        services.audit-metrics = {
          description = "Collect kernel audit counters for node_exporter";
          after = [ "auditd.service" ];
          serviceConfig = {
            Type = "oneshot";
            CapabilityBoundingSet = [ "CAP_AUDIT_CONTROL" ];
            NoNewPrivileges = true;
          };
          script = ''
            set -euo pipefail
            cd /var/lib/prometheus-node-exporter/textfile
            tmp=$(mktemp .audit.XXXXXXXX)
            trap 'rm -f "$tmp"' EXIT
            ${auditctl} -s | ${pkgs.gawk}/bin/awk '
              /^(lost|backlog|backlog_limit) [0-9]+$/ {
                print "host_audit_" $1, $2
                count++
              }
              END { if (count != 3) exit 1 }
            ' > "$tmp"
            chmod 0644 "$tmp"
            mv -fT "$tmp" audit.prom
          '';
        };
      };
      systemd.services.audit-rules-local = {
        description = "Load local audit rules";
        wantedBy = [ "sysinit.target" ];
        after = [ "suid-sgid-wrappers.service" ];
        before = [
          "sysinit.target"
          "shutdown.target"
        ];
        conflicts = [ "shutdown.target" ];
        restartIfChanged = false;
        reloadIfChanged = true;
        unitConfig = {
          DefaultDependencies = false;
          ConditionVirtualization = "!container";
          ConditionKernelCommandLine = [
            "!audit=0"
            "!audit=off"
          ];
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = pkgs.writeShellScript "load-audit-rules" ''
            ${auditctl} -D
            ${auditctl} -R ${auditRulesFile}
          '';
          ExecReload = pkgs.writeShellScript "reload-audit-rules" ''
            ${auditctl} -D
            ${auditctl} -R ${auditRulesFile}
          '';
        };
      };
    })

    (mkIf cfg."stage-1".sysctl.enable {
      # Sysctl Tweaks
      boot.kernel.sysctl = {
        # Hide kernel symbols from unprivileged users
        "kernel.kptr_restrict" = mkForce 2;

        # Restrict dmesg access to root
        "kernel.dmesg_restrict" = mkForce 1;

        # Enable ASLR
        "kernel.randomize_va_space" = mkForce 2;

        # Panic on oops
        "kernel.panic_on_oops" = mkForce 1;

        # Network hardening
        "net.ipv4.conf.all.rp_filter" = mkDefault 0;
        "net.ipv4.conf.default.rp_filter" = mkDefault 0;
        "net.ipv4.conf.all.accept_source_route" = mkDefault 0;
        "net.ipv4.conf.default.accept_source_route" = mkDefault 0;
        "net.ipv4.conf.all.accept_redirects" = mkDefault 0;
        "net.ipv4.conf.default.accept_redirects" = mkDefault 0;
        "net.ipv4.conf.all.secure_redirects" = mkDefault 0;
        "net.ipv4.conf.default.secure_redirects" = mkDefault 0;
        "net.ipv4.conf.all.send_redirects" = mkDefault 0;
        "net.ipv4.conf.default.send_redirects" = mkDefault 0;
        "net.ipv4.icmp_echo_ignore_broadcasts" = mkDefault 1;

        # IPv6 hardening
        "net.ipv6.conf.all.accept_source_route" = mkDefault 0;
        "net.ipv6.conf.default.accept_source_route" = mkDefault 0;
        "net.ipv6.conf.all.accept_redirects" = mkDefault 0;
        "net.ipv6.conf.default.accept_redirects" = mkDefault 0;
      };
    })
  ]);
}
