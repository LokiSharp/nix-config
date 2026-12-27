{ lib, outputs, ... }:

let
  hosts = lib.mapAttrs (_: host: host.config) outputs.nixosConfigurations;
  select = predicate: builtins.attrNames (lib.filterAttrs (_: predicate) hosts);
  # Check the source file as well as the name. A renamed declaration must
  # not allow another machine to receive a Vultr credential.
  recipients = file: select (cfg:
    lib.any
      (secret: lib.hasSuffix "/server/${file}.yaml" (toString secret.sopsFile))
      (lib.attrValues cfg.sops.secrets));
  jp = hosts.Vultr-JP;
  tunnels = lib.attrValues jp.networking.wireguard.interfaces;
  bgp = jp.sops.templates."bird-bgp-password.conf".path;
  test = hosts.Test-NixOS;
in
{
  wireguardRecipients = recipients "wg-priv";
  bgpRecipients = recipients "bird-bgp-password";
  bgpTemplates = select (cfg: cfg.sops.templates ? "bird-bgp-password.conf");
  wireguardInUse = tunnels != [ ]
    && lib.all (dev: dev.privateKeyFile == jp.sops.secrets.wg-priv.path) tunnels;
  bgpInUse = jp.services.loki-net.vultr.peerBgpPasswordConf == bgp
    && lib.hasInfix ''include "${bgp}";'' jp.services.bird.config;
  testRcon = test.sops.secrets ? factorio-rcon-password
    && test.sops.age.sshKeyPaths == [ "/persistent/etc/ssh/ssh_host_ed25519_key" ];
}
