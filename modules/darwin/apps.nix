{ config
, lib
, pkgs
, pkgs-unstable
, ...
}:
##########################################################################
#
#  Install all apps and packages here.
#
#  NOTE: Your can find all available options in:
#    https://daiderd.com/nix-darwin/manual/index.html
#
#  NOTE：To remove the uninstalled APPs icon from Launchpad:
#    1. `sudo nix store gc --debug` & `sudo nix-collect-garbage --delete-old`
#    2. click on the uninstalled APP's icon in Launchpad, it will show a question mark
#    3. if the app starts normally:
#        1. right click on the running app's icon in Dock, select "Options" -> "Show in Finder" and delete it
#    4. hold down the Option key, a `x` button will appear on the icon, click it to remove the icon
#
# TODO Feel free to modify this file to fit your needs.
#
##########################################################################
let
  # Homebrew Mirror
  # NOTE: is only useful when you run `brew install` manually! (not via nix-darwin)
  homebrew_mirror_env = {
    # CERNET joint mirror (https://mirrors.cernet.edu.cn).
    # Cnames differ from TUNA: brew.git / homebrew-core.git, and PyPI is /pypi/web/simple.
    HOMEBREW_API_DOMAIN = "https://mirrors.cernet.edu.cn/homebrew-bottles/api";
    HOMEBREW_BOTTLE_DOMAIN = "https://mirrors.cernet.edu.cn/homebrew-bottles";
    HOMEBREW_BREW_GIT_REMOTE = "https://mirrors.cernet.edu.cn/brew.git";
    HOMEBREW_CORE_GIT_REMOTE = "https://mirrors.cernet.edu.cn/homebrew-core.git";
    HOMEBREW_PIP_INDEX_URL = "https://mirrors.cernet.edu.cn/pypi/web/simple";
  };

  local_proxy_env = {
    # HTTP_PROXY = "http://127.0.0.1:7890";
    # HTTPS_PROXY = "http://127.0.0.1:7890";
  };

  homebrew_env_script = lib.attrsets.foldlAttrs
    (
      acc: name: value:
        acc + "\nexport ${name}=${value}"
    ) ""
    (homebrew_mirror_env // local_proxy_env);
in
{
  # Install packages from nix's official package repository.
  #
  # The packages installed here are available to all users, and are reproducible across machines, and are rollbackable.
  # But on macOS, it's less stable than homebrew.
  #
  # Related Discussion: https://discourse.nixos.org/t/darwin-again/29331
  environment = {
    systemPackages = with pkgs; [
      neovim
      git
      nushell # my custom shell
      gnugrep # replace macOS's grep
      gnutar # replace macOS's tar
      # Same nixpkgs-unstable pin as VM-NixOS, currently herdr 0.9.5.
      pkgs-unstable.herdr
    ];

    variables = {
      # Fix https://github.com/LnL7/nix-darwin/wiki/Terminfo-issues
      TERMINFO_DIRS = map (path: path + "/share/terminfo") config.environment.profiles ++ [
        "/usr/share/terminfo"
      ];
    }
    # Set variables for you to manually install homebrew packages.
    // homebrew_mirror_env;

    shells = [
      pkgs.zsh
      pkgs.nushell # my custom shell
    ];
  };

  # Set environment variables for nix-darwin before run `brew bundle`.
  system.activationScripts.homebrew.text = lib.mkBefore ''
    echo >&2 '${homebrew_env_script}'
    ${homebrew_env_script}
  '';

  # Create /etc/zshrc that loads the nix-darwin environment.
  # this is required if you want to use darwin's default shell - zsh
  programs.zsh.enable = true;

  # homebrew need to be installed manually, see https://brew.sh
  # https://github.com/LnL7/nix-darwin/blob/master/modules/homebrew.nix
  homebrew = {
    enable = true; # disable homebrew for fast deploy

    onActivation = {
      autoUpdate = false; # Do not fetch Homebrew updates during darwin-rebuild
      upgrade = false; # Keep package upgrades as an explicit manual action
      # Disable automatic Brewfile cleanup because `brew bundle --cleanup` is deprecated.
      cleanup = "none";
    };

    # Applications to install from Mac App Store using mas.
    # You need to install all these Apps manually first so that your apple account have records for them.
    # otherwise Apple Store will refuse to install them.
    # For details, see https://github.com/mas-cli/mas
    masApps = {
      # Xcode = 497799835;
      Wechat = 836500024;
      QQ = 451108668;
      # Official Clash for Mac (clash.md). Unavailable in the mainland China App Store.
      Clash = 6794257189;
    };

    brews = [
      # `brew install`
      "wget" # download tool
      "curl" # do not install curl via nixpkgs, it's not working well on macOS!
      "aria2" # download tool
      "httpie" # http client
      "wireguard-tools" # wireguard

      # Usage:
      #  https://github.com/tailscale/tailscale/wiki/Tailscaled-on-macOS#run-the-tailscaled-daemon
      # 1. `sudo tailscaled install-system-daemon`
      # 2. `tailscale up --accept-routes`
      "tailscale" # tailscale

      # https://github.com/rgcr/m-cli
      "m-cli" #  Swiss Army Knife for macOS

      # commands like `gsed` `gtar` are required by some tools
      "gnu-sed"
      "gnu-tar"

      # misc that nix do not have cache for.
      "git-trim"

      "rustup"
    ];

    # `brew install --cask`
    casks = [
      "squirrel-app" # input method for Chinese, rime-squirrel
      "1password" # password manager
      "firefox"
      "google-chrome"
      "visual-studio-code"
      "ghostty" # terminal emulator

      # AI agents
      "claude-code"
      "codex"
      "grok-build" # terminal agent (`grok`)
      "grok-build-app" # desktop GUI (Grok Build.app)
      "grok-bot"

      "obsidian" # note app

      # Window management
      "bartender" # menu bar manager
      "moom" # window manager
      "notchnook" # notch utility

      # IM & audio & remote desktop & meeting
      "remoteviewer" # remote desktop client
      "telegram"
      # Official Discord desktop is not on the Mac App Store (iOS-only, opted out of Mac).
      "discord"

      # Misc
      "daisydisk" # disk space analyzer
      "iina" # video player
      "spotify" # music player
      "istat-menus" # system monitor

      # Finance
      "tradingview" # trading view

      # Development
      "fork" # git client
      "gns3" # network simulator
      "mitmproxy" # HTTP/HTTPS traffic inspector
      "reqable" # HTTP/HTTPS traffic inspector
      "sublime-text" # text editor
      "tabby" # terminal emulator
      "wireshark-app" # network analyzer
      "orbstack" # docker alternative
    ];
  };
}
