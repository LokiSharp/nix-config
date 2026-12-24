{ config, lib, ... }:
let
  sessionPath = lib.concatStringsSep ":" config.home.sessionPath;
  extraBins = lib.subtractLists config.home.sessionPath [
    "${config.home.homeDirectory}/bin"
    "${config.home.homeDirectory}/.local/bin"
  ];
in
{
  programs.bash = {
    enable = true;
    enableCompletion = true;
    bashrcExtra = ''
      # Remote interactive shells may skip the login profile.
      ${lib.optionalString (sessionPath != "") ''
        case "$PATH:" in
          ${lib.escapeShellArg sessionPath}:*) ;;
          *) export PATH=${lib.escapeShellArg sessionPath}:"$PATH" ;;
        esac
      ''}
      export PATH="$PATH"${lib.concatMapStrings (dir: ":${lib.escapeShellArg dir}") extraBins}
    '';
  };
}
