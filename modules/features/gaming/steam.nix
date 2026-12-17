{
  nixfiles.features.gaming.nixos =
    { pkgs, ... }:
    {
      programs.steam = {
        enable = true;
        localNetworkGameTransfers.openFirewall = true;
        remotePlay.openFirewall = true;
        gamescopeSession.enable = true;
        extraCompatPackages = [ pkgs.proton-ge-bin ];
        package = pkgs.steam.override {
          extraEnv = {
            PROTON_ENABLE_WAYLAND = 1;
            PROTON_USE_NTSYNC = 1;
          };
        };
      };
    };
}
