{
  nixfiles.features.clamav.nixos = {
    services.clamav = {
      daemon.enable = true;
      updater.enable = true;
    };
  };
}
