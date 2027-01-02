_: {
  nixfiles.features.llm.pi.homeManager =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:
    let
      piPackage = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.pi;
      piPackPackages = inputs.pi-pack.packages.${pkgs.stdenv.hostPlatform.system};
      piDir = lib.removePrefix "${config.home.homeDirectory}/" (
        lib.removeSuffix "/" config.programs.pi-coding-agent.configDir
      );
    in
    {
      imports = [ inputs.pi-pack.homeModules.default ];

      programs.pi-pack = {
        enable = true;
        # nixpkgs pythonMetadataCheckPhase requires pname to match pyproject.toml's [project].name;
        # drop once fosskar/pi-pack aligns pname in skills/{osm,paperless}/default.nix.
        package = piPackPackages // {
          osm-cli = piPackPackages.osm-cli.overridePythonAttrs {
            pname = "pi-pack-osm-cli";
          };
          paperless-cli = piPackPackages.paperless-cli.overridePythonAttrs {
            pname = "pi-pack-paperless-cli";
          };
        };
      };

      programs.git.ignores = [ ".pi/" ];

      home.file."${piDir}/extensions/questionnaire.ts".source =
        "${piPackage}/libexec/pi/examples/extensions/questionnaire.ts";

      # Export in shellInit: non-login herdr panes skip hm-session-vars.
      programs.fish.shellInit = ''
        set -gx PI_CODING_AGENT_DIR ${lib.escapeShellArg config.programs.pi-coding-agent.configDir}
      '';

      programs.pi-coding-agent = {
        enable = true;
        package = piPackage;
        configDir = "${config.xdg.configHome}/pi";
        context = ../AGENTS.md;

        settings = {
          defaultProvider = "anthropic";
          defaultModel = "claude-opus-5-5";
          hideThinkingBlock = true;
          followUpMode = "all";
          theme = "grey-teal";
          quietStartup = "header";
          collapseChangelog = true;
          enableInstallTelemetry = false;
          defaultTools = [ "+codemode" ];
          warnings.anthropicExtraUsage = false;
        };
      };
    };
}
