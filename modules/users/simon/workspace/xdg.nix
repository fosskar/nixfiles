{
  nixfiles.users.simon.profiles.workspace.homeManager = {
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
  };
}
