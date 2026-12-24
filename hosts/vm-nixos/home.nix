{ config
, pkgs-stable
, pkgs-unstable
, ...
}:
let
  herdr-core = pkgs-unstable.callPackage ./herdr-core.nix { };
in
{
  # Native installers update these persistent directories. Prefer their
  # launchers over the stable fallback packages, including in new shells.
  home.sessionPath = map (dir: "${config.home.homeDirectory}/${dir}") [
    ".local/lib/fhs-bin" # steam-run launchers must precede .opencode/bin
    ".grok/bin"
    ".agy/bin"
    ".codex/bin"
    ".opencode/bin"
    ".pi/agent/bin"
    ".local/share/claude/bin"
    ".local/bin" # Claude Code's native installer
  ];

  home.packages = [
    pkgs-stable.antigravity-cli
    pkgs-stable.claude-code
    pkgs-stable.codex
    pkgs-stable.grok-build
    pkgs-stable.opencode
    pkgs-stable.pi-coding-agent

    pkgs-unstable.herdr
    herdr-core
  ];

  modules.desktop.hyprland = {
    nvidia = false;
    settings = {
      # Configure your Display resolution, offset, scale and Monitors here, use `hyprctl monitors` to get the info.
      monitor = {
        output = "Virtual-1";
        mode = "1920x1080@60";
        position = "auto";
        scale = 1;
        bitdepth = 10;
      };
    };
  };
}
