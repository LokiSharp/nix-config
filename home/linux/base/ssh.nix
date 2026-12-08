{ lib, ... }:
let
  postQuantumHosts = [
    "Test-NixOS"
    "Server-NixOS"
    "VM-NixOS"
    "lycheen-us-slc.slk.moe"
    "moedove-tpe.slk.moe"
    "ovh-ca-east-bhs.slk.moe"
    "racknerd-us-ny.slk.moe"
    "racknerd-us-sj.slk.moe"
    "vultr-jp.slk.moe"
  ];
in
{
  services.ssh-agent = {
    enable = true;
    defaultMaximumIdentityLifetime = 8 * 60 * 60;
  };

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;

    settings.${lib.concatStringsSep " " postQuantumHosts} = {
      HostKeyAlgorithms = "^ssh-mldsa44-ed25519";
      IdentityFile = "~/.ssh/id_mldsa44_ed25519";
      IdentitiesOnly = true;
    };

    settings."*" = {
      AddKeysToAgent = "yes";
    };
  };
}
