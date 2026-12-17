{
  nixfiles.profiles.workstation.nixos = _: {
    programs.fish = {
      enable = true;
      useBabelfish = true;
    };

    # home-manager runs compinit (https://redirect.github.com/nix-community/home-manager/issues/3965)
    programs.zsh = {
      enableGlobalCompInit = false;
      enableCompletion = false;
    };
  };
}
