{ config
, lib
, mylib
, myvars
, ...
}:
let
  caddyDataDir = "/data/apps/caddy";
  caddyLogDir = "/var/log/caddy";
  homepageAddress = "10.88.0.250";
  homepageGateway = "10.88.0.1";
  serverAddress = myvars.networking.hostsAddr.Server-NixOS.ipv4;
  ovhAddress = mylib.hosts.ovh-ca-east-bhs.networks.slk-net.IPv4;
  hasMonitoringAuth = config.sops.secrets ? monitoring-password-hash;
  hostCommonConfig = ''
    encode zstd gzip
    tls ${../../../certs/ecc-server.crt} ${config.sops.secrets."caddy-ecc-server.key".path} {
      protocols tls1.3 tls1.3
    }
  '';
  # Keep probes separate from authenticated traffic, even if the secret is
  # absent during a rollout. Match the TCP peer and the full, original URI.
  monitoringHost =
    { upstream
    , healthPath
    , probeAddresses
    , readOnly ? false
    }:
    ''
      ${hostCommonConfig}
      @probe {
        remote_ip ${lib.concatStringsSep " " probeAddresses}
        method GET HEAD
        vars {http.request.uri} ${healthPath}
      }
      route {
        reverse_proxy @probe ${upstream} {
          rewrite ${healthPath}?
          header_up -Authorization
        }
        ${lib.optionalString hasMonitoringAuth ''
          basic_auth {
            monitor {env.MONITORING_PASSWORD_HASH}
          }
          ${lib.optionalString readOnly ''
            # Allow VMUI and queries. Ingestion, deletion, snapshots and reload
            # stay local, including alternate paths supported by VictoriaMetrics.
            @read {
              method GET HEAD POST
              path / /vmui /vmui/* /graph /graph/* /health /targets /service-discovery /metrics /metric-relabel-debug /expand-with-exprs
              path /api/v1/query /api/v1/query_range /api/v1/series /api/v1/labels /api/v1/label/*/values /api/v1/metadata /api/v1/targets
              path /api/v1/status/tsdb /api/v1/status/top_queries /api/v1/status/active_queries /api/v1/status/metric_names_stats /api/v1/status/buildinfo
              path /api/v1/export /api/v1/export/csv
            }
          ''}
          reverse_proxy ${lib.optionalString readOnly "@read "}${upstream} {
            header_up -Authorization
          }
        ''}
        respond 403
      }
    '';
  # An explicit http:// site stops Caddy from redirecting this host to HTTPS.
  sub2apiProxy = ''
    reverse_proxy http://localhost:8080 {
      header_up Host {http.request.host}
      header_up X-Real-IP {http.request.remote.host}
      header_up X-Forwarded-For {http.request.header.X-Forwarded-For}
      header_up X-Forwarded-Proto {scheme}
      header_up X-Forwarded-Host {http.request.host}
      header_up Upgrade {http.request.header.Upgrade}
      header_up Connection {http.request.header.Connection}
      flush_interval -1
      transport http {
          dial_timeout 30s
          read_timeout 0
          write_timeout 0
      }
    }
  '';
