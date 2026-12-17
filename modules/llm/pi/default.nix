_: {
  nixfiles.features.llm.homeManager =
    { inputs, pkgs, ... }:
    let
      piPackage = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.pi;
    in
    {
      imports = [ inputs.pi-pack.homeModules.default ];

      programs.pi-pack.enable = true;

      programs.git.ignores = [ ".pi/" ];

      home.file.".pi/agent/extensions/questionnaire.ts".source =
        "${piPackage}/libexec/pi/examples/extensions/questionnaire.ts";

      programs.pi-coding-agent = {
        enable = true;
        package = piPackage;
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
          packages = [
            # { source = "git:github.com/championswimmer/pi-subagent-manager@v1.16.0"; }
          ];
        };
      };
    };
}
