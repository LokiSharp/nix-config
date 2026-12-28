{ lib }:
let
  publicKey = file: lib.removeSuffix "\n" (builtins.readFile file);
  git = publicKey ../../nixos-bootstrap/id_ed25519.pub;
  home = publicKey ./id_mldsa44_ed25519.pub;
  vps = publicKey ./id_mldsa44_ed25519_vps.pub;
  vpsEd25519 = publicKey ./id_ed25519_vps.pub;
in
{
  inherit git home vps vpsEd25519;

  adminKeys = kind: if kind == "vps" then [ vps vpsEd25519 ] else [ git home ];
}
