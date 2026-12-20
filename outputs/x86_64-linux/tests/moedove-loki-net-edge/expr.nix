{ lib, mylib, outputs, ... }:
let
  config = outputs.nixosConfigurations.MoeDove-TPE.config;
  peers = config.services.loki-net;
  bird = config.services.bird.config;
  networks = config.systemd.network.networks;
in
{
  role = mylib.hosts.moedove-tpe.networks.loki-net.role;
  asns = lib.mapAttrs (_: peer: peer.remoteASN) peers;
  interfaces = map (name: networks."20-wan-${name}".matchConfig.Name) [ "chief" "tpix" ];
  hePrepend = peers.he.exportPrependCount;
  passwords = lib.all
    (name:
      let path = config.sops.templates."${name}-rs-password.conf".path;
      in lib.hasInfix ''include "${path}";'' bird)
    [ "chief" "tpix" ];
  sessions = lib.all
    (peer: lib.all
      (ip: lib.hasInfix "neighbor ${ip} as ${toString peer.remoteASN};" bird)
      [ peer.addressing.peerIPv4 peer.addressing.peerIPv6 ])
    (builtins.attrValues peers);
  noUnrelatedPassword = !(config.sops.secrets ? bird-bgp-password);
}
