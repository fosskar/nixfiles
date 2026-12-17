{
  nixfiles.features.tmux.homeManager = _: {
    programs.tmux = {
      enable = true;
      mouse = true;
    };
  };
}
