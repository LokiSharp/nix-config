{ config
, pkgs
, lib
, myvars
, ...
}:
let
  inherit (myvars) username;
  exporter = "postgres-exporter";

  user = "postgres"; # postgresql's default system user
  package = pkgs.postgresql_18;
  dataDir = "/data/apps/postgresql/${package.psqlSchema}";
in
{
  # Create Directories
  # https://www.freedesktop.org/software/systemd/man/latest/tmpfiles.d.html#Type
  systemd.tmpfiles.rules = [
    "d /data/apps/postgresql 0700 ${user} ${user}"
    "d ${dataDir} 0700 ${user} ${user}"
  ];

  # https://wiki.nixos.org/wiki/PostgreSQL
  # https://search.nixos.org/options?channel=unstable&query=services.postgresql.
  # https://www.postgresql.org/docs/
  services.postgresql = {
    enable = true;
    inherit package dataDir;
    # https://www.postgresql.org/docs/18/jit.html
    # JIT compilation is beneficial primarily for long-running CPU-bound queries.
    # Frequently these will be analytical queries. For short queries the added overhead
    # of performing JIT compilation will often be higher than the time it can save.
    enableJIT = true;
    enableTCPIP = true;

    # Ensures that the specified databases exist.
    ensureDatabases = [
      "sub2api"
    ];
    ensureUsers = [
      {
        name = exporter;
        ensureClauses = {
          login = true;
          superuser = false;
          createdb = false;
          createrole = false;
          replication = false;
          bypassrls = false;
        };
      }
      {
        name = "sub2api";
        ensureDBOwnership = true;
      }
    ];
    initdbArgs = [
      "--data-checksums"
      "--allow-group-access"
    ];

    extensions =
      ext: with ext; [
        # postgis
        # pg_repack
      ];

    # https://www.postgresql.org/docs/18/runtime-config.html
    settings = {
      port = 5432;
      # connections
      max_connections = 100;

      # logging
      log_connections = false;
      log_disconnections = false;
      log_statement = "none";
      log_min_duration_statement = 1000;
      logging_collector = false;
      log_destination = lib.mkForce "syslog";

      # ssl
      ssl = true;
      ssl_cert_file = "${../../../certs/ecc-server.crt}";
      ssl_key_file = config.sops.secrets."postgres-ecc-server.key".path;
      ssl_min_protocol_version = "TLSv1.3";
      ssl_ecdh_curve = "secp384r1";
      # Using custom DH parameters reduces the exposure
      # dhparam -out dhparams.pem 2048
      # ssl_dh_params_file = "";

      # memory
      shared_buffers = "128MB";
      huge_pages = "try";
    };

    # Keep local administration via peer authentication.
    identMap = ''
      # ArbitraryMapName systemUser DBUser
      superuser_map      root                postgres
      superuser_map      postgres            postgres
      superuser_map      ${username}         postgres
      # Let other names login as themselves
      superuser_map      /^(.*)$             \1
    '';

    # https://www.postgresql.org/docs/current/auth-pg-hba-conf.html
    authentication = lib.mkForce ''
      # TYPE  DATABASE        USER            ADDRESS                 METHOD   OPTIONS

      # "local" is for Unix domain socket connections only
      local   all             all                                     peer     map=superuser_map

      # Only Sub2API's fixed Podman address (see sub2api.nix) can use its
      # dedicated role over TCP, and that role can only connect to its own DB.
      hostssl sub2api         sub2api         10.89.0.250/32          scram-sha-256
      host    all             all             10.89.0.0/24            reject
      host    all             sub2api         all                    reject
      host    sub2api         all             all                    reject

      # Physical replication is unused. Loopback TCP must authenticate too.
      local   replication     all                                     reject
      host    replication     all             all                     reject
      host    all             all             127.0.0.1/32            scram-sha-256
      host    all             all             ::1/128                 scram-sha-256

      # Other Remote Access - allow access only the database with the same name as the user
      host    sameuser        all             0.0.0.0/0               scram-sha-256
    '';
  };

  # Apply membership after ensureUsers, including on existing clusters.
  systemd.services = {
    postgresql-setup.script = lib.mkAfter ''
      psql -X -v ON_ERROR_STOP=1 -d postgres -c 'GRANT pg_monitor TO "${exporter}"'
    '';

    prometheus-postgres-exporter = {
      requires = [ "postgresql-setup.service" ];
      after = [ "postgresql-setup.service" ];
    };
  };

  deployment.healthChecks.requiredUnits = [
    "postgresql"
    "prometheus-postgres-exporter"
  ];

  services.prometheus.exporters.postgres = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = 9187;
    user = exporter;
    group = exporter;
    dataSourceName = "user=${exporter} dbname=postgres host=/run/postgresql sslmode=disable";
  };
}
