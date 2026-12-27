{ config
, lib
, myvars
, pkgs
, ...
}:
let
  port = 8080;
  stateDir = "/data/apps/sub2api";
  envFile = "${stateDir}/sub2api.env";
  networkName = "sub2api";
  networkSubnet = "10.89.0.0/24";
  databaseHost = "10.89.0.1";
  appAddress = "10.89.0.250";
  databasePort = toString config.services.postgresql.settings.port;

  # Official library images go through DaoCloud because Docker Hub is
  # unreliable over this host's IPv6 route. weishaw/sub2api is not on that
  # allowlist, so the app image is pulled from GHCR instead.
  # Sub2API 0.2.32
  appImage = "ghcr.io/wei-shaw/sub2api@sha256:5d83d9cb6393b9c1139b73727cae542f5ee3b9a91133022c2a9d7297e257b426";
  # Redis 8.12.2-alpine
  redisImage = "m.daocloud.io/docker.io/library/redis@sha256:7c001f908c1ff6b7cb87fabf75dce17abea4de0f4a4a1e26d94a43a7c2a4ddb2";

  gaiConf = pkgs.writeText "sub2api-gai.conf" ''
    precedence ::ffff:0:0/96  100
  '';

  # Alpine redis has /bin/sh, not bash. Keep requirepass out of Nix.
  redisEntrypoint = pkgs.writeScript "sub2api-redis-entrypoint" ''
    #!/bin/sh
    set -eu
    if [ -n "''${REDIS_PASSWORD:-}" ]; then
      exec redis-server --save 60 1 --appendonly yes --appendfsync everysec \
        --requirepass "''${REDIS_PASSWORD}"
    fi
    exec redis-server --save 60 1 --appendonly yes --appendfsync everysec
  '';

  prepare = pkgs.writeShellScript "sub2api-prepare" ''
    set -eu
    umask 077

    ${pkgs.coreutils}/bin/mkdir -p \
      ${lib.escapeShellArg "${stateDir}/data"} \
      ${lib.escapeShellArg "${stateDir}/redis"}
    ${pkgs.coreutils}/bin/chown 1000:1000 ${lib.escapeShellArg "${stateDir}/data"}

    env_file=${lib.escapeShellArg envFile}
    ${pkgs.coreutils}/bin/touch "$env_file"
    ${pkgs.coreutils}/bin/chmod 0640 "$env_file"

    rand() {
      ${pkgs.openssl}/bin/openssl rand -hex 32
    }

    upsert() {
      local key="$1"
      local value="$2"
      local tmp
      tmp="$(${pkgs.coreutils}/bin/mktemp "$env_file.XXXXXX")"
      ${pkgs.gnugrep}/bin/grep -v "^''${key}=" "$env_file" > "$tmp" || true
      ${pkgs.coreutils}/bin/printf '%s=%s\n' "$key" "$value" >> "$tmp"
      ${pkgs.coreutils}/bin/chmod 0640 "$tmp"
      ${pkgs.coreutils}/bin/mv "$tmp" "$env_file"
    }

    ensure() {
      local key="$1"
      if ! ${pkgs.gnugrep}/bin/grep -q "^''${key}=" "$env_file"; then
        upsert "$key" "$(rand)"
      fi
    }

    # Secrets stay on /data/apps and are generated once. Nix never writes them.
    ensure POSTGRES_PASSWORD
    ensure REDIS_PASSWORD
    ensure JWT_SECRET
    ensure TOTP_ENCRYPTION_KEY
    ensure ADMIN_PASSWORD

    postgres_password="$(${pkgs.gnused}/bin/sed -n 's/^POSTGRES_PASSWORD=//p' "$env_file" | ${pkgs.coreutils}/bin/tail -n1)"
    redis_password="$(${pkgs.gnused}/bin/sed -n 's/^REDIS_PASSWORD=//p' "$env_file" | ${pkgs.coreutils}/bin/tail -n1)"
    upsert DATABASE_PASSWORD "$postgres_password"
    upsert REDISCLI_AUTH "$redis_password"

    if ! ${pkgs.podman}/bin/podman network exists ${networkName}; then
      ${pkgs.podman}/bin/podman network create --subnet ${networkSubnet} \
        --gateway ${databaseHost} ${networkName}
    fi
    network="$(
      ${pkgs.podman}/bin/podman network inspect --format \
        '{{.Driver}} {{range .Subnets}}{{.Subnet}} {{.Gateway}}{{end}}' ${networkName}
    )"
    if [ "$network" != "bridge ${networkSubnet} ${databaseHost}" ]; then
      printf 'Unexpected Sub2API Podman network: %s\n' "$network" >&2
      exit 1
    fi
  '';

  configureDatabase = pkgs.writeShellScript "sub2api-db-setup" ''
    set -eu
    psql=${config.services.postgresql.package}/bin/psql
    "$psql" -X -p ${databasePort} -U postgres -d sub2api -v ON_ERROR_STOP=1 \
      -c 'REVOKE CONNECT ON DATABASE sub2api FROM PUBLIC'
    # psql hashes the password before sending it to the database.
    printf '%s\n%s\n' "$DATABASE_PASSWORD" "$DATABASE_PASSWORD" |
      "$psql" -X -p ${databasePort} -U postgres -d sub2api -v ON_ERROR_STOP=1 -c '\password sub2api'
  '';

  commonExtraOptions = [
    "--security-opt=no-new-privileges:true"
    "--ulimit=nofile=65535:65535"
  ];
