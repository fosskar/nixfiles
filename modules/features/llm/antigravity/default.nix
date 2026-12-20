_: {
  nixfiles.features.llm.antigravity.homeManager =
    { pkgs, inputs, ... }:
    {
      home.packages = [ inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-cli ];
    };
}
