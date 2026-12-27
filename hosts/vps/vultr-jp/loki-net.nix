{ config, mysecrets, ... }:
{
  sops.secrets.bird-bgp-password = {
    sopsFile = "${mysecrets}/server/bird-bgp-password.yaml";
    key = "password";
  };
  sops.templates."bird-bgp-password.conf" = {
    content = ''
      authentication md5;
      password "${config.sops.placeholder.bird-bgp-password}";
    '';
    mode = "0400";
    owner = "bird";
  };

  services.loki-net = {
    vultr = {
      remoteASN = 64515;
      peerBgpPasswordConf = config.sops.templates."bird-bgp-password.conf".path;
      multihop = 2;
      exportPrependCount = 3;
      addressing = {
        peerIPv4 = "169.254.169.254";
        peerIPv6 = "2001:19f0:ffff::1";
        peerIPv6Gateway = "fe80::fc00:5ff:fe3a:2641%ens3";
      };
    };
  };
}
