{ lib, outputs, ... }:
let
  config = outputs.nixosConfigurations.Vultr-JP.config;
  bird = config.services.bird.config;
  sessions = lib.filter (lib.hasPrefix "protocol bgp dn42_") (lib.splitString "\n" bird);
  # The link-local neighbor must inherit both channels from dnpeers.
  section = start: end: text:
    let parts = lib.splitString start text;
    in if lib.length parts == 2 then lib.head (lib.splitString end (lib.last parts)) else "";
  template = section "template bgp dnpeers {" "protocol bgp dn42_" bird;
  ipv4 = section "ipv4 {" "ipv6 {" template;
  sunnet = section "protocol bgp dn42_sunnet_v6 from dnpeers {" "};" bird;
in
{
  protocols = map (line: builtins.elemAt (lib.splitString " " line) 2) sessions;
  sunnetDualStack =
    lib.hasInfix "neighbor fe80::3088:190 % 'dn42-sunnet' as 4242423088;" sunnet
    && !(lib.hasInfix "import none" sunnet || lib.hasInfix "export none" sunnet)
    && lib.hasInfix "extended next hop yes;" ipv4
    && lib.hasInfix "roa_check(dn42_roa," ipv4
    && lib.hasInfix "roa_check(dn42_roa_v6," template;
  sunnetTunnelIPv4 = lib.hasInfix "addr add 172.20.190.2/32 peer 172.21.100.190/32 dev dn42-sunnet"
    config.networking.wireguard.interfaces.dn42-sunnet.postSetup;
}
