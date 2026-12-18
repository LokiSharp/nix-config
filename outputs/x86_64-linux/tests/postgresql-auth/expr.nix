{ lib, outputs, ... }:
let
  config = outputs.nixosConfigurations.Server-NixOS.config;
  db = config.services.postgresql;
  gitea = config.services.gitea;
  exporter = config.services.prometheus.exporters.postgres;
  service = config.systemd.services.prometheus-postgres-exporter;
  lines = lib.splitString "\n" db.authentication;
  hasRule = rule: lib.any (line: builtins.match rule line != null) lines;
in
{
  guardedBackup =
    let
      backup = config.systemd.services.postgresqlBackup;
    in
    backup.unitConfig.AssertPathIsMountPoint == "/data/backups"
    && backup.unitConfig.RequiresMountsFor == [ "/data/backups" ]
    && backup.serviceConfig.User == "postgres"
    && backup.serviceConfig.UMask == "0077"
    && config.systemd.timers.postgresqlBackup.timerConfig.Persistent
    && builtins.elem "postgresqlBackup.timer" config.deployment.healthChecks.requiredUnits;
  noTrust = !lib.any (line: builtins.match ".*[[:space:]]trust([[:space:]].*)?" line != null) lines;
  socketPeer = hasRule "local +all +all +peer +map=superuser_map";
  loopbackScram = lib.all (addr: hasRule "host +all +all +${addr} +scram-sha-256") [
    "127[.]0[.]0[.]1/32"
    "::1/128"
  ];
  replicationDisabled = hasRule "local +replication +all +reject" && hasRule "host +replication +all +all +reject";
  giteaPeer = gitea.settings.database.HOST == "/run/postgresql"
    && gitea.settings.database.USER == gitea.user
    && !(config.sops.secrets ? gitea-db-password);
  exporterPeer = !exporter.runAsLocalSuperUser
    && exporter.user == "postgres-exporter"
    && lib.hasInfix "user=postgres-exporter dbname=postgres host=/run/postgresql" exporter.dataSourceName
    && !(lib.hasInfix "postgres-exporter" db.identMap);
  exporterRole = lib.any (role: role.name == exporter.user && !role.ensureClauses.superuser) db.ensureUsers
    && lib.hasInfix ''GRANT pg_monitor TO "postgres-exporter"'' config.systemd.services.postgresql-setup.script
    && builtins.elem "postgresql-setup.service" service.after
    && builtins.elem "postgresql-setup.service" service.requires;
}
