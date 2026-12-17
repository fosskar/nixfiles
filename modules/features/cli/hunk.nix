{
  nixfiles.features.hunk.homeManager =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.hunk ];

      llm.externalSkills.hunk-review = "${pkgs.hunk}/share/skills/hunk/hunk-review/SKILL.md";
    };
}
