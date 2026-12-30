_: {
  nixfiles.features.sand.client.configure =
    {
      # remote or loopback sand serve URL; null uses the local sand.server if enabled, else a local SQLite file
      url ? null,
      # file containing the bearer token for SAND_URL
      tokenFile ? null,
    }:
    {
      homeManager =
        {
          config,
          inputs,
          lib,
          osConfig ? null,
          pkgs,
          nixfiles,
          ...
        }:
        let
          effectiveUrl =
            if url != null then
              url
            else if osConfig != null && (osConfig.systemd.services.sand.enable or false) then
              nixfiles.features.sand.server.meta.url
            else
              null;
          sand = inputs.sand.packages.${pkgs.stdenv.hostPlatform.system}.sand;
          piDir = lib.removePrefix "${config.home.homeDirectory}/" (
            lib.removeSuffix "/" config.programs.pi-coding-agent.configDir
          );
          db = "${config.xdg.stateHome}/sand/sand.db";
          clientEnv =
            if effectiveUrl != null then
              {
                SAND_URL = effectiveUrl;
              }
              // lib.optionalAttrs (tokenFile != null) { SAND_TOKEN_FILE = tokenFile; }
            else
              { SAND_DB = db; };
          server = {
            command = lib.getExe sand;
            env = clientEnv;
          };
          # HM has no MCP integration for pi/omp.
          mcpJson = (pkgs.formats.json { }).generate "sand-mcp.json" {
            mcpServers.sand = server;
          };
          # pi's default codemode exposure hides the tools until the model searches for them
          piMcpJson = (pkgs.formats.json { }).generate "sand-pi-mcp.json" {
            mcpServers.sand = server // {
              exposure = "direct";
            };
          };
          # Stable wrapper name (codex re-prompts trust on change) with explicit store target.
          recallHook = pkgs.writeShellApplication {
            name = "sand-recall-hook";
            runtimeInputs = [ sand ];
            text =
              if effectiveUrl != null then
                ''
                  ${lib.optionalString (tokenFile != null) "export SAND_TOKEN_FILE=${lib.escapeShellArg tokenFile}"}
                  exec sand --url ${lib.escapeShellArg effectiveUrl} hook recall
                ''
              else
                ''
                  exec sand --db ${lib.escapeShellArg db} hook recall
                '';
          };
          # pi and omp pick the parser from the store path, so the name must end in .ts
          recallExtension = pkgs.replaceVars ./sand-recall.ts { recallHook = lib.getExe recallHook; };
          recallCommand = {
            type = "command";
            command = "sand-recall-hook";
            timeout = 10;
          };
        in
        {
          programs.mcp = {
            enable = true;
            servers.sand = server;
          };
          programs.claude-code.enableMcpIntegration = true;
          programs.codex.enableMcpIntegration = true;
          programs.opencode.enableMcpIntegration = true;

          home.file."${piDir}/mcp.json".source = piMcpJson;
          home.file.".omp/agent/mcp.json".source = mcpJson;

          programs.claude-code.settings.hooks.UserPromptSubmit = [ { hooks = [ recallCommand ]; } ];
          home.file.".codex/hooks.json".source = (pkgs.formats.json { }).generate "codex-hooks.json" {
            hooks.UserPromptSubmit = [ { hooks = [ recallCommand ]; } ];
          };
          home.file."${piDir}/extensions/sand-recall.ts".source = recallExtension;
          home.file.".omp/agent/extensions/sand-recall.ts".source = recallExtension;

          home.packages = [
            sand
            recallHook
          ];
          home.sessionVariables = clientEnv;
          # Export in shellInit: non-login herdr panes skip hm-session-vars.
          programs.fish.shellInit =
            if effectiveUrl != null then
              ''
                set -e SAND_DB
                set -gx SAND_URL ${lib.escapeShellArg effectiveUrl}
                ${lib.optionalString (tokenFile != null) "set -gx SAND_TOKEN_FILE ${lib.escapeShellArg tokenFile}"}
              ''
            else
              ''
                set -gx SAND_DB ${lib.escapeShellArg db}
              '';
        };
    };
}
