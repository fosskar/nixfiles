{ nixfiles, ... }:
let
  nbDomain = "nb.${nixfiles.domains.public}";
in
{
  nixfiles.exports.homepage = [
    {
      "management" = [
        {
          "NetBird" = {
            href = "https://${nbDomain}";
            icon = "sh-netbird";
            description = "vpn, mesh";
            siteMonitor = "https://${nbDomain}";
          };
        }
      ];
    }
  ];

  nixfiles.exports.gatus = [
    {
      name = "NetBird";
      url = "https://${nbDomain}";
      enabled = true;
      alerts = [ { type = "matrix"; } ];
      interval = "5m";
      conditions = [ "[STATUS] == 200" ];
    }
  ];

  # netbird 0.78 sends /oauth2/callback without the connector id suffix
  nixfiles.exports.authelia = [
    (
      {
        config,
        pkgs,
        ...
      }:
      {
        clan.core.vars.generators.netbird-oidc = {
          files = {
            "client-secret" = { };
            "client-secret-hash" = {
              owner = "authelia-main";
              group = "authelia-main";
              restartUnits = [ "authelia-main.service" ];
            };
          };
          runtimeInputs = [
            pkgs.pwgen
            pkgs.authelia
          ];
          script = ''
            SECRET=$(pwgen -s 64 1)
            echo -n "$SECRET" > "$out/client-secret"
            authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/client-secret-hash"
          '';
        };

        # dex reads name/email/groups from id_token for jwt group sync
        services.authelia.instances.main.settings.identity_providers.oidc.claims_policies.netbird.id_token =
          [
            "name"
            "email"
            "preferred_username"
            "groups"
          ];

        services.authelia.instances.main.settings.identity_providers.oidc.clients = [
          {
            client_id = "netbird";
            client_name = "NetBird";
            client_secret = "{{ secret \"${
              config.clan.core.vars.generators.netbird-oidc.files."client-secret-hash".path
            }\" }}";
            consent_mode = "implicit";
            authorization_policy = "users";
            require_pkce = true;
            pkce_challenge_method = "S256";
            redirect_uris = [
              "https://${nbDomain}/oauth2/callback"
              "https://${nbDomain}/oauth2/logout/callback"
            ];
            scopes = [
              "openid"
              "profile"
              "email"
              "groups"
            ];
            claims_policy = "netbird";
          }
        ];
      }
    )
  ];

  nixfiles.exports.pocket-id = [
    (
      { config, ... }:
      {
        clan.core.vars.generators.netbird-oidc.files."client-secret".restartUnits = [
          "pocket-id-provision.service"
        ];

        local.pocket-id.clients.netbird = {
          name = "NetBird";
          launchURL = "https://${nbDomain}";
          logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/svg/netbird.svg";
          allowedGroups = [
            "user"
            "admin"
          ];
          callbackURLs = [ "https://${nbDomain}/oauth2/callback" ];
          logoutCallbackURLs = [ "https://${nbDomain}/oauth2/logout/callback" ];
          secretFile = config.clan.core.vars.generators.netbird-oidc.files."client-secret".path;
        };
      }
    )
  ];

  flake.clan.modules.netbird =
    {
      clanLib,
      config,
      lib,
      ...
    }:
    {
      manifest.name = "netbird";
      manifest.description = "self-hosted netbird VPN mesh with relay server and embedded IdP";
      manifest.readme = builtins.readFile ./README.md;
      manifest.categories = [ "Network" ];
      manifest.exports.out = [
        "networking"
        "peer"
      ];

      exports = lib.mapAttrs' (instanceName: _: {
        name = clanLib.buildScopeKey {
          inherit instanceName;
          serviceName = config.manifest.name;
        };
        value.networking.priority = 900;
      }) config.instances;

      roles.server = {
        description = "runs netbird management, signal, relay, dashboard, and reverse proxy on a public VPS";
        interface =
          { lib, ... }:
          {
            options = {
              domain = lib.mkOption {
                type = lib.types.str;
                description = "public domain for netbird server (e.g. nb.fosskar.eu)";
              };
              proxyDomain = lib.mkOption {
                type = lib.types.str;
                description = "domain for the reverse proxy (e.g. proxy.fosskar.eu), services are *.proxy.fosskar.eu";
              };
              port = lib.mkOption {
                type = lib.types.port;
                default = 51820;
                description = "wireguard listen port for all clients";
              };
              proxyTCPPorts = lib.mkOption {
                type = lib.types.listOf lib.types.port;
                default = [ ];
                description = "additional public tcp ports exposed by netbird tcp services";
              };
            };
          };

        perInstance =
          {
            settings,
            ...
          }:
          {
            nixosModule =
              {
                config,
                pkgs,
                ...
              }:
              let
                relaySecretPath = config.clan.core.vars.generators.netbird-server.files."relay-secret".path;
                encryptionKeyPath = config.clan.core.vars.generators.netbird-server.files."encryption-key".path;
              in
              {
                imports = [
                  ./_server.nix
                  ./_proxy.nix
                  ./_dashboard.nix
                ];

                clan.core.vars.generators.netbird-server = {
                  files."relay-secret" = { };
                  files."encryption-key" = { };
                  # plain password for dashboard login; the host only needs the hash
                  files."owner-password".deploy = false;
                  files."owner-password-hash" = { };

                  runtimeInputs = [
                    pkgs.openssl
                    pkgs.apacheHttpd # for htpasswd (bcrypt)
                  ];
                  script = ''
                    openssl rand -hex 32 | tr -d '\n' > "$out/relay-secret"
                    openssl rand -base64 32 | tr -d '\n' > "$out/encryption-key"
                    openssl rand -base64 24 | tr -d '\n' > "$out/owner-password"
                    htpasswd -bnBC 10 "" "$(cat "$out/owner-password")" | tr -d ':\n' > "$out/owner-password-hash"
                  '';
                };

                services.netbird-server = {
                  enable = true;
                  inherit (settings) domain;
                  package = pkgs.netbird-combined;
                  authSecretFile = relaySecretPath;
                  encryptionKeyFile = encryptionKeyPath;
                  ownerEmail = "admin@${nixfiles.domains.public}";
                  ownerPasswordHashFile =
                    config.clan.core.vars.generators.netbird-server.files."owner-password-hash".path;
                };

                services.netbird-server.dashboard = {
                  enable = true;
                  package = pkgs.netbird-dashboard;
                  managementServer = "https://${settings.domain}";
                  settings = {
                    AUTH_AUTHORITY = "https://${settings.domain}/oauth2";
                    AUTH_CLIENT_ID = "netbird-dashboard";
                    AUTH_AUDIENCE = "netbird-dashboard";
                    AUTH_SUPPORTED_SCOPES = "openid profile email";
                    AUTH_REDIRECT_URI = "/nb-auth";
                    AUTH_SILENT_REDIRECT_URI = "/nb-silent-auth";
                    NETBIRD_TOKEN_SOURCE = "idToken";
                    USE_AUTH0 = false;
                    # required to show agent network in sidebar
                    NETBIRD_AGENT_NETWORK_ENABLED = true;
                  };
                };

                services.netbird-server.proxy = {
                  enable = true;
                  package = pkgs.netbird-proxy;
                  domain = settings.proxyDomain;
                  publicTCPPorts = settings.proxyTCPPorts;
                  managementAddress = "http://127.0.0.1:8081";
                  addr = ":8443";
                  allowInsecure = true; # connecting over localhost
                };
              };
          };
      };

      roles.sshServer = {
        description = "enables NetBird SSH server on a peer";
        interface =
          { lib, ... }:
          {
            options = {
              disableAuth = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "disable JWT auth for NetBird SSH and rely on NetBird ACLs";
              };
              enableSftp = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "enable SFTP for NetBird SSH";
              };
            };
          };

        perInstance = _: { };
      };

      roles.client = {
        description = "connects to the netbird mesh network";
        interface =
          { lib, ... }:
          {
            options = {
              routingFeatures = lib.mkOption {
                type = lib.types.enum [
                  "none"
                  "client"
                  "server"
                  "both"
                ];
                default = "client";
                description = ''
                  "server" for routing peers (nixbox), "client" for workstations that use routes
                '';
              };
            };
          };

        perInstance =
          {
            settings,
            roles,
            machine,
            mkExports,
            ...
          }:
          let
            serverMachines = lib.attrNames (roles.server.machines or { });
            serverSettings =
              if lib.length serverMachines == 1 then
                roles.server.machines.${lib.head serverMachines}.settings
              else
                throw ''
                  netbird: client role on machine "${machine.name}" requires exactly one machine
                  with the server role in this instance, found ${toString (lib.length serverMachines)}
                  (${lib.concatStringsSep ", " serverMachines})
                '';
            isServerMachine = builtins.elem machine.name serverMachines;
            sshSettings = (roles.sshServer.machines.${machine.name} or { }).settings or null;
            sshArgs = lib.optionals (sshSettings != null) (
              [ "--allow-server-ssh" ]
              ++ lib.optionals sshSettings.disableAuth [ "--disable-ssh-auth" ]
              ++ lib.optionals sshSettings.enableSftp [ "--enable-ssh-sftp" ]
            );
          in
          {
            exports = mkExports {
              peer.hosts = [
                { plain = "${machine.name}.${serverSettings.domain}"; }
              ];
            };

            nixosModule =
              {
                config,
                lib,
                pkgs,
                ...
              }:
              {
                imports = [ ./_client.nix ];

                config = {
                  clan.core.vars.generators.netbird-client = {
                    share = true;
                    files."setup-key" = { };
                    prompts.setup-key = {
                      description = "netbird setup key for this machine (dashboard setup-keys)";
                      type = "hidden";
                    };
                    script = ''
                      cp "$prompts/setup-key" "$out/setup-key"
                    '';
                  };

                  services.netbird = {
                    useRoutingFeatures = settings.routingFeatures;
                    clients.default = {
                      inherit (serverSettings) port;
                      login = {
                        enable = true;
                        setupKeyFile = config.clan.core.vars.generators.netbird-client.files."setup-key".path;
                      };
                      config = {
                        ManagementURL = {
                          Scheme = "https";
                          Host = "${serverSettings.domain}:443";
                        };
                        AdminURL = {
                          Scheme = "https";
                          Host = "${serverSettings.domain}:443";
                        };
                        # the daemon defaults an absent key to true; pin it to the sshServer role
                        ServerSSHAllowed = sshSettings != null;
                      };
                    };
                  };

                  # drop upstream state.json guard so expired sessions can re-auth
                  systemd.services.netbird-login = {
                    script = lib.mkForce ''
                      set -x

                      get_status() {
                        ${config.services.netbird.clients.default.wrapper}/bin/netbird status 2>&1 || :
                      }

                      main() {
                        # match `: Connected` specifically; bare `Connected` appears before NeedsLogin
                        until get_status | grep --quiet ': Connected\|NeedsLogin' ; do
                          sleep 1
                        done

                        if get_status | grep --quiet 'NeedsLogin' || ${lib.boolToString (sshArgs != [ ])}; then
                          # cli reads $NB_SETUP_KEY_FILE automatically
                          ${config.services.netbird.clients.default.wrapper}/bin/netbird up ${lib.escapeShellArgs sshArgs}
                        fi
                      }

                      main "$@"
                    '';
                    after = lib.optionals isServerMachine [
                      "netbird-server.service"
                    ];
                    wants = lib.optionals isServerMachine [
                      "netbird-server.service"
                    ];
                    # local mgmt api may not accept connections yet despite After=; probe before `netbird up`
                    serviceConfig = lib.mkIf isServerMachine {
                      ExecStartPre = pkgs.writeShellScript "wait-netbird-mgmt" ''
                        for _ in $(seq 1 60); do
                          if ${pkgs.bash}/bin/bash -c '(echo > /dev/tcp/127.0.0.1/8081) 2>/dev/null'; then
                            exit 0
                          fi
                          sleep 0.5
                        done
                        # don't hard-fail; let Restart=on-failure handle it.
                        exit 0
                      '';
                    };
                  };

                };
              };
          };
      };
    };
}
