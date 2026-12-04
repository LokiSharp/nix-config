{ lib, ... }:
{
  boot.loader.systemd-boot = {
    # we use Git for version control, so we don't need to keep too many generations.
    configurationLimit = lib.mkDefault 10;
    # pick the highest resolution for systemd-boot's console.
    consoleMode = lib.mkDefault "max";
  };

  boot.loader.timeout = lib.mkDefault 8; # wait for x seconds to select the boot entry

  # for power management
  services = {
    power-profiles-daemon = {
      enable = true;
    };
    upower.enable = true;
  };

  # Global Stage 1 Hardening
  modules.base.hardening.enable = lib.mkDefault true;

  # Limit journald log size
  services.journald.settings.Journal = {
    SystemMaxUse = "256M";
    SystemKeepFree = "1G";
    SystemMaxFileSize = "32M";
    RuntimeMaxUse = "64M";
    RuntimeMaxFileSize = "16M";
    MaxRetentionSec = "2week";
  };

  # Keep crash diagnostics without allowing large dumps to exhaust small roots.
  systemd.coredump.settings.Coredump = {
    Storage = "external";
    Compress = true;
    ProcessSizeMax = "1G";
    ExternalSizeMax = "128M";
    MaxUse = "256M";
    KeepFree = "1G";
  };

  # Assign a higher OOM survival priority to SSH
  systemd.services.sshd.serviceConfig.OOMScoreAdjust = -1000;

  # Enable zramSwap to delay physical memory exhaustion
  zramSwap = {
    enable = true;
    memoryPercent = 50; # Use up to 50% of memory for compressed swap
  };
}
