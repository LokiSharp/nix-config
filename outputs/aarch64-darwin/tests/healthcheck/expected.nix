{ lib, outputs, ... }:
lib.genAttrs (builtins.attrNames outputs.darwinConfigurations) (_: {
  privateKey = true;
  identity = true;
})
