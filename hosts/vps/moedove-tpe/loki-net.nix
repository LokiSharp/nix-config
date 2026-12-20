{ config, lib, mysecrets, ... }:
let
  passwords = [ "chief-rs-password" "tpix-rs-password" ];
in
{
  sops.secrets = lib.genAttrs passwords (key: {
    inherit key;
    sopsFile = "${mysecrets}/server/moedove-bgp.yaml";
  });
  sops.templates = lib.genAttrs (map (name: "${name}.conf") passwords) (name: {
    content = ''
      authentication md5;
      password "${config.sops.placeholder.${lib.removeSuffix ".conf" name}}";
    '';
    mode = "0400";
    owner = "bird";
  });

  services.loki-net = {
    chief-rs = {
      remoteASN = 17408;
      peerBgpPasswordConf = config.sops.templates."chief-rs-password.conf".path;
      addressing = {
        peerIPv4 = "113.21.83.177";
        peerIPv6 = "2405:7e00:1:7408:113:21:83:175";
      };
    };

    tpix-rs1 = {
      remoteASN = 10133;
      peerBgpPasswordConf = config.sops.templates."tpix-rs-password.conf".path;
      addressing = {
        peerIPv4 = "203.163.222.253";
        peerIPv6 = "2406:d400:1:133:203:163:222:253";
      };
    };

    tpix-rs2 = {
      remoteASN = 10133;
      peerBgpPasswordConf = config.sops.templates."tpix-rs-password.conf".path;
      addressing = {
        peerIPv4 = "203.163.222.254";
        peerIPv6 = "2406:d400:1:133:203:163:222:254";
      };
    };

    he = {
      remoteASN = 6939;
      exportPrependCount = 2;
      addressing = {
        peerIPv4 = "203.163.222.43";
        peerIPv6 = "2406:d400:1:133:203:163:222:43";
      };
    };
  };
}
