# Shared by Server-NixOS and Test-NixOS. Server keeps saves on the data disk.
# Test has no data disk; its root is tmpfs, so saves live on /persistent.
{ config
, lib
, mysecrets
, myvars
, pkgs
, ...
}:
let
  hostName = config.networking.hostName;
  inherit (myvars.networking.hostsAddr.${hostName}) iface ipv4;
  onDataDisk = hostName == "Server-NixOS";
  stateDir = if onDataDisk then "/data/apps/factorio" else "/persistent/apps/factorio";
  stateMount = if onDataDisk then "/data/apps" else "/persistent";
  rconSecret = if onDataDisk then "server/factorio-rcon-password.yaml" else "server/factorio-rcon-password-test.yaml";
  vmIpv4 = myvars.networking.hostsAddr.VM-NixOS.ipv4;
  # 192.168.0.200 is a LAN client, not a NixOS host.
  rconSources = [
    vmIpv4
    "192.168.0.200"
  ];
  port = 34197;
  rconPort = 27015;
  overrideFile = "${stateDir}/server-settings-override.json";
  # 2.1.25 has --rcon-password, not --rcon-password-file. Read the sops file
  # at start and pass it only for the server process, not map creation.
  rconWrapper = pkgs.writeShellScript "factorio-rcon-wrapper" ''
    set -euo pipefail
    real=${pkgs.factorio-headless}/bin/factorio
    bind=''${FACTORIO_RCON_BIND:-}
    password_file=''${FACTORIO_RCON_PASSWORD_FILE:-}
    for arg in "$@"; do
      case "$arg" in
        --start-server|--start-server=*|--start-server-load-latest)
          if [ -z "$bind" ] || [ -z "$password_file" ]; then
            echo "factorio RCON bind or password file is unset" >&2
            exit 1
          fi
          password=$(${pkgs.coreutils}/bin/tr -d '\r\n' < "$password_file")
          if [ -z "$password" ]; then
            echo "factorio RCON password file is empty" >&2
            exit 1
          fi
          exec "$real" "$@" --rcon-bind "$bind" --rcon-password "$password"
          ;;
      esac
    done
    exec "$real" "$@"
  '';
  factorioPackage = pkgs.symlinkJoin
    {
      name = "factorio-headless-${pkgs.factorio-headless.version}";
      paths = [ pkgs.factorio-headless ];
      postBuild = ''
        rm "$out/bin/factorio"
        install -m 0555 ${rconWrapper} "$out/bin/factorio"
      '';
    } // {
    version = pkgs.factorio-headless.version;
  };
  # The module cats this file before every start. Create an empty object when
  # it is absent so the first deployment can boot. An existing file is kept.
  ensureOverride = pkgs.writeShellScript "factorio-ensure-override" ''
    set -euo pipefail
    export PATH="${pkgs.coreutils}/bin"
    install -d -m 0770 -o root -g factorio-data ${stateDir}
    if [ ! -e ${overrideFile} ]; then
      printf '%s\n' '{}' > ${overrideFile}
      chown root:factorio-data ${overrideFile}
      chmod 0640 ${overrideFile}
    fi
  '';
in
{
  # DynamicUser has no stable uid. The supplementary group owns the data dir.
  users.groups.factorio-data = { };

  # https://www.freedesktop.org/software/systemd/man/latest/tmpfiles.d.html#Type
  systemd.tmpfiles.rules = [
    "d ${stateDir} 0770 root factorio-data - -"
  ];

  sops.secrets.factorio-rcon-password = {
    sopsFile = "${mysecrets}/${rconSecret}";
    key = "password";
    owner = "root";
    group = "factorio-data";
    mode = "0440";
    restartUnits = [ "factorio.service" ];
  };

  systemd.services.factorio = {
    after = [ "sops-install-secrets.service" ];
    wants = [ "sops-install-secrets.service" ];
    environment = {
      FACTORIO_RCON_BIND = "${ipv4}:${toString rconPort}";
      FACTORIO_RCON_PASSWORD_FILE = config.sops.secrets.factorio-rcon-password.path;
    };
    unitConfig.RequiresMountsFor = [ stateMount ];
    serviceConfig = {
      SupplementaryGroups = [ "factorio-data" ];
      # Symlinks do not work with DynamicUser.
      # https://github.com/systemd/systemd/issues/25097#issuecomment-1929074961
      BindPaths = [ "${stateDir}:/var/lib/factorio:rbind" ];
      # "+" runs as root, before the module reads the override file.
      ExecStartPre = lib.mkBefore [ "+${ensureOverride}" ];
      # The first start generates a map before the process is running.
      TimeoutStartSec = "15min";
      # Factorio saves on SIGINT. A large save needs longer than the default 90s.
      TimeoutStopSec = "2min";
      RestartSec = "10s";
    };
  };

  # nixpkgs at this lock ships factorio-headless 2.1.25. The package downloads
  # that redistributable tarball itself; the assertion stops a later nixpkgs
  # bump from changing the version silently.
  assertions = [
    {
      assertion = config.services.factorio.package.version == "2.1.25";
      message = "factorio-headless is no longer 2.1.25. Clients must match the server.";
    }
  ];

  # https://wiki.nixos.org/wiki/Factorio
  # Mods stay in ${stateDir}/mods. Leave services.factorio.mods empty so that
  # directory remains writable.
  services.factorio = {
    enable = true;
    openFirewall = false;
    package = factorioPackage;
    inherit port;
    bind = ipv4;
    game-name = if onDataDisk then "SLK" else "SLK-Test";
    lan = true;
    loadLatestSave = true;
    autosave-interval = 10;
    extraSettingsFile = overrideFile;
  };

  networking.nftables.extraInputRules = ''
    iifname "${iface}" udp dport ${toString port} accept
    iifname "${iface}" ip saddr { ${lib.concatStringsSep ", " rconSources} } tcp dport ${toString rconPort} accept
  '';

  deployment.healthChecks.requiredUnits = [ "factorio" ];
}
