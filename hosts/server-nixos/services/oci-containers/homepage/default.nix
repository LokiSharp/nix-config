{ pkgs
, ...
}:
let
  user = "homepage";
  configDir = "/data/apps/homepage-dashboard";
in
{
  users.groups.${user} = { };
  users.users.${user} = {
    group = user;
    home = configDir;
    isSystemUser = true;
  };

  # Install the homepage-dashboard configuration files
  system.activationScripts.installHomepageDashboardConfig = ''
    mkdir -p ${configDir}
    ${pkgs.rsync}/bin/rsync -avz --chmod=D2755,F644 ${./config}/ ${configDir}/
    chown -R ${user}:${user} ${configDir}
  '';

  # https://github.com/NixOS/nixpkgs/blob/nixos-24.11/nixos/modules/virtualisation/oci-containers.nix
  virtualisation.oci-containers.containers = {
    # check its logs via `journalctl -u podman-homepage`
    homepage = {
      hostname = "homepage";
      image = "ghcr.io/gethomepage/homepage:v2.9.1";
      ports = [ "127.0.0.1:54401:3000" ];
      # https://github.com/louislam/uptime-kuma/wiki/Environment-Variables
      environment = {
        "HOMEPAGE_ALLOWED_HOSTS" = "homepage.slk.moe,127.0.0.1:54401";
        # "PUID" = config.users.users.${user}.uid;
        # "PGID" = config.users.groups.${user}.gid;
      };
      volumes = [
        "${configDir}:/app/config"
      ];
      autoStart = true;
    };
  };

  deployment.healthChecks = {
    requiredUnits = [ "podman-homepage" ];
    httpProbes.podman-homepage = "http://127.0.0.1:54401/";
  };
}
