{ pkgs, ... }:
{
  home.packages = with pkgs; [
    colmena # nixos's remote deployment tool

    # db related
    # mycli 2.20 pins pycryptodomex to 3.23, while 26.11 ships 3.24.
    (mycli.overridePythonAttrs (old: {
      pythonRelaxDeps = (old.pythonRelaxDeps or [ ]) ++ [ "pycryptodomex" ];
    }))
    pgcli
    mongosh
    sqlite

    # misc
    devbox
    protobuf
  ];

  programs = {
    direnv = {
      enable = true;
      nix-direnv.enable = true;

      enableZshIntegration = true;
      enableBashIntegration = true;
      enableNushellIntegration = true;
    };
  };
}
