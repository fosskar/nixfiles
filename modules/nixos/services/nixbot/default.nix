{
  flake.modules.nixos.nixbot =
    {
      flake-self,
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "nixbot";
      publicHost = "${serviceName}.${flake-self.domains.public}";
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

        # cross-host: declared here on nixworker via the default options; nixbot
        # has no homepage/gatus locally, so these are inert until the homepage/
        # gatus host collects them across the clan.
        services.homepage-dashboard.services = [
          {
            "management" = [
              {
                "Nixbot" = {
                  href = "https://${publicHost}";
                  icon = "https://raw.githubusercontent.com/Mic92/nixbot/main/nixbot/nixbot/web/static/favicon.svg";
                  description = "ci, nix builds";
                  siteMonitor = "https://${publicHost}";
                };
              }
            ];
          }
        ];

        services.gatus.settings.endpoints = [
          {
            name = "Nixbot";
            url = "https://${publicHost}";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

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
        # shared with the authelia host (oidc-client.nix); clan requires
        # identical file sets on all definers, so deploy only what each host needs
        clan.core.vars.generators.nixbot-oidc = {
          share = true;
          files."oauth-client-secret".restartUnits = [ "nixbot.service" ];
          files."oauth-client-secret-hash".deploy = false;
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

          useHTTPS = true;
          domain = publicHost;

          admins = [
            "github:fosskar"
            # authelia opaque sub for the simon account
            "oidc:auth.${flake-self.domains.public}:d5103b45-c922-48f0-98fe-b9e249e32885"
          ];

          # group:admin only: private build logs can leak secrets
          privateRepoViewers."*" = [ "oidc:auth.${flake-self.domains.public}:group:admin" ];
          # binfmt-emulated systems build locally, e.g. aarch64 checks for ha-green
          buildSystems = lib.mkDefault (
            [ pkgs.stdenv.hostPlatform.system ] ++ config.boot.binfmt.emulatedSystems
          );
          # instance-wide: emulated systems here build every repo's aarch64 checks under qemu
          evalSystems = [ pkgs.stdenv.hostPlatform.system ];
          buildConcurrency = 4;
          # buildGoModule buffers verbose output until Go finishes; large builds can be silent for over 20 minutes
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

          # hold pull requests from outside contributors until a repo writer approves ci.
          # CONTRIBUTOR is any account with one merged commit; own and bot prs stay
          # ungated (OWNER, and branches pushed to this repo)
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
            name = "Authelia";
            discoveryUrl = "https://auth.${flake-self.domains.public}/.well-known/openid-configuration";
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

        # nix-eval-jobs / iets runs as a child of this unit, not nix-daemon, so
        # the daemon's batch/idle policy does not reach evals
        systemd.services.nixbot.serviceConfig = {
          CPUSchedulingPolicy = "batch";
          IOSchedulingClass = "idle";
        };
      };
    };
}
