_: {
  flake.modules.homeManager.sand =
    {
      config,
      inputs,
      lib,
      osConfig ? null,
      pkgs,
      self,
      ...
    }:
    let
      cfg = config.programs.sand;
      sand = inputs.sand.packages.${pkgs.stdenv.hostPlatform.system}.sand;
      db = "${config.xdg.stateHome}/sand/sand.db";
      clientEnv =
        if cfg.url != null then
          {
            SAND_URL = cfg.url;
          }
          // lib.optionalAttrs (cfg.tokenFile != null) { SAND_TOKEN_FILE = cfg.tokenFile; }
        else
          { SAND_DB = db; };
      server = {
        command = lib.getExe sand;
        env = clientEnv;
      };
      # pi and omp read the common mcpServers format; home-manager has no integration for them
      mcpJson = (pkgs.formats.json { }).generate "sand-mcp.json" {
        mcpServers.sand = server;
      };
      # pi's default codemode exposure hides the tools until the model searches for them
      piMcpJson = (pkgs.formats.json { }).generate "sand-pi-mcp.json" {
        mcpServers.sand = server // {
          exposure = "direct";
        };
      };
      # claude-code and codex run this on each prompt; the pi and omp extension calls it too.
      # the wrapper keeps the command name stable (codex asks to trust a hook again when it
      # changes) and passes the store target explicitly, because a harness may not inherit env
      recallHook = pkgs.writeShellApplication {
        name = "sand-recall-hook";
        runtimeInputs = [ sand ];
        text =
          if cfg.url != null then
            ''
              ${lib.optionalString (
                cfg.tokenFile != null
              ) "export SAND_TOKEN_FILE=${lib.escapeShellArg cfg.tokenFile}"}
              exec sand --url ${lib.escapeShellArg cfg.url} hook recall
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
        # a bare name keeps the hook definition stable; codex asks to trust a hook again when it changes
        command = "sand-recall-hook";
        timeout = 10;
      };
    in
    {
      options.programs.sand = {
        url = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default =
            if osConfig != null && (osConfig.systemd.services.sand.enable or false) then
              self.sandServer.url
            else
              null;
          description = "remote or loopback sand serve URL; null uses a local SQLite file";
        };
        tokenFile = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "file containing the bearer token for SAND_URL";
        };
      };

      config = {
        programs.mcp = {
          enable = true;
          servers.sand = server;
        };
        programs.claude-code.enableMcpIntegration = true;
        programs.codex.enableMcpIntegration = true;
        programs.opencode.enableMcpIntegration = true;

        home.file.".pi/agent/mcp.json".source = piMcpJson;
        home.file.".omp/agent/mcp.json".source = mcpJson;

        # recall hooks: the harness runs recall at the start of a session, so recall does not depend on the model
        programs.claude-code.settings.hooks.UserPromptSubmit = [ { hooks = [ recallCommand ]; } ];
        home.file.".codex/hooks.json".source = (pkgs.formats.json { }).generate "codex-hooks.json" {
          hooks.UserPromptSubmit = [ { hooks = [ recallCommand ]; } ];
        };
        home.file.".pi/agent/extensions/sand-recall.ts".source = recallExtension;
        home.file.".omp/agent/extensions/sand-recall.ts".source = recallExtension;

        home.packages = [
          sand
          recallHook
        ];
        home.sessionVariables = clientEnv;
        # exported in shellInit, not just sessionVariables: herdr panes are
        # non-login shells and never source hm-session-vars
        programs.fish.shellInit =
          if cfg.url != null then
            ''
              set -e SAND_DB
              set -gx SAND_URL ${lib.escapeShellArg cfg.url}
              ${lib.optionalString (
                cfg.tokenFile != null
              ) "set -gx SAND_TOKEN_FILE ${lib.escapeShellArg cfg.tokenFile}"}
            ''
          else
            ''
              set -gx SAND_DB ${lib.escapeShellArg db}
            '';
      };
    };
}
