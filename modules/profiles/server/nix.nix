{
  nixfiles.profiles.server.nixos = {
    services.harmonia.gc = {
      enable = true;
      automatic = true;
      deleteOlderThan = "7d";
      keepRecent = "1d";
    };
  };
}
