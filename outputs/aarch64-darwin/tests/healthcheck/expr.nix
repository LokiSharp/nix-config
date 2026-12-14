{ lib, outputs, myvars, ... }:
lib.mapAttrs
  (name: system:
  let
    inherit (system) config;
    key = config.sops.secrets.healthcheck-ssh;
    ssh = config.environment.etc."ssh/healthcheck.conf".text;
  in
  {
    privateKey = key.mode == "0400" && key.owner == myvars.username
      && lib.hasSuffix "/healthcheck/${myvars.healthcheck.active.${name}}.yaml" (toString key.sopsFile);
    identity = lib.hasInfix "IdentityFile ${key.path}" ssh && lib.hasInfix "IdentityAgent none" ssh;
  })
  outputs.darwinConfigurations
