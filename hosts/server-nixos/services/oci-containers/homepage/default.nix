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

  # Sync only after the application disk is mounted.
  systemd.services.podman-homepage.preStart = ''
    mkdir -p ${configDir}
    ${pkgs.rsync}/bin/rsync -a --chown=${user}:${user} --chmod=D2755,F644 ${./config}/ ${configDir}/
  '';

  # https://github.com/NixOS/nixpkgs/blob/nixos-24.11/nixos/modules/virtualisation/oci-containers.nix
  virtualisation.oci-containers.containers = {
    # check its logs via `journalctl -u podman-homepage`
    homepage = {
      hostname = "homepage";
      # Homepage v2.11.0
      image = "ghcr.io/gethomepage/homepage@sha256:4a82cc6e2cd63d709039a9ea8827274751a1bb04575ef354b8f7295c1d5403b3";
      ports = [ "127.0.0.1:54401:3000" ];
      # https://github.com/louislam/uptime-kuma/wiki/Environment-Variables
      environment = {
        "HOMEPAGE_ALLOWED_HOSTS" = "homepage.slk.moe,127.0.0.1:54401";
        NODE_EXTRA_CA_CERTS = "/etc/ssl/slk-ca.crt";
        # "PUID" = config.users.users.${user}.uid;
        # "PGID" = config.users.groups.${user}.gid;
      };
      volumes = [
        "${configDir}:/app/config"
        "${../../../../../certs/ecc-ca.crt}:/etc/ssl/slk-ca.crt:ro"
      ];
      autoStart = true;
    };
  };

  deployment.healthChecks = {
    requiredUnits = [ "podman-homepage" ];
    httpProbes.podman-homepage = "http://127.0.0.1:54401/";
  };
}
