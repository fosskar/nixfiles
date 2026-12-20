{
  nixfiles.users.simon = {
    features = {
      bash = true;
      bat = true;
      btop = true;
      dircolors = true;
      direnv = true;
      fish = true;
      fzf = true;
      git = true;
      herdr.core = true;
      hunk = true;
      jujutsu = true;
      k8s = true;
      llm = true;
      radicle.client = true;
      ripgrep = true;
      shell-aliases = true;
      ssh = true;
      starship = true;
      zellij = true;
    };

    nixos =
      { pkgs, ... }:
      {
        programs.fish.enable = true;
        users.users.simon.shell = pkgs.fish;
      };

    homeManager =
      { lib, pkgs, ... }:
      {
        home = {
          username = "simon";
          homeDirectory = "/home/simon";
          stateVersion = "25.11";
          sessionVariables.SHELL = "${lib.getExe pkgs.fish}";
        };
        xdg.userDirs = {
          enable = true;
          createDirectories = true;
          # hm default flipped to false; keep exporting XDG_*_DIR like before
          setSessionVariables = true;
          desktop = null;
          music = null;
          publicShare = null;
          templates = null;
          videos = null;
        };
        systemd.user.startServices = "sd-switch";
        nix.channels = { };
      };
  };
}
