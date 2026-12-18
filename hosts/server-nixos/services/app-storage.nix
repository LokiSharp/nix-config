{ config
, lib
, options
, ...
}:
let
  mount = "/data/apps";
  consumers = [
    "caddy"
    "factorio"
    "gitea"
    "grafana"
    "podman-homepage"
    "podman-sub2api"
    "podman-sub2api-redis"
    "postgresql"
    "sub2api-db-setup"
    "sub2api-prepare"
    "victoriametrics"
  ];

  # Match the destination field only. Gitea quotes its paths.
  onApps = rule:
    builtins.match "[[:space:]]*[^[:space:]]+[[:space:]]+['\"]?${mount}(/.*|['\"]?([[:space:]].*)?)" rule != null;

  # Recover the merged list before 'apply' filters global boot/switch rules.
  rules = options.systemd.tmpfiles.rules;
  allRules = rules.type.merge rules.loc rules.definitionsWithLocations;
  appRules = config.environment.etc."app-storage.conf".source;
  prepare = "${config.systemd.package}/bin/systemd-tmpfiles --create --prefix=${mount} ${appRules}";
in
{
  options.systemd.tmpfiles.rules = lib.mkOption {
    apply = lib.filter (rule: !(onApps rule));
  };

  config = {
    environment.etc."app-storage.conf".text = lib.concatLines (lib.filter onApps allRules);

    # Avoid creating the home on the underlying tmpfs during user activation.
    users.users.grafana.createHome = lib.mkForce false;
    systemd.tmpfiles.rules = [
      "d ${mount}/grafana 0700 grafana grafana - -"
    ];

    deployment.healthChecks.requiredUnits = [ "app-storage-setup" ];
    systemd.services = {
      app-storage-setup = {
        description = "Prepare application directories on ${mount}";
        wantedBy = [ "multi-user.target" ];
        unitConfig = {
          RequiresMountsFor = [ mount ];
          AssertPathIsMountPoint = mount;
        };
        reloadIfChanged = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = prepare;
          ExecReload = prepare;
        };
      };
    } // lib.genAttrs consumers (_: {
      requires = [ "app-storage-setup.service" ];
      after = [ "app-storage-setup.service" ];
      # Preserve PostgreSQL's versioned path and Sub2API's container storage.
      unitConfig.RequiresMountsFor = lib.mkDefault [ mount ];
    });
  };
}
