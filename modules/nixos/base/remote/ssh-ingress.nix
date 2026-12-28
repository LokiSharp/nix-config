{ config
, lib
, mylib
, myvars
, ...
}:
let
  configLib = mylib.withConfig config;
  homeNames = builtins.attrNames myvars.networking.hostsAddr;
  localName = config.networking.hostName;
  managed = builtins.elem localName homeNames || configLib.this.kind == "vps";
  homePeers = map (name: mylib.hosts.${lib.toLower name}.networks.slk-net)
    (lib.remove localName homeNames);
  vpsPeers = lib.mapAttrsToList (_: host: host.networks.tailscale)
    (lib.filterAttrs
      (name: host: name != lib.toLower localName && host.kind == "vps" && host.features.tailscale.enable)
      mylib.hosts);
  addresses = family: peers: lib.concatMapStringsSep ", " (peer: peer.${family}) peers;
  newSsh = "tcp dport ${toString configLib.this.sshPort} ct state new";
in
{
  # Only home nodes administer the fleet over SLK. Tailscale also has
  # personal clients, so exclude just the other registered VPS addresses.
  # Filter new connections at the destination without changing forwarding.
  networking.nftables.earlyInputRules = lib.mkIf managed (lib.mkAfter ''
    iifname "zt-slk0" ${newSsh} ip saddr != { ${addresses "IPv4" homePeers} } counter drop
    iifname "zt-slk0" ${newSsh} ip6 saddr != { ${addresses "IPv6" homePeers} } counter drop
    ${lib.optionalString (vpsPeers != [ ]) ''
      iifname "tailscale0" ${newSsh} ip saddr { ${addresses "IPv4" vpsPeers} } counter drop
      iifname "tailscale0" ${newSsh} ip6 saddr { ${addresses "IPv6" vpsPeers} } counter drop
    ''}
  '');
}
