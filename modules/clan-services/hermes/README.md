## Usage

```nix
inventory.instances.hermes = {
  module = {
    name = "hermes";
    input = "self";
  };
  roles.server.machines.nixbox.settings = {
    soul = "tars";                         # key into nixfiles.features.llm.meta.souls; omit for the agent's built-in default
    webapp.enable = true;                  # https://hermes.<local domain>, authelia oidc
    providers = { local.enable = true; opencode_go.enable = true; };
    agentSettings = { };                   # merged over the service defaults
    fastModel = { provider = "opencode-go"; model = "minimax-m3.1-flash"; };
    deepModel = { provider = "opencode-go"; model = "glm-5.3"; };
    skills = [ ];                          # keys into nixfiles.features.llm.meta.skills
    packageSkills = [ "optional-skills/devops/watchers" ];
    catalogPlugins = [ ];                  # entries of hermes' plugin-catalog/
    mnemosyne.enable = true;               # local sqlite + vector memory provider
    computerUse.enable = false;            # headless X display + cua-driver
    matrix = { enable = true; userId = "@hermes:example.org"; allowedUsers = [ ... ]; };
    signal.enable = true;
    buzz = { enable = false; allowedUsers = [ ... ]; };
    telegram = { enable = true; allowedUsers = [ "123456789" ]; };
    homeAssistant.enable = true;
    mcp.allow = [ "calendar.*" ];          # requires nixfiles.features.mcp on the server host
  };
};
```

Each instance is one deployment. A second instance with different settings
(other soul, no channels) deploys a second, independent agent.

## Overview

`hermes` runs the Hermes agent sealed in a fencr sandbox on one server, and serves its webapp. The service carries only mechanism; every deployment-specific fact (soul, model, channels, identity) is inventory settings. This homelab's agent policy (model, voice, search backend, plugins) is not a deployment fact and lives in `modules/clan-services/hermes/_agent.nix`; `agentSettings` is merged over it.

The server host must enable `nixfiles.features.fencr`, either directly or through `nixfiles.features.mcp`.

The server role:

- builds the agent sandbox with the engine and the features/channels enabled in settings (`_matrix.nix`, `_signal.nix`, `_buzz.nix`, `_telegram.nix`, `_home-assistant.nix`, `_computer-use.nix`, `_mnemosyne.nix` in `modules/clan-services/hermes/`)
- derives the vars generator from the instance name (`<instance>-agent`) and prompts only for enabled channels and key-bearing providers
- stages the rendered `.env` into the sandbox; provider keys stay on the host in fencr credentials
- with `webapp.enable`: the gateway serves the webapp on the guest address, port 9120; fencr opens that port to the host; caddy serves `https://<instance>.<local domain>`; authelia registers the public pkce client `hermes-<instance>` with its own policy: two-factor, only members of the ldap group `<instance>`. create the group in lldap and add the agent's one person to it

The instance name is also the VM name; it must be at most 11 chars so interface names fit IFNAMSIZ.
