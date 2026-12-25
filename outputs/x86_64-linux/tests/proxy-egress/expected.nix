{ lib, outputs, ... }:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (name: {
  enabled = builtins.elem name [
    "Lycheen-US-SLC"
    "MoeDove-TPE"
    "OVH-CA-EAST-BHS"
    "RackNerd-US-NY"
    "RackNerd-US-SJ"
    "Vultr-JP"
  ];
  scopedFirewall = true;
  protectedNetworks = true;
  bindOnly = true;
})
