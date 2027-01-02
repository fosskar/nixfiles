{ nixfiles, ... }:
let
  serviceName = "nixbot";
  publicHost = "${serviceName}.${nixfiles.domains.public}";
  icon = "https://raw.githubusercontent.com/Mic92/nixbot/main/nixbot/nixbot/web/static/favicon.svg";
in
{
  nixfiles.features.nixbot = {
    exports.homepage = [
      {
        "management" = [
          {
            "Nixbot" = {
              href = "https://${publicHost}";
              inherit icon;
              description = "ci, nix builds";
              siteMonitor = "https://${publicHost}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Nixbot";
        url = "https://${publicHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    exports.authelia = _host: [
      (
        {
          config,
          pkgs,
          ...
        }:
        {
          # shared with nixbot; hash owned by authelia for {{ secret }}
          clan.core.vars.generators.nixbot-oidc = {
            share = true;
            files."oauth-client-secret" = { };
            files."oauth-client-secret-hash" = {
              owner = "authelia-main";
              group = "authelia-main";
              restartUnits = [ "authelia-main.service" ];
            };
            runtimeInputs = [
              pkgs.pwgen
              pkgs.authelia
            ];
            script = ''
              SECRET=$(pwgen -s 64 1)
              echo -n "$SECRET" > "$out/oauth-client-secret"
              authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
            '';
          };

          services.authelia.instances.main.settings.identity_providers.oidc.clients = [
            {
              client_id = "nixbot";
              client_name = "Nixbot";
              client_secret = "{{ secret \"${
                config.clan.core.vars.generators.nixbot-oidc.files."oauth-client-secret-hash".path
              }\" }}";
              consent_mode = "implicit";
              authorization_policy = "users";
              # nixbot sends no PKCE (auth.py has no code_challenge)
              redirect_uris = [ "https://${publicHost}/auth/oidc/callback" ];
              scopes = [
                "openid"
                "email"
                "profile"
                "groups"
              ];
            }
          ];
        }
      )
    ];

    exports.pocket-id = _host: [
      (
        { config, ... }:
        {
          clan.core.vars.generators.nixbot-oidc.files."oauth-client-secret".restartUnits = [
            "pocket-id-provision.service"
          ];

          local.pocket-id.clients.nixbot = {
            name = "Nixbot";
            launchURL = "https://${publicHost}";
            inherit icon;
            # nixbot sends no PKCE (auth.py has no code_challenge)
            pkceEnabled = false;
            allowedGroups = [
              "user"
              "admin"
            ];
            callbackURLs = [ "https://${publicHost}/auth/oidc/callback" ];
            secretFile = config.clan.core.vars.generators.nixbot-oidc.files."oauth-client-secret".path;
          };
        }
      )
    ];

    nixos =
      {
        config,
        inputs,
        lib,
        pkgs,
        ...
      }:
      let
        evalCacheDir = "/var/lib/nixbot/eval-cache";
        iets = inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.default;
      in
      {
        imports = [ inputs.nixbot.nixosModules.nixbot ];

        config = {
          environment.systemPackages = [
            inputs.nixbot.packages.${pkgs.stdenv.hostPlatform.system}.nixbot-cli
          ];
          environment.variables.NIXBOT_URL = "https://${publicHost}";

          clan.core.vars.generators.nixbot-github-app = {
            files."private-key.pem".restartUnits = [ "nixbot.service" ];
            files."oauth-secret".restartUnits = [ "nixbot.service" ];
            files."webhook-secret".restartUnits = [ "nixbot.service" ];
            prompts.private-key.description = "github app private key (.pem)";
            prompts.private-key.type = "multiline-hidden";
            prompts.oauth-secret.description = "github app oauth client secret";
            prompts.oauth-secret.type = "hidden";
            script = ''
              cp $prompts/private-key $out/private-key.pem
              cp $prompts/oauth-secret $out/oauth-secret
              ${pkgs.openssl}/bin/openssl rand -hex 32 | tr -d '\n' >$out/webhook-secret
            '';
          };
          # shared with exports.authelia; clan requires identical file sets on all definers
          clan.core.vars.generators.nixbot-oidc = {
            share = true;
            files."oauth-client-secret".restartUnits = [ "nixbot.service" ];
            files."oauth-client-secret-hash" = { };
            runtimeInputs = [
              pkgs.pwgen
              pkgs.authelia
            ];
            script = ''
              SECRET=$(pwgen -s 64 1)
              echo -n "$SECRET" > "$out/oauth-client-secret"
              authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
            '';
          };

          services.nixbot = {
            enable = true;

            # nixbot's wrapper pins nixComponents_2_35, breaking once nixpkgs ships nix-eval-jobs 2.36+;
            # nixpkgs >= 2.35.3 already includes the required nix-eval-jobs and nix patches.
            packages.nix-eval-jobs = pkgs.nix-eval-jobs;

            useHTTPS = true;
            domain = publicHost;

            admins = [
              "github:fosskar"
              # preserved OIDC sub UUID for the simon account
              "oidc:auth.${nixfiles.domains.public}:d5103b45-c922-48f0-98fe-b9e249e32885"
            ];

            # group:admin only: private build logs can leak secrets
            privateRepoViewers."*" = [ "oidc:auth.${nixfiles.domains.public}:group:admin" ];
            buildSystems = lib.mkDefault (
              [ pkgs.stdenv.hostPlatform.system ] ++ config.boot.binfmt.emulatedSystems
            );
            # instance-wide: emulated systems here build every repo's aarch64 checks under qemu
            evalSystems = [ pkgs.stdenv.hostPlatform.system ];
            buildConcurrency = 8;
            # buildGoModule buffers output; large builds can be silent >20m
            buildMaxSilentTime = 3600;
            # 16 cores / 92G; nixos evals eat 2-5G each, 12x4G leaves headroom
            evalWorkerCount = 12;
            evalMaxMemorySize = 4096;
            evalCommand = [
              (lib.getExe iets)
              "eval-jobs"
              "--cache-dir"
              evalCacheDir
            ];
            evalWritablePaths = [ evalCacheDir ];
            cacheFailedBuilds = true;

            # omit CONTRIBUTOR (any account with one merged commit) so outside PRs require approval
            prApproval = {
              enable = true;
              trustedAssociations = [
                "OWNER"
                "MEMBER"
                "COLLABORATOR"
              ];
            };

            github = {
              enable = true;
              appId = 4238312;
              oauthId = "Iv23lilwHkCSxKsP6HOB";
              appSecretKeyFile = config.clan.core.vars.generators.nixbot-github-app.files."private-key.pem".path;
              webhookSecretFile = config.clan.core.vars.generators.nixbot-github-app.files."webhook-secret".path;
              oauthSecretFile = config.clan.core.vars.generators.nixbot-github-app.files."oauth-secret".path;
            };

            oidc = {
              enable = true;
              name = "Pocket ID";
              discoveryUrl = "https://auth.${nixfiles.domains.public}/.well-known/openid-configuration";
              clientId = "nixbot";
              clientSecretFile = config.clan.core.vars.generators.nixbot-oidc.files."oauth-client-secret".path;
              scope = [
                "openid"
                "email"
                "profile"
                "groups"
              ];
              mapping.groups = "groups";
            };
          };

          # bwrap --bind requires evalWritablePaths to exist before the first eval
          systemd.tmpfiles.rules = [
            "d ${evalCacheDir} 0750 nixbot nixbot -"
          ];

          # iets runs under this unit, not nix-daemon, so inherit batch/idle scheduling here
          systemd.services.nixbot.serviceConfig = {
            CPUSchedulingPolicy = "batch";
            IOSchedulingClass = "idle";
          };
        };
      };
  };
}
