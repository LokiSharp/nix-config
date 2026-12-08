{ config
, lib
, myvars
, pkgs
, ...
}:
let
  inherit (myvars.networking.hostsAddr.Server-NixOS) iface ipv4;
  port = 34197;
  stateDir = "/data/apps/factorio";
  overrideFile = "${stateDir}/server-settings-override.json";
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

  # Symlinks do not work with DynamicUser.
  # https://github.com/systemd/systemd/issues/25097#issuecomment-1929074961
  systemd.services.factorio = {
    unitConfig.RequiresMountsFor = [ "/data/apps" ];
    serviceConfig = {
      SupplementaryGroups = [ "factorio-data" ];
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
    package = pkgs.factorio-headless;
    inherit port;
    bind = ipv4;
    game-name = "SLK";
    lan = true;
    loadLatestSave = true;
    autosave-interval = 10;
    extraSettingsFile = overrideFile;
  };

  networking.nftables.extraInputRules = ''
    iifname "${iface}" udp dport ${toString port} accept
  '';

  deployment.healthChecks.requiredUnits = [ "factorio" ];
}
