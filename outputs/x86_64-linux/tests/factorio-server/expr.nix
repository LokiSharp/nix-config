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
  firewallOnLanNic = lib.hasInfix ''iifname "ens18" udp dport 34197 accept'' inputRules;
  rconFromAllowedHosts =
    lib.hasInfix ''iifname "ens18" ip saddr { 192.168.0.11, 192.168.0.200 } tcp dport 27015 accept'' inputRules
    && !(builtins.elem 27015 config.networking.firewall.allowedTCPPorts);
  rconBind = (service.environment.FACTORIO_RCON_BIND or "") == "192.168.0.12:27015";
  rconPasswordFromSecret =
    lib.hasSuffix "/factorio-rcon-password" (service.environment.FACTORIO_RCON_PASSWORD_FILE or "")
    && config.sops.secrets.factorio-rcon-password.group == "factorio-data"
    && config.sops.secrets.factorio-rcon-password.mode == "0440";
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
