{ config, ... }: {
  programs.nushell = {
    enable = true;
    # home.stateVersion is below 26.11, so keep the previous session behavior.
    loadSessionVariables = false;

    extraConfig = ''
      $env.PATH = ([
        "${config.home.homeDirectory}/.local/lib/fhs-bin"
        "${config.home.homeDirectory}/.grok/bin"
        "${config.home.homeDirectory}/bin"
        "${config.home.homeDirectory}/.local/bin"

        ($env.PATH | split row (char esep))
      ] | flatten)
    '';
  };
}
