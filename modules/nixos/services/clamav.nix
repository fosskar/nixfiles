{
  nixfiles.features.clamav.nixos =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.clamav ];
      services.clamav = {
        daemon.enable = true;
        updater.enable = true;
      };
    };
}
