{ nixfiles, ... }:
let
  serviceName = "search";
  localHost = "${serviceName}.${nixfiles.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8888;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.searxng = {
    ports = [ listenPort ];
    exports.homepage = [
      {
        "tools" = [
          {
            "SearXNG" = {
              href = "https://${localHost}";
              icon = "sh-searxng";
              description = "web search";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "SearXNG";
        url = "https://${localHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        pkgs,
        ...
      }:
      {
        clan.core.vars.generators.searxng = {
          files."secret-key".restartUnits = [
            "searx-init.service"
            "searx.service"
          ];
          runtimeInputs = [ pkgs.openssl ];
          script = ''
            printf 'SEARXNG_SECRET_KEY=' > "$out/secret-key"
            openssl rand -hex 32 >> "$out/secret-key"
          '';
        };

        services.searx = {
          enable = true;
          # keep Firefox UA requests coherent with Firefox's TLS/HTTP2 fingerprint
          package = pkgs.searxng.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ./searxng-firefox-ua-fingerprint.patch ];
          });
          redisCreateLocally = false;
          environmentFile = config.clan.core.vars.generators.searxng.files."secret-key".path;
          settings = {
            use_default_settings = true;
            server = {
              bind_address = listenAddress;
              port = listenPort;
              base_url = "https://${localHost}/";
              secret_key = "$SEARXNG_SECRET_KEY";
              limiter = false;
            };
            search.formats = [
              "html"
              "json"
            ];
          };
        };

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl}
        '';
      };
  };
}
