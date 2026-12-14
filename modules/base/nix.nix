{ pkgs
, lib
, nixpkgs
, ...
}:
{
  # auto upgrade nix to the unstable version
  # https://github.com/NixOS/nixpkgs/blob/nixos-unstable/pkgs/tools/package-management/nix/default.nix#L284
  nix = {
    package = pkgs.nixVersions.latest;

    settings = {
      # enable flakes globally
      experimental-features = [
        "nix-command"
        "flakes"
      ];

      trusted-users = lib.mkForce [ "root" ];

      # substituers that will be considered before the official ones(https://cache.nixos.org)
      substituters = [
        "https://mirrors.cernet.edu.cn/nix-channels/store?priority=10"
        "https://cache.nixos.org"
        "https://nix-community.cachix.org"
      ];

      trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
      builders-use-substitutes = true;
      auto-optimise-store = true;
      download-buffer-size = 536870912; # 512MiB
    };

    # make `nix run nixpkgs#nixpkgs` use the same nixpkgs as the one used by this flake.
    registry.nixpkgs.flake = nixpkgs;
  };
}
