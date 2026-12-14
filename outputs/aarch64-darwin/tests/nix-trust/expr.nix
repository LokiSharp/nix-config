{ lib, outputs, ... }:
lib.mapAttrs
  (_: system: {
    inherit (system.config.nix.settings) trusted-users;
    customConfig = system.config.environment.etc."nix/nix.custom.conf".text;
  })
  outputs.darwinConfigurations
