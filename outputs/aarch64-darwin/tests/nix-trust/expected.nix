{ lib, outputs, ... }:
lib.genAttrs (builtins.attrNames outputs.darwinConfigurations) (_: {
  trusted-users = [ "root" ];
  customConfig = "trusted-users = root\n";
})
