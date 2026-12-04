{ pkgs, ... }:
{
  # all fonts are linked to /nix/var/nix/profiles/system/sw/share/X11/fonts
  fonts = {
    # use fonts specified by user rather than default ones
    enableDefaultPackages = false;
    fontDir.enable = true;

    # user defined fonts
    # the reason there's Noto Color Emoji everywhere is to override DejaVu's
    # B&W emojis that would sometimes show instead of some Color emojis
    fontconfig.defaultFonts = {
      serif = [
        "Source Han Serif SC"
        "Source Han Serif TC"
        "Noto Color Emoji"
      ];
      sansSerif = [
        "Source Han Sans SC"
        "Source Han Sans TC"
        "Noto Color Emoji"
      ];
      monospace = [
        "JetBrainsMono Nerd Font"
        "Noto Color Emoji"
      ];
      emoji = [ "Noto Color Emoji" ];
    };
  };

  fonts.packages = [ pkgs.source-code-pro ];

  # https://wiki.archlinux.org/title/KMSCON
  hardware.graphics.enable = true;
  services.kmscon = {
    # Use kmscon as the virtual console instead of gettys.
    enable = true;
    config = {
      font-name = "Source Code Pro";
      font-size = 12;
      hwaccel = true;
      term = "xterm-256color";
    };
  };
}
