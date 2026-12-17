{ nixfiles, ... }:
{
  nixfiles.users.simon = {
    features = [
      nixfiles.features.bash
      nixfiles.features.bat
      nixfiles.features.btop
      nixfiles.features.dircolors
      nixfiles.features.direnv
      nixfiles.features.fish
      nixfiles.features.fzf
      nixfiles.features.git
      nixfiles.features.herdrCore
      nixfiles.features.hunk
      nixfiles.features.jujutsu
      nixfiles.features.k8s
      nixfiles.features.llm
      nixfiles.features.radicle
      nixfiles.features.ripgrep
      nixfiles.features.shellAliases
      nixfiles.features.ssh
      nixfiles.features.starship
      nixfiles.features.zellij
    ];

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
