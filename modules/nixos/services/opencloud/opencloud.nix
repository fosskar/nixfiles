{
  flake.modules.nixos.opencloud =
    {
      flake-self,
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    let
      dataDir = config.services.opencloud.environment.STORAGE_USERS_POSIX_ROOT;
      serviceName = "opencloud";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 9200;
      webListenPort = 9201;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      oidcIssuerUrl = "https://auth.${flake-self.domains.public}";

      oidcOrigins = [
        "https://auth.${flake-self.domains.local}"
        "https://auth.${flake-self.domains.public}"
      ];

      settingsFormat = pkgs.formats.yaml { };

      commonClientConfig = {
        public = true;
        # offline_access requires explicit consent on new authorization, not token refresh.
        consent_mode = "pre-configured";
        pre_configured_consent_duration = "1y";
        # extend refresh-token lifespan (default 90m) so idle native clients keep
        # their session; scoped to opencloud via the custom lifespan profile below.
        lifespan = "opencloud";
        authorization_policy = "users";
        claims_policy = "opencloud_groups";
        require_pkce = true;
        pkce_challenge_method = "S256";
        scopes = [
          "openid"
          "profile"
          "email"
          "groups"
          "offline_access"
        ];
        response_types = [ "code" ];
        grant_types = [
          "authorization_code"
          "refresh_token"
        ];
        token_endpoint_auth_method = "none";
      };

      # merged into upstream defaults by the proxy (deepMerge, lists concatenated),
      # so only additions need listing here. stays in this file because
      # PROXY_CSP_CONFIG_FILE_LOCATION is a single generated file.
      cspConfig = {
        directives = {
          # maps app: pmtiles and glyphs from the garage bucket, maplibre web
          # workers from blob:
          connect-src = oidcOrigins ++ [
            "blob:"
            "https://${mapsHost}/"
          ];
          worker-src = [
            "'self'"
            "blob:"
          ];
          child-src = [
            "'self'"
            "blob:"
          ];
          frame-src = oidcOrigins ++ [ "https://collabora.${flake-self.domains.local}" ];
        };
      };

      # web extensions for WEB_ASSET_APPS_PATH; restart to pick up changes.
      # linkFarm gives every extension its own dir named like its apps.yaml key
      webApps = pkgs.linkFarm "opencloud-web-apps" (
        map
          (app: {
            name = app;
            path = pkgs.local."opencloud-web-${app}";
          })
          [
            "maps"
            "unzip"
            "pastebin"
            "excalidraw"
          ]
      );
      mapsHost = "maps.${flake-self.domains.local}";
    in
    {
      config = {
        clan.core.vars.generators.opencloud = {
          files = {
            "admin-password" = { };
            "envfile" = {
              secret = true;
              owner = "opencloud";
              group = "opencloud";
            };
          };
          runtimeInputs = [
            pkgs.pwgen
            pkgs.util-linux
          ];
          script = ''
            password=$(pwgen -s 32 1 | tr -d '\n')
            service_account_id=$(uuidgen)
            service_account_secret=$(pwgen -s 32 1 | tr -d '\n')
            printf "%s" "$password" > "$out/admin-password"
            printf "ADMIN_PASSWORD=%s\nIDM_ADMIN_PASSWORD=%s\nOC_SERVICE_ACCOUNT_ID=%s\nOC_SERVICE_ACCOUNT_SECRET=%s\n" \
              "$password" "$password" "$service_account_id" "$service_account_secret" > "$out/envfile"
          '';
        };

        services.authelia.instances.main.settings.identity_providers.oidc = {
          lifespans.custom.opencloud.refresh_token = "1y";
          claims_policies.opencloud_groups = {
            id_token = [ "groups" ];
            access_token = [ "groups" ];
            custom_claims.groups.attribute = "groups";
          };
          cors = {
            allowed_origins_from_client_redirect_uris = true;
            endpoints = [
              "authorization"
              "token"
              "userinfo"
              "revocation"
            ];
          };
        };

        services.authelia.instances.main.settings.identity_providers.oidc.clients = [
          (
            commonClientConfig
            // {
              client_id = "OpenCloudWeb";
              client_name = "OpenCloud Web";
              scopes = [
                "openid"
                "profile"
                "email"
                "groups"
              ];
              grant_types = [ "authorization_code" ];
              redirect_uris = [
                "https://${localHost}/"
                "https://${localHost}/oidc-callback.html"
                "https://${localHost}/oidc-silent-redirect.html"
                "https://${localHost}/web-oidc-callback"
              ];
            }
          )
          (
            commonClientConfig
            // {
              client_id = "OpenCloudDesktop";
              client_name = "OpenCloud Desktop";
              redirect_uris = [
                "http://127.0.0.1"
                "http://localhost"
              ];
            }
          )
          (
            commonClientConfig
            // {
              client_id = "OpenCloudAndroid";
              client_name = "OpenCloud Android";
              redirect_uris = [ "oc://android.opencloud.eu" ];
            }
          )
          (
            commonClientConfig
            // {
              client_id = "OpenCloudIOS";
              client_name = "OpenCloud iOS";
              redirect_uris = [ "oc://ios.opencloud.eu" ];
            }
          )
        ];

        services.tika = {
          enable = true;
          enableOcr = true;
          # tika defaults to language=eng at runtime; include german models for
          # proper umlaut/ß recognition in scanned documents
          configFile = pkgs.writeText "tika-config.xml" ''
            <properties>
              <parsers>
                <parser class="org.apache.tika.parser.DefaultParser">
                  <parser-exclude class="org.apache.tika.parser.ocr.TesseractOCRParser"/>
                </parser>
                <parser class="org.apache.tika.parser.ocr.TesseractOCRParser">
                  <params>
                    <param name="language" type="string">deu+eng</param>
                  </params>
                </parser>
              </parsers>
            </properties>
          '';
          listenAddress = "127.0.0.1";
          port = 9998;
        };
        # tika is Type=simple and the jvm binds seconds later; opencloud's search
        # service fails 5 times and takes opencloud down if it starts first.
        # cap the watchdog + forked server jvm heaps and lock tika to loopback.
        systemd.services.tika = {
          environment.JAVA_TOOL_OPTIONS = "-Xms64m -Xmx512m";
          serviceConfig = {
            ExecStartPost =
              "${lib.getExe pkgs.curl} -sf -o /dev/null --retry 60 --retry-connrefused --retry-delay 1 "
              + "http://127.0.0.1:${toString config.services.tika.port}/version";
            MemoryHigh = "768M";
            MemoryMax = "1G";
            UMask = "0077";
            NoNewPrivileges = true;
            CapabilityBoundingSet = "";
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectKernelLogs = true;
            ProtectControlGroups = true;
            ProtectClock = true;
            ProtectHostname = true;
            LockPersonality = true;
            RestrictRealtime = true;
            RestrictNamespaces = true;
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX"
            ];
            IPAddressAllow = "localhost";
            IPAddressDeny = "any";
            SystemCallArchitectures = "native";
            SystemCallFilter = [ "@system-service" ];
          };
        };

        services.opencloud = {
          enable = true;
          # rolling release; opencloud-production is older and downgrades are unsupported
          package = pkgs.opencloud;
          url = "https://${localHost}";
          address = listenAddress;
          environmentFile = config.clan.core.vars.generators.opencloud.files."envfile".path;
          port = listenPort;

          environment = {
            PROXY_TLS = "false";
            WEB_HTTP_ADDR = "127.0.0.1:${toString webListenPort}";
            OC_INSECURE = "false";
            OC_LOG_LEVEL = "warn";
            PROXY_CSP_CONFIG_FILE_LOCATION = "${settingsFormat.generate "csp.yaml" cspConfig}";

            OC_OIDC_ISSUER = oidcIssuerUrl;
            WEB_ASSET_APPS_PATH = "${webApps}";
            # idp: authelia; ocm: no federation partners
            OC_EXCLUDE_RUN_SERVICES = "idp,ocm";
            # comma-separated, so one definition: collaboration (collabora.nix),
            # the application audit log (json to the journal) and the
            # clamav-backed antivirus scanner
            OC_ADD_RUN_SERVICES = lib.concatStringsSep "," (
              [
                "collaboration"
                "audit"
              ]
              ++ lib.optional config.services.clamav.daemon.enable "antivirus"
            );
            PROXY_AUTOPROVISION_ACCOUNTS = "true";

            PROXY_OIDC_ACCESS_TOKEN_VERIFY_METHOD = "none";
            PROXY_OIDC_USERINFO_CACHE_TTL = "10m";
            OC_SPACES_DEFAULT_QUOTA = "107374182400"; # 100GB
            PROXY_USER_OIDC_CLAIM = "preferred_username";
            PROXY_AUTOPROVISION_CLAIM_USERNAME = "preferred_username";
            PROXY_AUTOPROVISION_CLAIM_EMAIL = "email";
            PROXY_AUTOPROVISION_CLAIM_DISPLAYNAME = "name";
            PROXY_AUTOPROVISION_CLAIM_GROUPS = "groups";
            PROXY_USER_CS3_CLAIM = "username";
            GRAPH_ASSIGN_DEFAULT_USER_ROLE = "false";
            GRAPH_USERNAME_MATCH = "none";
            WEBFINGER_WEB_OIDC_CLIENT_ID = "OpenCloudWeb";
            WEBFINGER_WEB_OIDC_CLIENT_SCOPES = "openid profile email groups";
            WEBFINGER_DESKTOP_OIDC_CLIENT_ID = "OpenCloudDesktop";
            WEBFINGER_DESKTOP_OIDC_CLIENT_SCOPES = "openid profile email groups offline_access";
            WEBFINGER_ANDROID_OIDC_CLIENT_ID = "OpenCloudAndroid";
            WEBFINGER_ANDROID_OIDC_CLIENT_SCOPES = "openid profile email groups offline_access";
            WEBFINGER_IOS_OIDC_CLIENT_ID = "OpenCloudIOS";
            WEBFINGER_IOS_OIDC_CLIENT_SCOPES = "openid profile email groups offline_access";
            WEB_OPTION_ACCOUNT_EDIT_LINK_HREF = "https://auth.${flake-self.domains.public}/settings";
            WEB_OPTION_DISABLE_FEEDBACK_LINK = "true";
            WEB_OPTION_DISABLE_SPONSOR_LINK = "true";

            STORAGE_USERS_POSIX_ROOT = lib.mkDefault "/tank/apps/opencloud/data";
            STORAGE_USERS_POSIX_WATCH_FS = "true";
            STORAGE_USERS_POSIX_USE_SPACE_GROUPS = "true";

            SEARCH_EXTRACTOR_TYPE = "tika";
            SEARCH_EXTRACTOR_TIKA_TIKA_URL = "http://127.0.0.1:${toString config.services.tika.port}";
            SEARCH_EVENTS_NUM_CONSUMERS = "2";
            FRONTEND_FULL_TEXT_SEARCH_ENABLED = "true";
          }
          // lib.optionalAttrs config.services.clamav.daemon.enable {
            # scanner type, clamd socket, 100MB partial scan and delete-on-hit
            # are the upstream defaults; each worker holds a whole file in ram
            POSTPROCESSING_STEPS = "virusscan";
            ANTIVIRUS_WORKERS = "2";
          };

          settings = {
            apps.maps.config = {
              tileLayerUrlTemplate = "https://${mapsHost}/protomaps.pmtiles";
              tileLayerGlyphs = "https://${mapsHost}/fonts/{fontstack}/{range}.pbf";
              tileLayerAttribution = ''<a href="https://protomaps.com">Protomaps</a> | <a href="https://openstreetmap.org">OpenStreetMap</a>'';
              folderViewEnabled = true;
            };
            proxy = {
              oidc.rewrite_well_known = true;
              role_assignment = {
                driver = "oidc";
                oidc_role_mapper = {
                  role_claim = "groups";
                  role_mapping = [
                    {
                      role_name = "admin";
                      claim_value = "admin";
                    }
                    {
                      role_name = "user";
                      claim_value = "user";
                    }
                  ];
                };
              };
            };
            web.web.config = {
              # omit app-store: WEB_ASSET_APPS_PATH is an immutable nix store linkFarm
              apps = [
                "files"
                "search"
                "text-editor"
                "pdf-viewer"
                "external"
                "admin-settings"
                "epub-reader"
                "preview"
                "rclone-crypt"
              ];
              oidc = {
                authority = oidcIssuerUrl;
                client_id = "OpenCloudWeb";
                scope = "openid profile email groups";
              };
            };
          };
        };

        services.homepage-dashboard.services = [
          {
            "files" = [
              {
                "OpenCloud" = {
                  href = "https://${localHost}";
                  icon = "https://${localHost}/themes/opencloud/assets/favicon.svg";
                  siteMonitor = "${listenUrl}/status.php";
                };
              }
            ];
          }
        ];

        services.gatus.settings.endpoints = [
          {
            name = "OpenCloud";
            url = "https://${localHost}/status.php";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [
              "[STATUS] == 200"
              "[BODY].installed == true"
              "[BODY].maintenance == false"
            ];
          }
        ];

        services.telegraf.extraConfig.inputs.prometheus = lib.mkIf config.services.telegraf.enable [
          {
            urls = [ "http://127.0.0.1:9205/metrics" ];
            metric_version = 2;
          }
        ];

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          reverse_proxy ${listenUrl} {
            flush_interval -1
            transport http {
              read_timeout 3600s
              write_timeout 3600s
            }
          }
          request_body {
            max_size 10GB
          }
        '';

        clan.core.state.opencloud.folders = [
          "/etc/opencloud/opencloud.yaml"
          "/var/lib/opencloud"
        ];

        # posixfs keeps its metadata in xattrs; larger dnodes hold them without
        # spill blocks
        nixfiles.zfs.datasets."tank/apps/opencloud".properties.dnodesize = "auto";
        # sync clients spread deletions and overwrites within minutes
        services.sanoid.datasets."tank/apps/opencloud" = {
          useTemplate = [ "standard" ];
          hourly = 24;
        };

        systemd.services.opencloud = {
          after = [
            "nss-lookup.target"
            "caddy.service"
            "tika.service"
          ]
          ++ lib.optional config.services.clamav.daemon.enable "clamav-daemon.service";
          wants = [
            "tika.service"
          ]
          ++ lib.optional config.services.clamav.daemon.enable "clamav-daemon.service";
          unitConfig.RequiresMountsFor = [ dataDir ];
          serviceConfig.ReadWritePaths = [ dataDir ];
          path = [ pkgs.inotify-tools ];
        };

        security.audit.rules = [
          "-a always,exit -F dir=${dataDir} -F perm=wa -F uid!=opencloud -k opencloud_tamper"
        ];

        # trash items expire after STORAGE_USERS_PURGE_TRASH_BIN_*_DELETE_BEFORE
        # (upstream default 720h) but nothing purges them unless this cli runs
        systemd.services.opencloud-trash-purge = {
          description = "purge expired opencloud trash-bin items";
          after = [ "opencloud.service" ];
          requires = [ "opencloud.service" ];
          environment = removeAttrs config.systemd.services.opencloud.environment [ "PATH" ];
          serviceConfig = {
            Type = "oneshot";
            User = "opencloud";
            Group = "opencloud";
            inherit (config.systemd.services.opencloud.serviceConfig) EnvironmentFile WorkingDirectory;
            ExecStart = "${lib.getExe config.services.opencloud.package} storage-users trash-bin purge-expired";
            NoNewPrivileges = true;
            CapabilityBoundingSet = "";
            ProtectSystem = "strict";
            ReadWritePaths = [
              "/var/lib/opencloud"
              dataDir
            ];
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
          };
        };
        systemd.timers.opencloud-trash-purge = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "04:30";
            Persistent = true;
            RandomizedDelaySec = "30m";
          };
        };

        systemd.tmpfiles.settings."10-opencloud-data" = {
          ${dataDir}.d = {
            user = "opencloud";
            group = "opencloud";
            mode = "0750";
          };
        };
      }
      // lib.optionalAttrs (options ? preservation) {
        # only the file `opencloud init` writes: a persisted /etc/opencloud would
        # hide the etc overlay's generated yaml files
        preservation.preserveAt."/persist".files = [
          {
            file = "/etc/opencloud/opencloud.yaml";
            user = "opencloud";
            group = "opencloud";
            mode = "0600";
          }
        ];
        preservation.preserveAt."/persist".directories = [
          {
            directory = "/var/lib/opencloud";
            user = "opencloud";
            group = "opencloud";
          }
        ];
      };
    };
}
