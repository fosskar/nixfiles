_: {
  nixfiles.features.llm.amp.homeManager =
    { pkgs, inputs, ... }:
    {
      home.packages = [ inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.amp ];
    };
}
