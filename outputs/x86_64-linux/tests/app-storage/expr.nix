{ lib
, outputs
, ...
}:
let
  config = outputs.nixosConfigurations.Server-NixOS.config;
  services = config.systemd.services;
  setup = services.app-storage-setup;
  rules = config.environment.etc."app-storage.conf".text;
  onDisk = path: path == "/data/apps" || lib.hasPrefix "/data/apps/" path;
  protected = name:
    let
      service = services.${name};
    in
    lib.any onDisk (lib.toList (service.unitConfig.RequiresMountsFor or [ ]))
    && builtins.elem "app-storage-setup.service" service.requires
    && builtins.elem "app-storage-setup.service" service.after;
  containers = config.virtualisation.oci-containers;
  diskContainers = lib.filterAttrs
    (_: container: lib.any onDisk (container.volumes ++ container.environmentFiles))
    containers.containers;
in
{
  mountGuard =
    setup.unitConfig.RequiresMountsFor == [ "/data/apps" ]
    && setup.unitConfig.AssertPathIsMountPoint == "/data/apps"
    && builtins.elem "nofail" config.fileSystems."/data/apps".options
    && builtins.elem "app-storage-setup" config.deployment.healthChecks.requiredUnits;
  servicesProtected = lib.all protected [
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
  containersProtected = lib.all
    (name: protected "${containers.backend}-${name}")
    (builtins.attrNames diskContainers);
  noEarlyWrites =
    !(lib.any (lib.hasInfix "/data/apps/") config.systemd.tmpfiles.rules)
    && lib.all (user: !user.createHome || !(onDisk user.home)) (builtins.attrValues config.users.users)
    && !(config.system.activationScripts ? installHomepageDashboardConfig);
  rulesSeparated =
    lib.hasInfix "systemd-tmpfiles --create --prefix=/data/apps" setup.serviceConfig.ExecStart
    && lib.any (lib.hasInfix "/var/log/caddy") config.systemd.tmpfiles.rules
    && !(lib.hasInfix "/var/log/caddy" rules)
    && lib.all (path: lib.hasInfix "/data/apps/${path}" rules) [
      "caddy"
      "factorio"
      "gitea/conf/locale"
      "grafana"
      "postgresql"
      "sub2api/sub2api.env"
      "victoriametrics"
    ];
  homepageSync = lib.hasInfix "/bin/rsync" services.podman-homepage.preStart;
}
