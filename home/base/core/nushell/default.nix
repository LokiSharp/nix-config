{ config, ... }: {
  programs.nushell = {
    enable = true;
    # home.stateVersion is below 26.11, so keep the previous session behavior.
    loadSessionVariables = false;

    extraConfig = ''
      $env.PATH = ([
        ${builtins.toJSON config.home.sessionPath}
        ($env.PATH | split row (char esep))
        "${config.home.homeDirectory}/bin"
        "${config.home.homeDirectory}/.local/bin"
      ] | flatten | uniq)
    '';
  };
}
