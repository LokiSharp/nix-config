{
  programs.bash = {
    enable = true;
    enableCompletion = true;
    bashrcExtra = ''
      # fhs-bin holds steam-run launchers. The official binaries stay at the
      # paths their updaters check, ahead of the Nix packages.
      export PATH="$HOME/.local/lib/fhs-bin:$HOME/.grok/bin:$HOME/.agy/bin:$HOME/.codex/bin:$HOME/.opencode/bin:$HOME/.pi/agent/bin:$HOME/.local/share/claude/bin:$PATH:$HOME/bin:$HOME/.local/bin"
    '';
  };
}
