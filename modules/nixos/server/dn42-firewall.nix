{ lib, mylib, myvars, peers, this }:
let
  inherit (myvars.constants) SLK_NET_ANYCAST_DNS_IPv4 SLK_NET_ANYCAST_DNS_IPv6;
  local = this.networks.dn42;
  nodes = lib.filter (host: host.networks.dn42.enable && host.index != this.index) (lib.attrValues mylib.hosts);
  addresses = family: lib.concatMapStringsSep ", " (host: host.networks.dn42.${family}) nodes;
  device = name: peer: "${peer.peering.network}-${name}";
  interfaces = lib.concatStringsSep ", " (lib.mapAttrsToList (name: peer: ''"${device name peer}"'') peers);
  # Each BGP listener is shared by all peers. Match the tunnel, remote
  # endpoint and local endpoint, including link-local IPv6 sessions.
  peerRules = lib.concatStrings (lib.mapAttrsToList
    (name: peer:
      let
        a = peer.addressing;
        endpoint = family: src: dst: lib.optionalString (src != null && dst != null) ''
          iifname "${device name peer}" ${family} saddr ${src} ${family} daddr ${dst} tcp dport 179 accept
          iifname "${device name peer}" ${family} saddr ${src} ${family} daddr ${dst} tcp sport 179 ct direction reply ct state established accept
        '';
      in
      lib.optionalString (!peer.peering.mpbgp) (endpoint "ip" a.peerIPv4 a.myIPv4)
      + endpoint "ip6" a.peerIPv6 a.myIPv6
      + endpoint "ip6" a.peerIPv6LinkLocal a.myIPv6LinkLocal)
    peers);
  active = peers != { };
in
{
  # Unknown tunnels cannot fall through to a generic SSH, SLK or transit
  # accept. Hosts with no external peer only need these three drops.
  earlyInputRules = ''
    ${lib.optionalString active ''iifname { ${interfaces} } jump dn42_input''}
    iifname "dn42-*" counter drop
  '';
  earlyForwardRules = ''
    ${lib.optionalString active ''iifname { ${interfaces} } jump dn42_from_peer''}
    iifname "dn42-*" counter drop
    ${lib.optionalString active ''oifname { ${interfaces} } jump dn42_from_slk''}
    oifname "dn42-*" counter drop
  '';
  tables.filter.content = lib.mkIf active (lib.mkBefore ''
    # A valid return path may use either peer. Keep local, management
    # and Podman ranges out even when a broader DN42 route covers them.
    set dn42_remote4 { type ipv4_addr; flags interval; elements = { 10.0.0.0/8, 172.20.0.0/14, 172.31.0.0/16 }; }
    set dn42_exclude4 { type ipv4_addr; flags interval; elements = { 172.20.190.0/26, 10.88.0.0/16, 10.89.0.0/24 }; }
    set dn42_exclude6 { type ipv6_addr; flags interval; elements = { fd6a:11d4:cacb::/48, fdbc:f9dc:67ad::/48, fd7a:115c:a1e0::/48 }; }
    chain dn42_source {
        ip saddr @dn42_exclude4 counter drop
        ip6 saddr @dn42_exclude6 counter drop
        ip saddr @dn42_remote4 fib saddr oifname { ${interfaces} } return
        ip6 saddr fd00::/8 fib saddr oifname { ${interfaces} } return
        counter drop
    }
    chain dn42_destination {
        ip daddr @dn42_exclude4 counter drop
        ip6 daddr @dn42_exclude6 counter drop
        ip daddr @dn42_remote4 accept
        ip6 daddr fd00::/8 accept
        counter drop
    }
    chain dn42_local {
        ct state related meta l4proto { icmp, ipv6-icmp } accept
        jump dn42_source
        ct direction reply ct state established accept
        ${lib.optionalString local.anycastDns ''
          meta l4proto { tcp, udp } th dport 53 accept
        ''}
        icmp type echo-request accept
        icmpv6 type echo-request accept
        counter drop
    }
    chain dn42_input {
        ct state invalid counter drop
        ${peerRules}
        ip daddr { ${local.IPv4}, ${SLK_NET_ANYCAST_DNS_IPv4} } jump dn42_local
        ip6 daddr { ${local.IPv6}, ${SLK_NET_ANYCAST_DNS_IPv6} } jump dn42_local
        counter drop
    }
    chain dn42_return {
        ct direction reply ct state { established, related } accept
        icmp type echo-request accept
        icmpv6 type echo-request accept
        counter drop
    }
    chain dn42_from_peer {
        jump dn42_source
        oifname { ${interfaces} } jump dn42_destination
        oifname "zt-slk0" ip daddr { ${addresses "IPv4"} } jump dn42_return
        oifname "zt-slk0" ip6 daddr { ${addresses "IPv6"} } jump dn42_return
        counter drop
    }
    chain dn42_from_slk {
        iifname "zt-slk0" ip saddr { ${addresses "IPv4"} } jump dn42_destination
        iifname "zt-slk0" ip6 saddr { ${addresses "IPv6"} } jump dn42_destination
        counter drop
    }
  '');
}
