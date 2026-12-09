{
  programs.bash = {
    enable = true;
    enableCompletion = true;
    bashrcExtra = ''
      export PATH="$HOME/.grok/bin:$HOME/.agy/bin:$HOME/.codex/bin:$HOME/.opencode/bin:$HOME/.pi/agent/bin:$HOME/.local/share/claude/bin:$PATH:$HOME/bin:$HOME/.local/bin"
    '';
  };
}
