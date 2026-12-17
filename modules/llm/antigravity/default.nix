_: {
  nixfiles.features.llm.homeManager =
    { pkgs, inputs, ... }:
    {
      home.packages = [ inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-cli ];
    };
}
