{
  nixfiles.profiles.server.nixos =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.zellij ];

      programs.zsh = {
        promptInit = ''
          PROMPT='%B%F{red}%n@%m%f%b:%F{blue}%~%f %# '
        '';
        enableBashCompletion = true;
        autosuggestions.enable = true;
        syntaxHighlighting = {
          enable = true;
          patterns."rm -rf *" = "fg=black,bg=red";
          styles.alias = "fg=magenta";
          highlighters = [
            "main"
            "brackets"
            "pattern"
          ];
        };
      };
    };
}
