{
  flake.modules.nixos.caddy =
    {
      flake-self,
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    {
      config = {
        clan.core.vars.generators.caddy = {
          prompts."desec_token" = {
            description = "deSEC API token for ACME dns-01 challenge";
            persist = true;
          };
          files."envfile" = {
            owner = config.services.caddy.user;
            group = config.services.caddy.group;
          };
          script = ''
            echo "DESEC_TOKEN=$(cat "$prompts/desec_token")" > "$out/envfile"
          '';
        };

        services.caddy = {
          enable = true;
          package = pkgs.local.caddy;
          email = flake-self.domains.acmeEmail;
          # the default tcp admin endpoint accepts /load from any local uid;
          # ExecReload reads this address from the config
          globalConfig = ''
            admin unix//run/caddy/admin.sock
            acme_dns desec {
              token {env.DESEC_TOKEN}
            }
            servers {
              metrics {
                per_host
              }
            }
          '';
          extraConfig = ''
            http://127.0.0.1:2019 {
              bind 127.0.0.1
              metrics /metrics
            }

            (tinyauth) {
              forward_auth 127.0.0.1:9092 {
                uri /api/auth/caddy
                copy_headers Remote-User Remote-Groups Remote-Name Remote-Email
              }
            }
          '';
          virtualHosts."*.${flake-self.domains.local}".extraConfig = "";
        };

        # per-host request and status metrics from the loopback metrics site
        services.telegraf.extraConfig.inputs.prometheus = lib.mkIf config.services.telegraf.enable [
          {
            urls = [ "http://127.0.0.1:2019/metrics" ];
            metric_version = 2;
            fieldinclude = [ "caddy_http_*" ];
          }
        ];

        networking.firewall = {
          allowedTCPPorts = [
            80
            443
          ];
          allowedUDPPorts = [
            443 # HTTP/3 (QUIC)
          ];
        };

        # alert while renewal can still be fixed: caddy renews at 1/3 lifetime
        # remaining (~30d); a cert under 10d means renewal has failed for weeks
        services.gatus.settings.endpoints = [
          {
            name = "Caddy TLS wildcard";
            url = "https://caddy.${flake-self.domains.local}";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "6h";
            conditions = [ "[CERTIFICATE_EXPIRATION] > 240h" ];
          }
        ];

        systemd.services.caddy.serviceConfig = {
          EnvironmentFile = config.clan.core.vars.generators.caddy.files."envfile".path;
          RuntimeDirectory = "caddy";
          RuntimeDirectoryMode = "0700";
        };
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = [
          {
            directory = "/var/lib/caddy";
            user = "caddy";
            group = "caddy";
          }
        ];
      };
    };
}
