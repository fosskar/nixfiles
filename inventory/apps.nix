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
          default = "hy4-flash";
          provider = "opencode-go";
        };
        # hy4-flash declares none and high
        agentSettings.agent.reasoning_effort = "none";
        agentSettings.tts.openai.voice = "tars";
        fastModel = {
          provider = "opencode-go";
          model = "minimax-m3.1-flash";
        };
        deepModel = {
          provider = "opencode-go";
          model = "glm-5.3";
        };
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
          default = "qwen3.8-flash";
          provider = "opencode-go";
        };
        agentSettings.agent.reasoning_effort = "low";
        fastModel = {
          provider = "opencode-go";
          model = "minimax-m3.1-flash";
        };
        deepModel = {
          provider = "opencode-go";
          model = "glm-5.3";
        };
        telegram.enable = false;
      };
    };

    # self-hosted buzz relay; media and git data in the local garage cluster
    # (bucket buzz-media, inventory/infra.nix). homepage tile and gatus
    # endpoint live in modules/nixos/services/buzz-relay.nix. public ingress
    # is netbird-proxy on gateway (mapping in the NetBird UI); the relay keys
    # its community by the RELAY_URL host, so all clients use the public url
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
        # humans join via invite links; desktop-managed agents authenticate
        # through NIP-OA owner delegation. only the operator and headless
        # agents without a desktop owner attestation need roster entries
        requireRelayMembership = true;
        # false lets any REST request claim a pubkey via X-Pubkey, including
        # the admin's; the desktop, cli and agents sign NIP-98 anyway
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
        # accepted risk: garage has no conditional writes (garage#1052), so
        # the relay's git pointer-CAS startup gate fails. skipping it means
        # buzz-hosted git repos would lose updates silently under concurrent
        # pushes -- do not host repos through buzz; media/chat are unaffected.
        settings.BUZZ_GIT_CONFORMANCE_PROBE = false;
      };
      # desktop app on the workstations, preconfigured with this relay
      roles.client.tags = [ "workstation" ];
    };
  };
}
