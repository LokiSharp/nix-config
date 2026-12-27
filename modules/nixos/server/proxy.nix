{ config
, lib
, mylib
, myvars
, pkgs
, ...
}:

with lib;

let
  cfg = config.modules.server.proxy;
  egress = import ./proxy-egress.nix {
    inherit lib mylib;
    inherit (cfg) port;
    blocked4 = myvars.networking.nonPublicIPv4;
  };
  # Reset both lists inherited from the packaged unit before adding caps.
  bindOnly = [ "" "CAP_NET_BIND_SERVICE" ];
in
{
  options.modules.server.proxy = {
    enable = mkEnableOption "Sing-box Proxy Server";

    port = mkOption {
      type = types.port;
      default = 443;
      description = "Port to listen on";
    };

    logLevel = mkOption {
      type = types.enum [
        "trace"
        "debug"
        "info"
        "warn"
        "error"
        "fatal"
        "panic"
      ];
      default = "warn";
      description = "Sing-box log level";
    };
  };

  config = mkIf cfg.enable {
    modules.secrets.server.proxy.enable = true;

    assertions = [{
      assertion = config.networking.nftables.enable && config.networking.nftables.tables.proxy_egress.enable;
      message = "The proxy requires its nftables egress policy.";
    }];
    networking = {
      firewall = {
        allowedTCPPorts = [ 80 cfg.port ];
        allowedUDPPorts = [ cfg.port ];
      };
      nftables = {
        tables.proxy_egress = egress.table;
        # The build sandbox has no service accounts. At runtime nft looks up
        # the local username because its numeric UID differs across hosts.
        preCheckRuleset = ''
          sed -i 's/meta skuid "sing-box" jump/meta skuid 65534 jump/' ruleset.conf
        '';
      };
    };

    # Directly generate the full config via template to avoid redundancy
    sops.templates."sing-box.json" = {
      content = builtins.toJSON {
        inherit (egress) route;
        log.level = cfg.logLevel;
        inbounds = [
          {
            type = "vless";
            tag = "vless-in";
            listen = "::";
            listen_port = cfg.port;
            users = [
              {
                uuid = config.sops.placeholder.PROXY_UUID;
                flow = "xtls-rprx-vision";
              }
            ];
            tls = {
              enabled = true;
              server_name = config.sops.placeholder.PROXY_SERVER_NAME;
              reality = {
                enabled = true;
                handshake = {
                  server = config.sops.placeholder.PROXY_SERVER_NAME;
                  server_port = 443;
                };
                private_key = config.sops.placeholder.PROXY_PRIVATE_KEY;
                short_id = [ config.sops.placeholder.PROXY_SHORT_ID ];
              };
            };
          }
          {
            type = "hysteria2";
            tag = "hy2-in";
            listen = "::";
            listen_port = cfg.port;
            users = [
              {
                name = "slk";
                password = config.sops.placeholder.PROXY_HY2_PASSWORD;
              }
            ];
            ignore_client_bandwidth = true;
            obfs = {
              type = "salamander";
              password = config.sops.placeholder.PROXY_HY2_OBFS;
            };
            tls = {
              enabled = true;
              server_name = "hy2.slk.moe";
              alpn = [ "h3" ];
              certificate_path = config.sops.secrets.PROXY_HY2_CERT.path;
              key_path = config.sops.secrets.PROXY_HY2_KEY.path;
            };
          }
        ];
        outbounds = [
          {
            type = "direct";
            tag = "direct";
          }
        ];
      };
      owner = "sing-box";
      mode = "0400";
      restartUnits = [ "sing-box.service" ];
    };

    users.users.sing-box = {
      isSystemUser = true;
      group = "sing-box";
    };
    users.groups.sing-box = { };

    services.sing-box.enable = true;
    deployment.healthChecks.requiredUnits = [
      "caddy"
      "sing-box"
    ];

    systemd = {
      tmpfiles.rules = [ "d /var/lib/sing-box-egress 0700 root root -" ];
      services.caddy.serviceConfig.Type = "simple";
      services.sing-box = {
        requires = [ "nftables.service" ];
        after = [ "nftables.service" ];
        # Keep the host firewall and SSH available even if the local prefix
        # file is missing. Only the proxy needs this deployment input.
        unitConfig.AssertFileNotEmpty = "/var/lib/sing-box-egress/home-v6.nft";
        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = lib.mkForce "sing-box";
          AmbientCapabilities = bindOnly;
          CapabilityBoundingSet = bindOnly;
          NoNewPrivileges = true;
          RestrictNamespaces = true;
          RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK" ];
          ExecStart = lib.mkForce [
            ""
            "${pkgs.sing-box}/bin/sing-box run -c ${config.sops.templates."sing-box.json".path}"
          ];
        };
      };
    };

    services.caddy = {
      enable = true;
      virtualHosts = {
        # Global HTTP redirection to HTTPS
        "http://" = {
          extraConfig = ''
            bind :80
            redir https://{host}{uri} permanent
            header Server AkamaiGHost
          '';
        };
      };
    };

    # BBR Congestion Control
    boot.kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };
  };
}
