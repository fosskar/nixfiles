{ inputs, lib, ... }:
let
  skillsFrom =
    root:
    lib.mapAttrs (name: _: root + "/${name}") (
      lib.filterAttrs (_: type: type == "directory") (builtins.readDir root)
    );
in
{
  nixfiles.features.llm.includes.llm = {
    amp = true;
    antigravity = true;
    claude-code = true;
    codex = true;
    omp = true;
    opencode = true;
    pi = true;
    rtk = true;
  };

  nixfiles.features.llm.meta = {
    skills = skillsFrom ./skills // skillsFrom (inputs.pi-pack + "/skills");

    souls = {
      tars = ./souls/TARS.md;
      rocky = ./souls/ROCKY.md;
      # SOUL.md from github.com/will-assistant/openclaw-agents at 2c04d54d (MIT)
      ted-lasso = ./souls/TED-LASSO.md;
      rick-sanchez = ./souls/RICK-SANCHEZ.md;
      angela-merkel = ./souls/ANGELA-MERKEL.md;
      captain-picard = ./souls/CAPTAIN-PICARD.md;
      aang = ./souls/AANG.md;
    };
  };
}
