{ config
, lib
, mysecrets
, myvars
, pkgs
, ...
}:
let
  identity = myvars.healthcheck.active.${config.networking.hostName};
in
{
  sops.secrets.healthcheck-ssh = {
    sopsFile = "${mysecrets}/healthcheck/${identity}.yaml";
    key = "private_key";
    owner = myvars.username;
    mode = "0400";
  };

  # A separate -F file keeps LAN aliases without inheriting administrator identities.
  environment.etc."ssh/healthcheck.conf".text = ''
    Host *
      IdentityFile ${config.sops.secrets.healthcheck-ssh.path}
      IdentitiesOnly yes
      IdentityAgent none
      PreferredAuthentications publickey
      ${lib.optionalString pkgs.stdenv.hostPlatform.isLinux "HostKeyAlgorithms ^ssh-mldsa44-ed25519"}

    ${myvars.networking.ssh.extraConfig}
  '';
}
