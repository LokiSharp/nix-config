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
  homePeers = map (name: mylib.hosts.${lib.toLower name}.networks.slk-net)
    (lib.remove localName homeNames);
  vpsPeers = map (host: host.networks.tailscale)
    (lib.filter (host: host.kind == "vps" && host.features.tailscale.enable) (lib.attrValues mylib.hosts));
  addresses = family: peers: lib.concatMapStringsSep ", " (peer: peer.${family}) peers;
  newSsh = "tcp dport ${toString configLib.this.sshPort} ct state new";
in
{
  # Filter at the receiving host before the generic port allow. On SLK
  # only the other home nodes administer us. Tailscale also has personal
  # clients outside the fleet, so block just the registered VPS addresses.
  networking.nftables.earlyInputRules = lib.mkIf (builtins.elem localName homeNames) (lib.mkAfter ''
    iifname "zt-slk0" ${newSsh} ip saddr != { ${addresses "IPv4" homePeers} } counter drop
    iifname "zt-slk0" ${newSsh} ip6 saddr != { ${addresses "IPv6" homePeers} } counter drop
    ${lib.optionalString (vpsPeers != [ ]) ''
      iifname "tailscale0" ${newSsh} ip saddr { ${addresses "IPv4" vpsPeers} } counter drop
      iifname "tailscale0" ${newSsh} ip6 saddr { ${addresses "IPv6" vpsPeers} } counter drop
    ''}
  '');
}
