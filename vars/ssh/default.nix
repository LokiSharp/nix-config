{ lib }:
let
  publicKey = file: lib.removeSuffix "\n" (builtins.readFile file);
  git = publicKey ../../nixos-bootstrap/id_ed25519.pub;
  home = publicKey ./id_mldsa44_ed25519.pub;
  vps = publicKey ./id_mldsa44_ed25519_vps.pub;
in
{
  inherit git home vps;

  # Keep the old VPS login paths until the new identity has been tested on every node.
  adminKeys = kind: [ git home ] ++ lib.optional (kind == "vps") vps;
}
