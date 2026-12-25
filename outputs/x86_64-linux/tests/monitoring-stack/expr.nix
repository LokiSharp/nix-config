{ lib
, inputs
, mylib
, outputs
, ...
}:
let
  serverConfig = outputs.nixosConfigurations.Server-NixOS.config;
  inherit (serverConfig.services) caddy;
  homepage = serverConfig.virtualisation.oci-containers.containers.homepage;
  homepageServices = builtins.readFile (
    mylib.relativeToRoot "hosts/server-nixos/services/oci-containers/homepage/config/services.yaml"
  );
  auth = serverConfig.sops.secrets.monitoring-password-hash or null;
  env = serverConfig.sops.templates.monitoring-auth-env or null;
  scrapeConfigs = serverConfig.services.victoriametrics.prometheusConfig.scrape_configs;
  jobNames = map (config: config.job_name) scrapeConfigs;
  scrapeTargets = lib.concatMap
    (
      job: lib.concatMap (static: static.targets or [ ]) (job.static_configs or [ ])
    )
    scrapeConfigs;
  rules = builtins.readFile (
    mylib.relativeToRoot "hosts/server-nixos/services/monitoring/alert_rules/monitoring-stack.yml"
  );
in
{
  monitoringBackendsLocal =
    serverConfig.services.victoriametrics.listenAddress == "127.0.0.1:9090"
    && serverConfig.services.prometheus.alertmanager.listenAddress == "127.0.0.1"
    && serverConfig.services.prometheus.alertmanager.webExternalUrl == "https://alertmanager.slk.moe"
    && serverConfig.services.vmalert.instances."".settings."datasource.url" == "http://localhost:9090"
    && serverConfig.services.vmalert.instances."".settings."notifier.url" == [ "http://localhost:9093" ];
  monitoringAuthRuntime =
    if builtins.pathExists "${inputs.mysecrets}/server/monitoring-auth.yaml" then
      auth.key == "password_hash"
      && auth.owner == "root" && auth.mode == "0400"
      && env.owner == "root" && env.mode == "0400"
      && env.restartUnits == [ "caddy.service" ]
      && caddy.environmentFile == env.path
      && lib.hasInfix "MONITORING_PASSWORD_HASH=${serverConfig.sops.placeholder.monitoring-password-hash}" env.content
    else
      auth == null && env == null && caddy.environmentFile == null;
  monitoringSecretServerOnly = lib.all
    (system: !(system.config.sops.secrets ? monitoring-password-hash))
    (builtins.attrValues (removeAttrs outputs.nixosConfigurations [ "Server-NixOS" ]));
  homepageHealthOnly =
    lib.hasInfix "siteMonitor: https://prometheus.slk.moe/health" homepageServices
    && builtins.elem "--ip=10.88.0.250" homepage.extraOptions
    && builtins.elem "--add-host=prometheus.slk.moe:10.88.0.1" homepage.extraOptions
    && homepage.environmentFiles == [ ];
  grafanaKeepsNativeLogin =
    lib.hasInfix "reverse_proxy http://localhost:3351" caddy.virtualHosts."grafana.slk.moe".extraConfig
    && !(lib.hasInfix "basic_auth" caddy.virtualHosts."grafana.slk.moe".extraConfig);
  selfScrapeJobsConfigured = lib.all (job: builtins.elem job jobNames) [
    "victoriametrics"
    "vmalert"
    "alertmanager"
  ];
  localAppExportersScrapedOnLoopback = lib.all (target: builtins.elem target scrapeTargets) [
    "127.0.0.1:8880"
    "127.0.0.1:9187"
  ];
  localAppExportersNotScrapedOnLan =
    !lib.any (target: lib.hasSuffix ":9187" target) (
      lib.filter (target: !(lib.hasPrefix "127.0.0.1:" target)) scrapeTargets
    );
  vmalertListensLocalhost =
    serverConfig.services.vmalert.instances."".settings."httpListenAddr" or "" == "127.0.0.1:8880";
  postgresExporterListensLocalhost =
    serverConfig.services.prometheus.exporters.postgres.listenAddress == "127.0.0.1";
  monitoringRulesEnabled = lib.any
    (
      rule: lib.hasSuffix "monitoring-stack.yml" (toString rule)
    )
    serverConfig.services.vmalert.instances."".settings.rule;
  dormantClusterRulesDisabled =
    lib.all
      (
        file:
          !lib.any
            (
              rule: lib.hasSuffix file (toString rule)
            )
            serverConfig.services.vmalert.instances."".settings.rule
      )
      [
        "kubestate-exporter.yml"
        "etcd_embedded-exporter.yml"
        "istio_embedded-exporter.yml"
      ];
  ruleEvaluationErrorsAlertConfigured = lib.hasInfix "increase(vmalert_alerting_rules_errors_total[15m])" rules;
  alertDeliveryErrorsAlertConfigured = lib.hasInfix "increase(vmalert_alerts_send_errors_total[15m])" rules;
  emailFailuresAlertConfigured = lib.hasInfix "alertmanager_notifications_failed_total{integration=\"email\"}[15m]" rules;
}