in
{
  networking.nftables = {
    podmanHttpsClients = [ appAddress ];
    podmanInputRules = ''
      ip saddr ${appAddress} ip daddr ${databaseHost} meta l4proto { tcp, udp } th dport 53 accept
      ip saddr ${appAddress} ip daddr ${databaseHost} tcp dport ${databasePort} accept
    '';
  };

  virtualisation.oci-containers.containers = {
    sub2api-redis = {
      image = redisImage;
      autoStart = true;
      pull = "missing";
      hostname = "sub2api-redis";
      networks = [ networkName ];
      environmentFiles = [ envFile ];
      environment = {
        TZ = "Asia/Shanghai";
      };
      volumes = [
        "${stateDir}/redis:/data"
        "${redisEntrypoint}:/usr/local/bin/sub2api-redis:ro"
      ];
      cmd = [ "/usr/local/bin/sub2api-redis" ];
      extraOptions = commonExtraOptions ++ [
        "--cap-drop=ALL"
        "--read-only"
        "--tmpfs=/tmp"
        "--memory=256m"
        "--cpus=1"
        "--pids-limit=128"
        # Redis can respond while replaying the AOF. Require both readiness signals.
        "--health-cmd=redis-cli --raw ping | grep -qx PONG && redis-cli --raw info persistence | grep -q '^loading:0[[:space:]]*$'"
        "--health-interval=10s"
        "--health-timeout=5s"
        "--health-retries=5"
        "--health-start-period=5s"
      ];
      podman.sdnotify = "healthy";
    };

    sub2api = {
      image = appImage;
      autoStart = true;
      pull = "missing";
      hostname = "sub2api";
      networks = [ networkName ];
      dependsOn = [ "sub2api-redis" ];
      ports = [ "127.0.0.1:${toString port}:${toString port}" ];
      environmentFiles = [ envFile ];
      environment = {
        AUTO_SETUP = "true";
        SERVER_HOST = "0.0.0.0";
        SERVER_PORT = toString port;
        SERVER_MODE = "release";
        # Full SaaS mode: billing, balance checks, and the admin billing UI.
        RUN_MODE = "standard";
        DATABASE_HOST = databaseHost;
        DATABASE_PORT = databasePort;
        DATABASE_USER = "sub2api";
        DATABASE_DBNAME = "sub2api";
        DATABASE_SSLMODE = "require";
        DATABASE_MAX_OPEN_CONNS = "50";
        DATABASE_MAX_IDLE_CONNS = "10";
        REDIS_HOST = "sub2api-redis";
        REDIS_PORT = "6379";
        REDIS_DB = "0";
        ADMIN_EMAIL = myvars.useremail;
        DATA_DIR = "/app/data";
        TZ = "Asia/Shanghai";
        LOG_LEVEL = "info";
        LOG_FORMAT = "json";
        LOG_OUTPUT_TO_STDOUT = "true";
        LOG_OUTPUT_TO_FILE = "true";
        SECURITY_URL_ALLOWLIST_ENABLED = "true";
        SECURITY_URL_ALLOWLIST_ALLOW_PRIVATE_HOSTS = "false";
        SECURITY_URL_ALLOWLIST_UPSTREAM_HOSTS = "api.openai.com,chatgpt.com,api.x.ai,cli-chat-proxy.grok.com";
        SECURITY_URL_ALLOWLIST_ALLOW_INSECURE_HTTP = "false";
      };
      volumes = [
        "${gaiConf}:/etc/gai.conf:ro"
        "${stateDir}/data:/app/data"
      ];
      extraOptions = commonExtraOptions ++ [
        "--ip=${appAddress}"
        "--cap-drop=ALL"
        # Image entrypoint uses su-exec to drop to uid 1000, then AUTO_SETUP
        # writes ./config.yaml under /app. That path is not on the data volume.
        "--cap-add=SETUID"
        "--cap-add=SETGID"
        "--tmpfs=/tmp"
        "--memory=2g"
        "--cpus=2"
        "--pids-limit=512"
        "--health-cmd=wget -q -T 5 -O /dev/null http://localhost:8080/health"
        "--health-interval=30s"
        "--health-timeout=10s"
        "--health-retries=3"
        # 0.1 -> 0.2 runs many migrations. Match upstream compose so Podman
        # does not restart the container while they are still applying.
        "--health-start-period=120s"
      ];
      podman.sdnotify = "healthy";
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d ${stateDir} 0750 root root -"
      "d ${stateDir}/data 0750 1000 1000 -"
      "d ${stateDir}/redis 0750 root root -"
      "f ${envFile} 0640 root root -"
    ];

    services = {
      sub2api-prepare = {
        description = "Prepare Sub2API Podman network and local secrets";
        wantedBy = [ "multi-user.target" ];
        before = [
          "podman-sub2api.service"
          "podman-sub2api-redis.service"
        ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        unitConfig.RequiresMountsFor = [
          "/data/apps"
          "/var/lib/containers"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = prepare;
        };
      };

      sub2api-db-setup = {
        description = "Configure the Sub2API database role and access";
        after = [
          "postgresql-setup.service"
          "sub2api-prepare.service"
        ];
        requires = [
          "postgresql-setup.service"
          "sub2api-prepare.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "postgres";
          Group = "postgres";
          EnvironmentFile = envFile;
          ExecStart = configureDatabase;
        };
      };
      podman-sub2api = {
        unitConfig.RequiresMountsFor = [ "/data/apps" ];
        after = [ "sub2api-db-setup.service" ];
        requires = [ "sub2api-db-setup.service" ];
        serviceConfig.RestartSec = "10s";
      };
      podman-sub2api-redis = {
        unitConfig.RequiresMountsFor = [ "/data/apps" ];
        after = [ "sub2api-prepare.service" ];
        requires = [ "sub2api-prepare.service" ];
        serviceConfig.RestartSec = "10s";
      };
    };
  };

  deployment.healthChecks = {
    requiredUnits = [
      "podman-sub2api"
      "podman-sub2api-redis"
      "sub2api-db-setup"
    ];
    httpProbes.podman-sub2api = "http://127.0.0.1:${toString port}/health";
  };
}
