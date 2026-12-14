{ lib }:
let
  # First version is the outbound identity. Other versions are accepted during rotation.
  versions = {
    VM-NixOS = [ "v1" ];
    MacbookAir = [ "v1" ];
  };
  keyNames = lib.mapAttrs (client: map (version: "${client}-${version}")) versions;
  publicKey = name: lib.removeSuffix "\n" (builtins.readFile (./healthcheck + "/${name}.pub"));
in
{
  active = lib.mapAttrs (_: builtins.head) keyNames;
  authorizedKeys = map (name: "restrict ${publicKey name}") (lib.flatten (builtins.attrValues keyNames));
}
