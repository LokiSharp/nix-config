{ config
, lib
, pkgs
, ...
}:

with lib;

let
  cfg = config.modules.server.proxy;
in
{
  options.modules.server.proxy = {
    enable = mkEnableOption "Sing-box Proxy Server";

    port = mkOption {
      type = types.int;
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

    # Directly generate the full config via template to avoid redundancy
    sops.templates."sing-box.json" = {
      content = builtins.toJSON {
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

    # Inject Template into the service
    systemd.services.sing-box = {
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        User = lib.mkForce "sing-box";
        AmbientCapabilities = [
          "CAP_NET_BIND_SERVICE"
          "CAP_NET_ADMIN"
        ];
        CapabilityBoundingSet = [
          "CAP_NET_BIND_SERVICE"
          "CAP_NET_ADMIN"
        ];
        ExecStart = lib.mkForce [
          ""
          "${pkgs.sing-box}/bin/sing-box run -c ${config.sops.templates."sing-box.json".path}"
        ];
      };
    };

    networking.firewall.allowedTCPPorts = [
      80
      cfg.port
    ];
    networking.firewall.allowedUDPPorts = [
      cfg.port
    ];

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

    systemd.services.caddy.serviceConfig.Type = "simple";

    # BBR Congestion Control
    boot.kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };
  };
}
