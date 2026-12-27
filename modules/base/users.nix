{ config
, mylib
, myvars
, pkgs
, ...
}:
let
  kind = if pkgs.stdenv.hostPlatform.isDarwin then "darwin" else (mylib.withConfig config).this.kind;
in
{
  programs.ssh = myvars.networking.ssh;

  users.users.${myvars.username} = {
    description = myvars.userfullname;
    openssh.authorizedKeys.keys = myvars.ssh.adminKeys kind;
  };
}
