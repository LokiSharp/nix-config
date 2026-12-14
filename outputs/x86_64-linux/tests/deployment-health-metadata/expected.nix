{ lib, outputs, ... }:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (_: {
  birdProtocolsMatch = true;
  requiredUnitsExist = true;
  requiredUnitsUnique = true;
  probesHaveRequiredUnits = true;
})
