{
  nixfiles.features.crowdsec.nixos =
    {
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    {
      config = {
        services.crowdsec = {
          enable = true;
          autoUpdateService = true;

          settings = {
            config = {
              common.log_level = "warning";
              config_paths = {
                # keep mutable hub symlinks and generated configs out of /etc/crowdsec
                config_dir = "/var/lib/crowdsec/config";
                # data_dir defaulted to state/ before the nixpkgs module rewrite; keeps the db and hub
                data_dir = "/var/lib/crowdsec/state";
              };
              db_config.use_wal = true;
              api.server = {
                enable = true;
                listen_uri = "127.0.0.1:8085";
                online_client.credentials_path = "/var/lib/crowdsec/state/online_api_credentials.yaml";
              };
              api.client.credentials_path = "/var/lib/crowdsec/state/local_api_credentials.yaml";
              plugin_config = {
                user = "crowdsec";
                group = "crowdsec";
              };
              prometheus = {
                enabled = true;
                level = "full";
                listen_addr = "127.0.0.1";
                listen_port = 6061;
              };
            };

            acquisitions = [
              {
                source = "journalctl";
                # only root syslog entries may feed ban scenarios (/dev/log is world-writable)
                journalctl_filter = [
                  "_TRANSPORT=syslog"
                  "_UID=0"
                ];
                labels.type = "syslog";
              }
            ];
          };

          hub.collections = [
            "crowdsecurity/linux-lpe"
            "crowdsecurity/sshd-impossible-travel"
            "crowdsecurity/appsec-virtual-patching"
            "crowdsecurity/appsec-generic-rules"
          ];
        };

        services.crowdsec-firewall-bouncer = {
          enable = true;
          createRulesets = false;
          settings.mode = "nftables";
          registerBouncer.enable = true;
        };

        # run before traefik-connlimit (filter - 1) and nixos-fw (filter)
        networking.nftables.tables = {
          crowdsec = {
            family = "ip";
            content = ''
              set crowdsec-blacklists {
                type ipv4_addr
                flags timeout
              }

              chain crowdsec-chain {
                type filter hook input priority filter - 5; policy accept;
                ip saddr @crowdsec-blacklists counter drop
              }
            '';
          };
          crowdsec6 = {
            family = "ip6";
            content = ''
              set crowdsec6-blacklists {
                type ipv6_addr
                flags timeout
              }

              chain crowdsec6-chain {
                type filter hook input priority filter - 5; policy accept;
                ip6 saddr @crowdsec6-blacklists counter drop
              }
            '';
          };
        };

        # avoid tmpfiles conflict with DynamicUser StateDirectory symlink
        systemd.tmpfiles.settings."10-crowdsec-firewall-bouncer" = lib.mkForce { };

        # redirect default /etc/crowdsec paths to /var/lib for bare cscli/crowdsec invocations
        environment.etc = {
          "crowdsec/config.yaml".source =
            "${config.services.crowdsec.package}/share/crowdsec/config/config.yaml";
          "crowdsec/config.yaml.local".source =
            (pkgs.formats.yaml { }).generate "crowdsec-config.yaml.local"
              config.services.crowdsec.settings.config;
        };

        services.telegraf.extraConfig.inputs.prometheus = lib.mkIf config.services.telegraf.enable [
          {
            urls = [ "http://127.0.0.1:6061/metrics" ];
          }
        ];

        services.grafana.provision.dashboards.settings.providers = [
          {
            name = "crowdsec";
            folder = "Security";
            options.path = ./crowdsec.dashboard.json;
          }
        ];
        services.grafana.provision.alerting.rules.settings.groups = lib.importJSON ./crowdsec.alerts.json;

        systemd.services = {
          crowdsec-update-hub.serviceConfig.ExecStartPost = lib.mkForce "+systemctl restart crowdsec.service";

          crowdsec-firewall-bouncer-register.serviceConfig = {
            StateDirectory = lib.mkForce "crowdsec-firewall-bouncer-register";
            ReadWritePaths = [ "/var/lib/crowdsec" ];
          };
        };

        # upstream installs settings via tmpfiles without restarting crowdsec on edits
        systemd.services.crowdsec.restartTriggers = [
          (builtins.toJSON {
            inherit (config.services.crowdsec.settings)
              acquisitions
              parsers
              postOverflows
              scenarios
              profiles
              ;
          })
        ];
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = [
          {
            directory = "/var/lib/crowdsec";
            inherit (config.services.crowdsec) user group;
          }
        ];
      };
    };
}
