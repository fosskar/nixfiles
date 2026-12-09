_: {
  flake.modules.homeManager.shellAliases = _: {
    home.shellAliases = {
      mp = "mkdir -p";
      fcd = "cd $(find -type d | fzf)";
      cls = "clear";
      ll = "ls -lah --color=auto";
      la = "ls -A --color=auto";

      sc = "sudo systemctl";
      jc = "sudo journalctl";
      scu = "systemctl --user ";
      jcu = "journalctl --user";

      g = "git";
      h = "helm";
      d = "docker";
      p = "podman";
      z = "zeditor";

      ".." = "cd ..";
      "..." = "cd ../../";
      "...." = "cd ../../../";
      "....." = "cd ../../../../";
      "......" = "cd ../../../../../";
    };
  };
}
