{ lib
, outputs
, ...
}:
let
  config = outputs.nixosConfigurations.Server-NixOS.config;
  factorio = config.services.factorio;
  service = config.systemd.services.factorio;
  inputRules = config.networking.nftables.extraInputRules;
in
{
  enabled = factorio.enable;
  version = factorio.package.version;
  boundToLan = factorio.bind == "192.168.0.12" && factorio.port == 34197;
  visibleOnLanOnly = factorio.lan && !factorio.public;
  loadsLatestSave = factorio.loadLatestSave;
  modsStayWritable = factorio.mods == [ ];
  firewallNotGlobal =
    !factorio.openFirewall
    && !(builtins.elem factorio.port config.networking.firewall.allowedUDPPorts);
  firewallOnLanNic = lib.hasInfix ''iifname "enp6s18" udp dport 34197 accept'' inputRules;
  stateOnDataApps = builtins.elem "/data/apps/factorio:/var/lib/factorio:rbind" (
    lib.toList service.serviceConfig.BindPaths
  );
  waitsForDataDisk = builtins.elem "/data/apps" (lib.toList service.unitConfig.RequiresMountsFor);
  healthChecked = builtins.elem "factorio" config.deployment.healthChecks.requiredUnits;
  overrideFile = factorio.extraSettingsFile == "/data/apps/factorio/server-settings-override.json";
  createsMissingOverride =
    let
      pre = map toString (lib.toList service.serviceConfig.ExecStartPre);
    in
    pre != [ ] && lib.hasPrefix "+" (builtins.head pre) && lib.hasInfix "factorio-ensure-override" (builtins.head pre);
}
