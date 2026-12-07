{
  flake.modules.nixos.victoriaMetrics =
    {
      flake-self,
      config,
      lib,
      ...
    }:
    let
      serviceName = "vm";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8428;
      listenUrl = "http://${config.services.victoriametrics.listenAddress}";
    in
    {
      config = lib.mkIf config.services.victoriametrics.enable {
        services.victoriametrics = {
          listenAddress = lib.mkDefault "${listenAddress}:${toString listenPort}";
          retentionPeriod = lib.mkDefault "3";

          extraOptions = [
            "-promscrape.dropOriginalLabels=false"
            "-enableTCP6"
          ];

          prometheusConfig.scrape_configs = lib.mkBefore (
            [
              {
                job_name = "victoriametrics";
                scrape_interval = "30s";
                static_configs = [
                  {
                    targets = [ config.services.victoriametrics.listenAddress ];
                    labels = {
                      machine = config.networking.hostName;
                      source = "local";
                      type = "victoriametrics";
                    };
                  }
                ];
                metric_relabel_configs = [
                  {
                    source_labels = [ "__name__" ];
                    regex = "flag";
                    action = "drop";
                  }
                ];
              }
            ]
            ++ lib.optionals config.services.prometheus.exporters.zfs.enable [
              {
                job_name = "zfs-exporter";
                static_configs = [
                  {
                    targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.zfs.port}" ];
                    labels = {
                      machine = config.networking.hostName;
                      source = "local";
                      type = "zfs-exporter";
                    };
                  }
                ];
              }
            ]
          );
        };

        services.grafana.provision.alerting.rules.settings.groups = lib.importJSON ./victoria.alerts.json;

        # grafana datasource
        services.grafana.provision.datasources.settings.datasources = [
          {
            name = "VictoriaMetrics";
            # alert rules reference the datasource by uid
            uid = "P4169E866C3094E38";
            type = "prometheus";
            access = "proxy";
            url = "http://${config.services.victoriametrics.listenAddress}";
            isDefault = true;
          }
        ];

        # --- homepage ---

        services.homepage-dashboard.services = [
          {
            "monitoring" = [
              {
                "VictoriaMetrics" = {
                  href = "https://${localHost}";
                  icon = "sh-victoriametrics-light";
                  description = "metrics database";
                  siteMonitor = listenUrl;
                };
              }
            ];
          }
        ];

        # --- gatus ---

        services.gatus.settings.endpoints = [
          {
            name = "VictoriaMetrics";
            # backend check on purpose: the edge is forward-auth, tinyauth answers 302 without reaching the service
            url = listenUrl;
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        # --- caddy ---

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
          reverse_proxy ${listenUrl}
        '';

        services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
          APPS_VM_CONFIG_DOMAIN = localHost;
          APPS_VM_OAUTH_GROUPS = "monitoring,admin";
        };
      };
    };
}
