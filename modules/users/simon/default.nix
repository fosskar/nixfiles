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
      herdr-core = true;
      hunk = true;
      jujutsu = true;
      k8s = true;
      llm = true;
      radicle = true;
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
        systemd.user.startServices = "sd-switch";
        nix.channels = { };
      };
  };
}
