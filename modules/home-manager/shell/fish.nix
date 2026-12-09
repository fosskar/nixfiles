_: {
  flake.modules.homeManager.fish = _: {
    programs.fish = {
      enable = true;

      functions = {
        jjp = ''
          jj commit -m "$argv[1]" && jj bookmark set main -r @- && jj git push
        '';

        gp = ''
          git add -A && git commit -m "$argv[1]" && git push
        '';
      };

      interactiveShellInit = ''
        set fish_greeting
      '';
    };
  };
}
