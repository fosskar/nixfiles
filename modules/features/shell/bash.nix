{
  nixfiles.features.bash.homeManager = _: {
    programs.bash = {
      enable = true;
    };
  };
}
