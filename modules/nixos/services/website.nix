{ config, ... }:
let
  localHost = "fosskar.${config.flake.domains.local}";
  statsHost = "stats.${config.flake.domains.local}";
in
{
  nixfiles.features.website = {
    exports.homepage = [
      {
        "tools" = [
          {
            "fosskar" = {
              href = "https://${localHost}/";
              icon = "https://${localHost}/icon.png";
              description = "website: blog, wiki, cv";
              siteMonitor = "https://${localHost}/";
            };
          }
          {
            "Liwan" = {
              href = "https://${statsHost}/";
              icon = "mdi-chart-line";
              description = "website visits, analytics";
              siteMonitor = "https://${statsHost}/";
            };
          }
        ];
      }
    ];

    nixos =
      {
        config,
        flake-self,
        inputs,
        lib,
        pkgs,
        ...
      }:
      let
        sitePort = 8086;
        frontPort = 8087;
        statsPort = 8088;
        entity = "website";
        liwan = lib.getExe pkgs.local.liwan;
        liwanConfig = (pkgs.formats.toml { }).generate "liwan.config.toml" {
          base_url = "https://${statsHost}";
          listen = "127.0.0.1:${toString statsPort}";
          data_dir = "/var/lib/liwan";
        };
        publicHost = "simon.${flake-self.domains.public}";
      in
      {
        services.caddy.virtualHosts = {
          ${localHost}.extraConfig = ''
            reverse_proxy 127.0.0.1:${toString sitePort}
          '';

          ${statsHost}.extraConfig = ''
            reverse_proxy 127.0.0.1:${toString statsPort}
          '';

          # anubis backend: serves site + liwan /script.js and /api/event under the public host
          "http://:${toString frontPort}" = {
            logFormat = "output file ${config.services.caddy.logDir}/access-website.log";
            extraConfig = ''
              bind 127.0.0.1
              @stats path /script.js /api/event
              handle @stats {
                reverse_proxy 127.0.0.1:${toString statsPort} {
                  # restore visitor IP from netbird-proxy X-Real-Ip (caddy overwrites X-Forwarded-For)
                  header_up X-Forwarded-For {http.request.header.X-Real-Ip}
                }
              }
              handle {
                reverse_proxy 127.0.0.1:${toString sitePort}
              }
            '';
          };
        };

        services.static-web-server = {
          enable = true;
          listen = "127.0.0.1:${toString sitePort}";
          root = inputs.website.packages.${pkgs.stdenv.hostPlatform.system}.default;
        };

        clan.core.vars.generators.liwan = {
          prompts.password = {
            description = "password for the liwan dashboard user simon";
            type = "hidden";
            persist = true;
          };
          files."password".restartUnits = [
            "liwan.service"
            "liwan-configure.service"
          ];
        };

        systemd.services.liwan = {
          description = "liwan web analytics";
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          serviceConfig = {
            DynamicUser = true;
            StateDirectory = "liwan";
            LoadCredential = [
              "password:${config.clan.core.vars.generators.liwan.files."password".path}"
            ];
            # sync password before start while liwan's db is unlocked
            ExecStartPre = pkgs.writeShellScript "liwan-user" ''
              password=$(cat "$CREDENTIALS_DIRECTORY/password")
              if ${liwan} --config ${liwanConfig} users | grep -q -- "- simon "; then
                ${liwan} --config ${liwanConfig} update-password simon "$password"
              else
                ${liwan} --config ${liwanConfig} add-user --admin true simon "$password"
              fi
            '';
            ExecStart = "${liwan} --config ${liwanConfig}";
            Restart = "on-failure";
          };
        };

        systemd.services.liwan-configure = {
          description = "create the liwan entity and project for the website";
          after = [ "liwan.service" ];
          requires = [ "liwan.service" ];
          wantedBy = [ "multi-user.target" ];
          path = [ pkgs.curl ];
          serviceConfig = {
            Type = "oneshot";
            DynamicUser = true;
            RuntimeDirectory = "liwan-configure";
            LoadCredential = [
              "password:${config.clan.core.vars.generators.liwan.files."password".path}"
            ];
          };
          script = ''
            api=http://127.0.0.1:${toString statsPort}/api/dashboard
            jar=$RUNTIME_DIRECTORY/cookies
            json() { curl --silent --show-error --cookie "$jar" --cookie-jar "$jar" \
              --header 'Content-Type: application/json' --retry 10 --retry-connrefused "$@"; }
            ${pkgs.jq}/bin/jq --null-input --rawfile p "$CREDENTIALS_DIRECTORY/password" \
              '{username: "simon", password: $p}' | json --fail --data @- "$api/auth/login" >/dev/null
            json --data '{"id":"${entity}","displayName":"${publicHost}","projects":[]}' "$api/entity"
            json --data '{"displayName":"${publicHost}","visibility":"private","entities":["${entity}"]}' \
              "$api/project/${entity}"
          '';
        };

        services.anubis.instances.website.settings = {
          TARGET = "http://127.0.0.1:${toString frontPort}";
          BIND = "0.0.0.0:8098";
          BIND_NETWORK = "tcp";
          METRICS_BIND = "127.0.0.1:8099";
          METRICS_BIND_NETWORK = "tcp";
          REDIRECT_DOMAINS = publicHost;
          OG_PASSTHROUGH = true;
        };

        clan.core.state.liwan.folders = [ "/var/lib/private/liwan" ];
      };
  };
}
