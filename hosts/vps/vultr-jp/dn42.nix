{ mysecrets, ... }:
{
  sops.secrets.wg-priv = {
    sopsFile = "${mysecrets}/server/wg-priv.yaml";
    key = "key";
  };

  services.dn42 = {
    sunnet = {
      remoteASN = 4242423088;
      # One link-local BGP session carries both families. Keep the IPv4
      # point-to-point address on the tunnel for the data plane.
      peering.mpbgp = true;
      tunnel = {
        type = "wireguard";
        localPort = 23088;
        remoteAddress = "tyo1-jp.dn42.6700.cc";
        remotePort = 23888;
        wireguardPubkey = "b3gUz8an2+wSCvXAwuxGR7AnxKDUqqQMd1+LASo93R0=";
      };
      addressing = {
        peerIPv4 = "172.21.100.190";
        peerIPv6LinkLocal = "fe80::3088:190";
      };
    };
    chimon = {
      remoteASN = 4242423868;
      tunnel = {
        type = "wireguard";
        localPort = 23868;
        remoteAddress = "tyo.dn42.cio.bz";
        remotePort = 23888;
        wireguardPubkey = "Bh8/7a6H2u3VOxsA8o81FYpKUgXRJYajFQjE+PwuXlE=";
      };
      addressing = {
        peerIPv4 = "172.21.65.161";
        peerIPv6 = "fdc4:c9b0:e83e:392::1";
      };
    };
  };
}
