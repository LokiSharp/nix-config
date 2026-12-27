{ mylib, myvars, config, ... }:
{
  users = {
    mutableUsers = false;

    groups = {
      "${myvars.username}" = { };
      docker = { };
    };

    users = {
      "${myvars.username}" = {
        inherit (myvars) initialHashedPassword;
        home = "/home/${myvars.username}";
        isNormalUser = true;
        extraGroups = [
          myvars.username
          "users"
          "networkmanager"
          "wheel"
          "docker"
        ];
      };

      root = {
        initialHashedPassword = config.users.users."${myvars.username}".initialHashedPassword;
        # Host-local keys added to the daily account must not grant root access.
        openssh.authorizedKeys.keys = myvars.ssh.adminKeys (mylib.withConfig config).this.kind;
      };
    };
  };
}
