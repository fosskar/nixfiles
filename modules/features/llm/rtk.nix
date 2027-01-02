_: {
  nixfiles.features.llm.rtk.homeManager =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:
    let
      rtk = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.rtk;
      piDir = lib.removePrefix "${config.home.homeDirectory}/" (
        lib.removeSuffix "/" config.programs.pi-coding-agent.configDir
      );

      # Generate from installed rtk so the thin extension stays in sync.
      rtkExtension =
        pkgs.runCommand "rtk-pi-extension"
          {
            nativeBuildInputs = [ rtk ];
          }
          ''
            export HOME="$PWD"
            rtk init -g --agent pi
            install -Dm644 "$HOME/.pi/agent/extensions/rtk.ts" "$out/rtk.ts"
          '';
    in
    {
      home.packages = [ rtk ];

      # pi picks the parser from the resolved store path, so it must end in .ts
      home.file."${piDir}/extensions/rtk.ts".source = "${rtkExtension}/rtk.ts";
    };
}
