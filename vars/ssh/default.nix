{ lib }:
let
  publicKey = file: lib.removeSuffix "\n" (builtins.readFile file);
  git = publicKey ../../nixos-bootstrap/id_ed25519.pub;
  home = publicKey ./id_mldsa44_ed25519.pub;
  vps = publicKey ./id_mldsa44_ed25519_vps.pub;
in
{
  inherit git home vps;

  adminKeys = kind: if kind == "vps" then [ vps ] else [ git home ];
}