in
{
  deployment.healthChecks.requiredUnits = [ "caddy" ];

  # Pin only Homepage on the default Podman bridge. No monitoring credentials
  # or exemptions for other containers are needed.
  virtualisation.oci-containers.containers.homepage.extraOptions = [
    "--ip=${homepageAddress}"
    "--add-host=prometheus.slk.moe:${homepageGateway}"
  ];
  networking.nftables = {
    podmanHttpsClients = [ homepageAddress ];
    # The Prometheus probe uses the gateway. The three other dashboard
    # probes resolve to Caddy on this machine's LAN address.
    podmanInputRules = ''
      ip saddr ${homepageAddress} ip daddr ${homepageGateway} meta l4proto { tcp, udp } th dport 53 accept
      ip saddr ${homepageAddress} ip daddr { ${homepageGateway}, ${serverAddress} } tcp dport 443 accept
    '';
  };

  warnings = lib.optional (!hasMonitoringAuth)
    "Monitoring login is disabled until mysecrets contains server/monitoring-auth.yaml. Only the configured health probes are allowed.";

  sops.templates."monitoring-auth-env" = lib.mkIf hasMonitoringAuth {
    content = ''
      MONITORING_PASSWORD_HASH=${config.sops.placeholder.monitoring-password-hash}
    '';
    owner = "root";
    mode = "0400";
    restartUnits = [ "caddy.service" ];
  };

  services.caddy = {
    enable = true;
    environmentFile = lib.mkIf hasMonitoringAuth config.sops.templates."monitoring-auth-env".path;
    # Reload Caddy instead of restarting it when configuration file changes.
    enableReload = true;
    user = "caddy"; # User account under which caddy runs.
    dataDir = caddyDataDir;
    logDir = caddyLogDir;

    # Additional lines of configuration appended to the global config section of the Caddyfile.
    # Refer to https://caddyserver.com/docs/caddyfile/options#global-options for details on supported values.
    globalConfig = ''
      http_port    80
      https_port   443
      auto_https   disable_certs
    '';

    virtualHosts = {
      # Dashboard
      "homepage.slk.moe".extraConfig = ''
        ${hostCommonConfig}
        reverse_proxy http://localhost:54401
      '';

      # https://caddyserver.com/docs/caddyfile/directives/file_server
      "file.slk.moe".extraConfig = ''
        root * ${caddyDataDir}/fileserver/
        ${hostCommonConfig}
        file_server browse {
          hide .git
          precompressed zstd br gzip
        }
      '';
      "git.slk.moe".extraConfig = ''
        ${hostCommonConfig}
        encode zstd gzip
        reverse_proxy http://localhost:3301
      '';

      # Monitoring
      "grafana.slk.moe".extraConfig = ''
        ${hostCommonConfig}
        encode zstd gzip
        reverse_proxy http://localhost:3351
      '';
      "prometheus.slk.moe".extraConfig = monitoringHost {
        upstream = "http://${config.services.victoriametrics.listenAddress}";
        healthPath = "/health";
        probeAddresses = [ ovhAddress homepageAddress ];
        readOnly = true;
      };
      # Never proxy or redirect a plaintext remote-write POST.
      "http://prometheus.slk.moe".extraConfig = ''
        @browse method GET HEAD
        redir @browse https://prometheus.slk.moe{uri} 308
        respond 403
      '';
      "alertmanager.slk.moe".extraConfig = monitoringHost {
        upstream = "http://${config.services.prometheus.alertmanager.listenAddress}:${toString config.services.prometheus.alertmanager.port}";
        healthPath = "/-/healthy";
        probeAddresses = [ ovhAddress ];
      };

      "sub2api.slk.moe".extraConfig = ''
        ${hostCommonConfig}
        ${sub2apiProxy}
      '';
      "http://sub2api.slk.moe".extraConfig = ''
        encode zstd gzip
        ${sub2apiProxy}
      '';
    };
  };
  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  systemd.services.caddy.serviceConfig = {
    Environment = lib.mkAfter [
      "HOME=${caddyDataDir}"
      "XDG_CONFIG_HOME=${caddyDataDir}/.config"
      "XDG_DATA_HOME=${caddyDataDir}/.local/share"
      "XDG_CACHE_HOME=${caddyDataDir}/.cache"
    ];
    ReadWritePaths = lib.mkAfter [ caddyLogDir ];
    NotifyAccess = "all";
    User = "caddy";
    Group = "caddy";
  };

  # Create Directories
  # https://www.freedesktop.org/software/systemd/man/latest/tmpfiles.d.html#Type
  systemd.tmpfiles.rules = [
    "d ${caddyDataDir} 0750 caddy caddy - -"
    "d ${caddyDataDir}/.config 0750 caddy caddy - -"
    "d ${caddyDataDir}/.local 0750 caddy caddy - -"
    "d ${caddyDataDir}/.local/share 0750 caddy caddy - -"
    "d ${caddyDataDir}/.cache 0750 caddy caddy - -"
    "d ${caddyLogDir} 0750 caddy caddy - -"
    "d ${caddyDataDir}/fileserver/ 0755 caddy caddy - -"
    # directory for virtual machine's images
    "d ${caddyDataDir}/fileserver/vms 0755 caddy caddy - -"
  ];
}
