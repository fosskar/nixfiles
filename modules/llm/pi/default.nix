_: {
  flake.modules.homeManager.llm =
    {
      inputs,
      pkgs,
      ...
    }:
    let
      # Temporary override until numtide/llm-agents.nix bumps pi to 1.9.0.
      piVersion = "1.9.0";
      piSrc = pkgs.runCommand "pi-${piVersion}-src-with-lock" { } ''
        mkdir -p $out
        tar -xzf ${
          pkgs.fetchurl {
            url = "https://registry.npmjs.org/@earendil-works/pi-coding-agent/-/pi-coding-agent-${piVersion}.tgz";
            hash = "sha256-HnPYPov2mIeJOjvq/A5frPLyVHcvlxzTTqh2exkva90=";
          }
        } -C $out --strip-components=1
        rm -f $out/npm-shrinkwrap.json
        cp ${./package-lock.json} $out/package-lock.json
      '';
      piPackage = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.pi.overrideAttrs {
        version = piVersion;
        src = piSrc;
        npmDeps = pkgs.fetchNpmDeps {
          fetcherVersion = 2;
          name = "pi-${piVersion}-npm-deps";
          src = piSrc;
          hash = "sha256-A+2LJGFoDGbfBa3027oKF8/Tju39F3kf3WcrMQl22P0=";
        };
      };
    in
    {
      imports = [ inputs.pi-pack.homeModules.default ];

      programs.pi-pack.enable = true;

      programs.git.ignores = [ ".pi/" ];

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
            { source = "git:github.com/rytswd/pi-agent-extensions"; }
            { source = "git:github.com/championswimmer/pi-subagent-manager@v1.16.0"; }
          ];
        };
      };
    };
}
