{
  nixfiles.features.dircolors.homeManager = _: {
    programs.dircolors = {
      enable = true;
    };
  };
}
