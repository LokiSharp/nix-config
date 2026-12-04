{ lib, outputs, ... }:

lib.mapAttrs
  (
    name: system:
    let
      inherit (system) config;
      journaldConfig = config.services.journald.settings.Journal;
      coredumpConfig = config.systemd.coredump.settings.Coredump;
      journaldHas = expected:
        lib.all
          (key: journaldConfig.${key} or null == expected.${key})
          (builtins.attrNames expected);
    in
    {
      journaldBounded =
        if name == "Lycheen-US-SLC" then
          journaldConfig == {
            Storage = "volatile";
            RuntimeMaxUse = "64M";
            RuntimeMaxFileSize = "16M";
            MaxRetentionSec = "1day";
          }
        else
          journaldHas {
            SystemMaxUse = "256M";
            SystemKeepFree = "1G";
            SystemMaxFileSize = "32M";
            RuntimeMaxUse = "64M";
            RuntimeMaxFileSize = "16M";
            MaxRetentionSec = "2week";
          };
      coredumpsBounded =
        coredumpConfig == {
          Storage = "external";
          Compress = true;
          ProcessSizeMax = "1G";
          ExternalSizeMax = "128M";
          MaxUse = "256M";
          KeepFree = "1G";
        };
    }
  )
  outputs.nixosConfigurations
