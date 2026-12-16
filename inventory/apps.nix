{ config, ... }:
{
  flake.clan.inventory.instances = {
    hermes = {
      module = {
        name = "hermes";
        input = "self";
      };
      roles.server.machines.nixbox.settings = {
        soul = "tars";
        webapp.enable = true;
        agentSettings.model = {
          default = "deepseek-v4.1-flash";
          provider = "opencode-go";
        };
        agentSettings.agent.reasoning_effort = "none";
        agentSettings.tts.openai.voice = "tars";
        mcp.allow = [
          "grafana.*"
          "calendar.*"
          "opencloud.*"
        ];
        homeAssistant.enable = true;
        signal.enable = true;
        mnemosyne.enable = true;
        providers = {
          local.enable = true;
          opencode_go.enable = true;
        };
        packageSkills = [ "optional-skills/devops/watchers" ];
        telegram.enable = false;
      };
    };

    hermina = {
      module = {
        name = "hermes";
        input = "self";
      };
      roles.server.machines.nixbox.settings = {
        soul = "aang";
        webapp.enable = true;
        providers.opencode_go.enable = true;
        mcp.allow = [
          "calendar.*"
          "opencloud.*"
        ];
        homeAssistant.enable = true;
        signal.enable = true;
        agentSettings.display = {
          language = "de";
          personality = "everyday";
        };
        agentSettings.tts.openai.voice = "aang";
        agentSettings.model = {
          default = "deepseek-v4.1-flash";
          provider = "opencode-go";
        };
        agentSettings.agent.reasoning_effort = "none";
        telegram.enable = false;
      };
    };

    # relay keys community by RELAY_URL host, so all clients use the public netbird-proxy url
    buzz = {
      module = {
        name = "buzz";
        input = "buzz-flake";
      };
      roles.server.machines.nixbox.settings = {
        relayUrl = "wss://buzz.${config.flake.domains.public}";
        # default 3000 collides with convertx; netbird-proxy targets this port
        bindAddress = "0.0.0.0:3010";
        pairingRelay = {
          enable = true;
          bindAddress = "0.0.0.0:5000";
        };
        # only operator and headless agents need roster entries; humans use invites, desktop agents NIP-OA
        requireRelayMembership = true;
        # false allows unauthenticated X-Pubkey spoofing; clients sign NIP-98 anyway
        requireAuthToken = true;
        members = {
          # simon
          "1c9f5bb1b4adb233b8c383c1ee98cf40a90d6194d63bee11e6d332955836e6a2" = "admin";
          # hermes agent
          "c53044e08959d597e548183571c957ff835ff0b4da5886700fca74023ec6fb7e" = "member";
          # ORouter community agent
          "6228c04164cead71dfd9fee39a425ab88d622efb85a825fe13d1ca1886c9ee1b" = "member";
        };
        settings.RELAY_OWNER_PUBKEY = "1c9f5bb1b4adb233b8c383c1ee98cf40a90d6194d63bee11e6d332955836e6a2";
        settings.BUZZ_ALLOW_NIP_OA_AUTH = true;
        s3.endpoint = "http://127.0.0.1:3900";
        # garage sets s3_region to the host name
        s3.region = "nixbox";
        # garage lacks conditional writes (garage#1052); skip git CAS probe (don't host git repos here)
        settings.BUZZ_GIT_CONFORMANCE_PROBE = false;
      };
      roles.client.tags = [ "workstation" ];
    };

    pocket-id = {
      module = {
        name = "pocket-id";
        input = "clan-community";
      };
      roles.default = {
        machines.nixbox.settings = {
          publicHost = "idm.${config.flake.domains.public}";
          # netbird-proxy dials nixbox:1411 directly over wt0
          extraSettings.HOST = "0.0.0.0";
        };
        extraModules = [
          (
            {
              flake-self,
              lib,
              pkgs,
              ...
            }:
            let
              publicHost = "idm.${flake-self.domains.public}";
            in
            {
              services.pocket-id.package = pkgs.local.pocket-id;

              # upstream nixpkgs pocket-id credential wrapper triggers shellcheck SC2155
              systemd.services.pocket-id.enableStrictShellChecks = false;

              # public *.fosskar.eu ingress goes through netbird-proxy on gateway, not local caddy
              services.caddy.virtualHosts.${publicHost} = {
                hostName = lib.mkForce "http://127.0.0.1";
                extraConfig = lib.mkForce ''
                  respond 404
                '';
              };

              services.homepage-dashboard.services = [
                {
                  "management" = [
                    {
                      "Pocket ID" = {
                        href = "https://${publicHost}";
                        icon = "sh-pocket-id";
                        description = "identity, accounts";
                      };
                    }
                  ];
                }
              ];

              services.gatus.settings.endpoints = [
                {
                  name = "Pocket ID";
                  url = "http://127.0.0.1:1411/healthz";
                  enabled = true;
                  alerts = [ { type = "matrix"; } ];
                  interval = "5m";
                  conditions = [ "[STATUS] == 200" ];
                }
              ];

              clan.core.state.pocket-id.folders = [ "/var/lib/pocket-id" ];
            }
          )
        ];
      };
    };
  };
}
