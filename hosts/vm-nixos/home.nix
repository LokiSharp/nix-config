{ pkgs-unstable, ... }:
let
  herdr-core = pkgs-unstable.callPackage ./herdr-core.nix { };
in
{
  imports = [ ../../home/base/token-tracker.nix ];

  # Prefer managed binaries so their own updaters can ship releases newer
  # than the versions currently available in nixpkgs.
  home.sessionPath = [
    "$HOME/.local/lib/fhs-bin"
    "$HOME/.grok/bin"
    "$HOME/.agy/bin"
    "$HOME/.codex/bin"
    "$HOME/.opencode/bin"
    "$HOME/.pi/agent/bin"
    "$HOME/.local/share/claude/bin"
  ];

  home.packages = [
    pkgs-unstable.antigravity-cli
    pkgs-unstable.claude-code
    pkgs-unstable.codex
    pkgs-unstable.grok-build
    pkgs-unstable.herdr
    herdr-core
    pkgs-unstable.opencode
    pkgs-unstable.pi-coding-agent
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
