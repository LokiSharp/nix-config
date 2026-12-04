{ config
, inputs
, lib
, pkgs
, ...
}:
let
  dataDir = [ "/data/apps/minio/data" ];
  configDir = "/data/apps/minio/config";
  certificatesDir = "/var/lib/minio/certs";
  listenAddress = "127.0.0.1:9096";
  consoleAddress = "127.0.0.1:9097";
  rootCredentialsFile = config.sops.templates."minio-root-credentials".path;

  # nixpkgs 26.11 removed services.minio and the package. The 26.05 build
  # still matches the data already on disk. UID 280 is the old NixOS minio id.
  minioPkgs = import inputs.nixpkgs-minio {
    localSystem = pkgs.stdenv.hostPlatform.system;
    config = {
      allowUnfree = true;
      allowInsecurePredicate = pkg: lib.getName pkg == "minio";
    };
  };
  inherit (minioPkgs) minio;
in
{
  nixpkgs.overlays = [
    (_final: _prev: {
      inherit minio;
    })
  ];

  systemd.tmpfiles.rules =
    [
      "d '${configDir}' - minio minio - -"
    ]
    ++ map (dir: "d '${dir}' - minio minio - -") dataDir;

  systemd.services.minio = {
    description = "Minio Object Storage";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    environment = {
      MINIO_REGION = "us-east-1";
      MINIO_BROWSER = "on";
    };
    unitConfig.ConditionPathExists = rootCredentialsFile;
    serviceConfig = {
      ExecStart = "${minio}/bin/minio server --json --address ${listenAddress} --console-address ${consoleAddress} --config-dir=${configDir} --certs-dir=${certificatesDir} ${toString dataDir}";
      Type = "simple";
      User = "minio";
      Group = "minio";
      LimitNOFILE = 65536;
      EnvironmentFile = rootCredentialsFile;
      DevicePolicy = "closed";
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
        "AF_UNIX"
      ];
      DeviceAllow = "";
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateMounts = true;
      PrivateTmp = true;
      PrivateUsers = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHome = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      MemoryDenyWriteExecute = true;
      LockPersonality = true;
      RemoveIPC = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
      ProtectProc = "invisible";
      ProtectHostname = true;
      UMask = "0077";
      ProcSubset = "all";
    };
  };

  users.users.minio = {
    isSystemUser = true;
    group = "minio";
    uid = 280;
  };
  users.groups.minio.gid = 280;

  deployment.healthChecks = {
    requiredUnits = [ "minio" ];
    httpProbes.minio = "http://127.0.0.1:9096/minio/health/live";
  };

  sops.templates."minio-root-credentials" = {
    content = ''
      MINIO_ROOT_USER=${config.sops.placeholder.MINIO_ROOT_USER}
      MINIO_ROOT_PASSWORD=${config.sops.placeholder.MINIO_ROOT_PASSWORD}
    '';
    owner = "minio";
    mode = "0400";
    restartUnits = [ "minio.service" ];
  };
}
