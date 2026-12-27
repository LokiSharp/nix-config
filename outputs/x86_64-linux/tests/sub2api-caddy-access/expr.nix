{ lib
, outputs
, ...
}:
let
  config = outputs.nixosConfigurations.Server-NixOS.config;
  allowedTCPPorts = config.networking.firewall.allowedTCPPorts;
  app = config.virtualisation.oci-containers.containers.sub2api;
  postgres = config.services.postgresql;
  redis = config.virtualisation.oci-containers.containers.sub2api-redis;
  appEnv = app.environment;
  appExtra = lib.concatStringsSep " " app.extraOptions;
  redisExtra = lib.concatStringsSep " " redis.extraOptions;
  appVolumes = lib.concatStringsSep " " app.volumes;
  appPorts = lib.concatStringsSep " " app.ports;
  vhost = config.services.caddy.virtualHosts."sub2api.slk.moe".extraConfig;
  httpVhost = config.services.caddy.virtualHosts."http://sub2api.slk.moe".extraConfig;
  prepare = config.systemd.services.sub2api-prepare;
in
{
  vhostProxiesLocal = lib.hasInfix "reverse_proxy http://localhost:8080" vhost;
  vhostPreservesHost = lib.hasInfix "header_up Host {http.request.host}" vhost;
  vhostForwardsProto = lib.hasInfix "header_up X-Forwarded-Proto {scheme}" vhost;
  vhostFlushesSse = lib.hasInfix "flush_interval -1" vhost;
  httpVhostProxiesLocal = lib.hasInfix "reverse_proxy http://localhost:8080" httpVhost;
  httpVhostHasNoTls = !(lib.hasInfix "tls " httpVhost);
  portNotGloballyOpened = !(builtins.elem 8080 allowedTCPPorts);
  portsPublishedOnLoopback = lib.hasInfix "127.0.0.1:8080:8080" appPorts;
  postgresIsOnHost =
    !(config.virtualisation.oci-containers.containers ? sub2api-postgres)
    && !(builtins.elem postgres.settings.port allowedTCPPorts);
  redisNotPublished = redis.ports == [ ];
  stateDirOnDataApps = lib.hasInfix "/data/apps/sub2api" appVolumes;
  gaiConfMounted = lib.hasInfix "/etc/gai.conf:ro" appVolumes;
  envFileUsed =
    builtins.elem "/data/apps/sub2api/sub2api.env" app.environmentFiles
    && config.systemd.services.sub2api-db-setup.serviceConfig.EnvironmentFile == "/data/apps/sub2api/sub2api.env"
    && builtins.elem "/data/apps/sub2api/sub2api.env" redis.environmentFiles;
  secretsNotInNix =
    !(appEnv ? JWT_SECRET)
    && !(appEnv ? TOTP_ENCRYPTION_KEY)
    && !(appEnv ? ADMIN_PASSWORD)
    && !(appEnv ? DATABASE_PASSWORD)
    && !(appEnv ? POSTGRES_PASSWORD)
    && !(appEnv ? REDIS_PASSWORD)
    && !(config.sops.templates ? "sub2api-env")
    && !(config.sops.secrets ? "sub2api-jwt-secret");
  runModeIsStandard = (appEnv.RUN_MODE or "") == "standard";
  autoSetupEnabled = (appEnv.AUTO_SETUP or "") == "true";
  databaseIsDedicated =
    appEnv.DATABASE_DBNAME == "sub2api"
    && appEnv.DATABASE_USER == "sub2api"
    && builtins.elem "sub2api" postgres.ensureDatabases
    && lib.any (user: user.name == "sub2api" && user.ensureDBOwnership) postgres.ensureUsers;
  databaseUsesRestrictedBridge =
    appEnv.DATABASE_HOST == "10.89.0.1"
    && appEnv.DATABASE_PORT == toString postgres.settings.port
    && appEnv.DATABASE_SSLMODE == "require"
    && builtins.elem "--ip=10.89.0.250" app.extraOptions
    && lib.hasInfix "10.89.0.250/32" postgres.authentication
    && lib.hasInfix "ip saddr 10.89.0.250 ip daddr 10.89.0.1 tcp dport" config.networking.nftables.podmanInputRules;
  redisIsInternal = (appEnv.REDIS_HOST or "") == "sub2api-redis";
  allImagesPinnedByDigest = lib.all
    (container: builtins.match "[^@]+@sha256:[0-9a-f]{64}" container.image != null)
    (builtins.attrValues config.virtualisation.oci-containers.containers);
  appImageFromGhcr = lib.hasPrefix "ghcr.io/wei-shaw/sub2api@" app.image;
  redisUsesDaocloudMirror = lib.hasPrefix "m.daocloud.io/docker.io/library/redis@" redis.image;
  homepageImageFromGhcr = lib.hasPrefix "ghcr.io/gethomepage/homepage@"
    config.virtualisation.oci-containers.containers.homepage.image;
  appDropsCapabilities = lib.hasInfix "--cap-drop=ALL" appExtra;
  appKeepsSandboxSetuid =
    lib.hasInfix "--cap-add=SETUID" appExtra && lib.hasInfix "--cap-add=SETGID" appExtra;
  redisDropsCapabilities = lib.hasInfix "--cap-drop=ALL" redisExtra;
  dataDirIsPersistent = (appEnv.DATA_DIR or "") == "/app/data";
  noNewPrivileges =
    lib.hasInfix "no-new-privileges:true" appExtra
    && lib.hasInfix "no-new-privileges:true" redisExtra;
  isolatedNetwork =
    builtins.elem "sub2api" app.networks
    && builtins.elem "sub2api" redis.networks;
  upstreamPolicy =
    appEnv.SECURITY_URL_ALLOWLIST_ENABLED == "true"
    && appEnv.SECURITY_URL_ALLOWLIST_ALLOW_PRIVATE_HOSTS == "false"
    && appEnv.SECURITY_URL_ALLOWLIST_ALLOW_INSECURE_HTTP == "false"
    && lib.splitString "," appEnv.SECURITY_URL_ALLOWLIST_UPSTREAM_HOSTS
    == [ "api.openai.com" "chatgpt.com" "api.x.ai" "cli-chat-proxy.grok.com" ];
  redisReady = lib.hasInfix "grep -qx PONG &&" redisExtra && lib.hasInfix "^loading:0" redisExtra;
  waitsForHealthyDeps =
    (redis.podman.sdnotify or "") == "healthy"
    && builtins.elem "sub2api-db-setup.service" config.systemd.services.podman-sub2api.requires
    && builtins.elem "postgresql-setup.service" config.systemd.services.sub2api-db-setup.requires
    && builtins.elem "sub2api-redis" app.dependsOn;
  prepareIsOneshot = prepare.serviceConfig.Type == "oneshot";
  containersRequirePrepare =
    builtins.elem "sub2api-prepare.service" config.systemd.services.sub2api-db-setup.requires
    && builtins.elem "sub2api-prepare.service" (
      config.systemd.services.podman-sub2api-redis.requires or [ ]
    );
  healthProbeIsLive =
    config.deployment.healthChecks.httpProbes.podman-sub2api == "http://127.0.0.1:8080/health";
  requiredUnitsCoverStack = lib.all
    (unit: builtins.elem unit config.deployment.healthChecks.requiredUnits)
    [
      "podman-sub2api"
      "podman-sub2api-redis"
      "sub2api-db-setup"
      "postgresql"
    ];
}
