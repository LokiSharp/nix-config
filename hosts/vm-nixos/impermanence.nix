{ lib
, myvars
, impermanence
, pkgs
, ...
}:
{
  imports = [
    impermanence.nixosModules.impermanence
  ];

  # The root filesystem is tmpfs, so growPartition cannot infer the backing
  # disk partition.
  boot.growPartition = lib.mkForce false;

  environment.systemPackages = [
    # `sudo ncdu -x /`
    pkgs.ncdu
  ];

  # NOTE: impermanence only mounts the directory/file list below to /persistent
  # If the directory/file already exists in the root filesystem, you should
  # move those files/directories to /persistent first!
  environment.persistence."/persistent" = {
    # sets the mount option x-gvfs-hide on all the bind mounts
    # to hide them from the file manager
    hideMounts = true;
    directories = [
      "/etc/ssh"
      "/etc/nix/inputs"
      # my secrets
      "/etc/sops/"

      "/var/log"
      "/var/lib"
    ];
    files = [
      "/etc/machine-id"
    ];

    # the following directories will be passed to /persistent/home/$USER
    users."${myvars.username}" = {
      directories = [
        "codes"
        "nix-config"
        "tmp"

        "Downloads"
        "Music"
        "Pictures"
        "Documents"
        "Videos"

        {
          directory = ".gnupg";
          mode = "0700";
        }

        {
          directory = ".ssh";
          mode = "0700";
        }

        # misc
        ".config/pulse"
        ".pki"
        ".steam" # steam games

        # vscode
        ".vscode"
        ".vscode-insiders"
        ".vscode-server"
        ".config/Code/User"
        ".config/Code - Insiders/User"

        # claude code config, plus the native installer's version store and launcher
        ".claude"
        ".local/share/claude"
        ".local/bin"

        # grok
        ".grok"

        # antigravity cli self-updater (agy). ~/.gemini above keeps its state.
        ".agy"

        # codex
        ".codex"

        # antigravity cli, also read by gemini cli
        ".gemini"

        # pi config, plus the official installer's bundled Node
        ".pi"
        ".local/share/pi-node"

        # herdr TUI keeps sessions next to its config
        ".config/herdr"

        # herdr-core, used by the Herdr app and mobile clients
        ".config/herdr-core"
        ".local/state/herdr-core"

        # opencode config, data, and the self-updating binary.
        # fhs-bin is the steam-run launcher that stays ahead of that binary.
        ".config/opencode"
        ".local/share/opencode"
        ".local/state/opencode"
        ".opencode"
        ".local/lib/fhs-bin"

        # token tracker
        ".tokentracker"

        # rust
        ".rustup"
        ".cargo"
      ];
      files = [
        ".config/nushell/history.txt"
        ".bash_history"
      ];
    };
  };
}
