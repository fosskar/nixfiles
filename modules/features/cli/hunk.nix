{
  nixfiles.features.hunk.homeManager =
    {
      lib,
      options,
      pkgs,
      ...
    }:
    {
      home.packages = [ pkgs.hunk ];

      llm = lib.optionalAttrs (options.llm or { } ? externalSkills) {
        externalSkills.hunk-review = "${pkgs.hunk}/share/skills/hunk/hunk-review/SKILL.md";
      };
    };
}
