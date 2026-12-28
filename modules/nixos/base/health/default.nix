{ config
, lib
, mylib
, myvars
, pkgs
, ...
}:

let
  checks = config.deployment.healthChecks;
  host = (mylib.withConfig config).this;
  rootActions = [ "journal" ]
    ++ lib.optional (builtins.elem "auditd" checks.requiredUnits) "audit-status"
    ++ lib.optional config.services.bird.enable "bird-protocols"
    ++ lib.optional config.services.zerotierone.enable "zerotier-status"
    ++ lib.optional config.services.postgresql.enable "postgresql";

  # Keep privileged probes behind one fixed, sudo-approved entry point.
  utilsNu = mylib.relativeToRoot "utils.nu";
  rootHelper = pkgs.writeShellApplication {
    name = "deployment-health-root";
    inheritPath = false;
    runtimeInputs = [
      pkgs.audit
      pkgs.coreutils
      pkgs.nushell
      pkgs.systemd
      pkgs.util-linux
    ]
    ++ lib.optionals config.services.bird.enable [ config.services.bird.package ]
    ++ lib.optionals config.services.zerotierone.enable [ config.services.zerotierone.package ]
    ++ lib.optionals config.services.postgresql.enable [ config.services.postgresql.package ];
    text = ''
      if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
        echo "usage: deployment-health-root ACTION [SINCE_MINUTES]" >&2
        exit 2
      fi

      action="''${1:-}"
      since_minutes="''${2:-15}"

      case "$action" in
        ${lib.concatStringsSep "|" rootActions})
          ;;
        *)
          echo "unsupported root health-check action: $action" >&2
          exit 2
          ;;
      esac

      if ! [[ "$since_minutes" =~ ^[1-9][0-9]{0,3}$ ]]; then
        echo "since_minutes must be a positive integer" >&2
        exit 2
      fi

      if [ "$since_minutes" -lt 1 ] || [ "$since_minutes" -gt 1440 ]; then
        echo "since_minutes must be between 1 and 1440" >&2
        exit 2
      fi

      ${lib.optionalString (checks.zerotierMemberCheck != null) ''
        if [[ "$action" == zerotier-status ]]; then
          timeout -k 2s 15s runuser -u zerotierone-controller -- ${lib.getExe checks.zerotierMemberCheck}
        fi
      ''}export DEPLOYMENT_HEALTH_ACTION="$action"
      export DEPLOYMENT_HEALTH_SINCE_MINUTES="$since_minutes"
      # shellcheck disable=SC2016
      exec nu --no-config-file -c 'use ${utilsNu} *; deployment-health-root $env.DEPLOYMENT_HEALTH_ACTION --since-minutes ($env.DEPLOYMENT_HEALTH_SINCE_MINUTES | into int)'
    '';
  };
  healthShell = lib.getExe (import ./ssh-command.nix {
    inherit lib pkgs checks rootActions;
    inherit (host.networks.dn42) anycastDns;
    helper = lib.getExe rootHelper;
    sudo = "${config.security.wrapperDir}/sudo";
  });
in
{
  options.deployment.healthChecks = {
    zerotierMemberCheck = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Read-only controller membership check included in the fixed zerotier-status probe.";
    };

    requiredUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Systemd units that must be active after deployment.";
    };

    requiredBirdProtocols = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Internal BIRD protocols that must be present and healthy after deployment.";
    };

    httpProbes = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example.gitea = "http://127.0.0.1:3000/api/healthz";
      description = "HTTP health-check URLs keyed by their systemd unit name.";
    };
  };

  config = {
    assertions = [
      {
        assertion = lib.all
          (url: builtins.match "https?://(127[.]0[.]0[.]1|localhost|[[]::1[]])(:[0-9]+)?/[^[:space:]]*" url != null)
          (builtins.attrValues checks.httpProbes);
        message = "Deployment HTTP probes must use a loopback URL.";
      }
    ];

    deployment.healthChecks.requiredUnits =
      lib.optional config.systemd.network.enable "systemd-networkd"
      ++ lib.optional config.services.resolved.enable "systemd-resolved";

    users.groups.${myvars.healthcheckUsername} = { };
    users.users.${myvars.healthcheckUsername} = {
      isNormalUser = true;
      group = myvars.healthcheckUsername;
      home = "/var/lib/${myvars.healthcheckUsername}";
      createHome = true;
      # sshd invokes the login shell with -c. A dedicated executable avoids
      # running an interactive shell or reading the account's shell startup files.
      shell = healthShell;
      openssh.authorizedKeys.keys = myvars.healthcheck.authorizedKeys;
    };

    services.openssh.extraConfig = lib.mkAfter ''
      Match User ${myvars.healthcheckUsername}
        AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u
        AuthenticationMethods publickey
        DisableForwarding yes
        PermitTTY no
        PermitTunnel no
        PermitUserRC no
        X11Forwarding no
        ForceCommand ${healthShell}
      Match all
    '';

    # The account only runs short-lived remote probes. Starting the generic
    # per-user NixOS activation can delay or fail its first SSH login.
    systemd.user.services.nixos-activation.unitConfig.ConditionUser = lib.mkForce [
      "!@system"
      "!${myvars.healthcheckUsername}"
    ];

    environment.systemPackages = [ rootHelper ];

    security.sudo.extraRules = [
      {
        users = [ myvars.healthcheckUsername ];
        runAs = "root";
        commands = [
          {
            command = "${rootHelper}/bin/deployment-health-root";
            options = [ "NOPASSWD" "NOSETENV" ];
          }
        ];
      }
    ];
  };
}
