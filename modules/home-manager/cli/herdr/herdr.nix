{
  flake.modules.homeManager.herdr =
    {
      config,
      inputs,
      options,
      pkgs,
      lib,
      ...
    }:
    let
      herdrSettings = {
        onboarding = false;
        update.version_check = false;
        experimental.pane_history = true;
        theme.name = "vesper";
        ui.toast.delivery = "herdr";
        ui.status_indicators = "symbols";
        ui.prompt_new_tab_name = false;
        ui.pane_borders = "always";
        ui.show_agent_labels_on_pane_borders = true;
        ui.sidebar.spaces.rows = [
          [
            "state_icon"
            "workspace"
          ]
          [
            "branch"
            "git_status"
          ]
        ];
      };

      herdrPackage = inputs.herdr.packages.${pkgs.stdenv.hostPlatform.system}.herdr;
      herdrBin = lib.getExe herdrPackage;

      # Declarative endpoints catalog; derive stable 32-hex id from target.
      herdrEndpoints = pkgs.writers.writeJSON "herdr-endpoints.json" {
        version = 1;
        ssh = map (machine: {
          id = builtins.hashString "md5" machine;
          label = machine;
          target = machine;
          session = "default";
          enabled = true;
        }) config.programs.herdr.machines;
      };
    in
    {
      options.programs.herdr.machines = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "workspace" ];
        description = "ssh targets listed next to Local in the herdr sidebar.";
      };

      config = {
        programs.herdr = {
          enable = true;
          package = herdrPackage;
          settings = herdrSettings;
        };

        # Mirror `herdr integration install claude` since settings.json is Nix-owned.
        programs.claude-code = lib.mkIf config.programs.claude-code.enable {
          hooks."herdr-agent-state.sh" =
            builtins.readFile "${inputs.herdr}/src/integration/assets/claude/herdr-agent-state.sh";
          settings.hooks.SessionStart = [
            {
              matcher = "^(startup|resume|clear|compact|fork)$";
              hooks = [
                {
                  type = "command";
                  command = "bash '${config.programs.claude-code.configDir}/hooks/herdr-agent-state.sh' session";
                  timeout = 10;
                }
              ];
            }
          ];
        };

        llm = lib.optionalAttrs (options.llm or { } ? externalSkills) {
          externalSkills.herdr = "${inputs.herdr}/skills/herdr/SKILL.md";
        };

        # users/workspace imports this module without niri
        wayland = lib.optionalAttrs (options.wayland.windowManager or { } ? niri) {
          windowManager.niri.settings.binds."Mod+E" = {
            _props.hotkey-overlay-title = "Open herdr";
            spawn = [
              "focus-or-spawn"
              "herdr.workspace"
              "ghostty"
              "--class=herdr.workspace"
              "-e"
              "herdr"
            ];
          };
        };

        home.packages = [ pkgs.local.druk ];

        xdg.configFile = {
          "herdr/config.toml".onChange = ''
            ${herdrBin} server reload-config > /dev/null 2>&1 || true
          '';
        };

        home.activation.herdrMachines = lib.mkIf (config.programs.herdr.machines != [ ]) (
          lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            run install -Dm644 ${herdrEndpoints} \
              "''${XDG_STATE_HOME:-$HOME/.local/state}/herdr/client/endpoints.json"
          ''
        );
      };
    };
}
