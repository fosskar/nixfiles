_: {
  nixfiles.features.llm.opencode.homeManager =
    { pkgs, inputs, ... }:
    {
      programs.git.ignores = [ ".opencode/" ];

      programs.opencode = {
        enable = true;
        package = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode2;
        context = ../AGENTS.md;
      };
    };
}
