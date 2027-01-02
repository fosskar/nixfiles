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
      piWrapped = pkgs.symlinkJoin {
        inherit (piPackage) meta;
        name = "${lib.getName piPackage}-wrapped-${lib.getVersion piPackage}";
        paths = [ piPackage ];
        preferLocalBuild = true;
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/pi \
            --set-default PI_CODING_AGENT_DIR ${lib.escapeShellArg config.programs.pi-coding-agent.configDir}
        '';
      };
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

      programs.pi-coding-agent = {
        enable = true;
        package = piWrapped;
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
