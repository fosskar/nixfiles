{
  nixfiles.features.gaming.steam = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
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

        networking.networkmanager.wifi = lib.mkIf config.networking.networkmanager.enable {
          # iwd fails CMD_TRIGGER_SCAN (EINVAL) on the Steam Frame rtw89_8852cu dongle
          backend = "wpa_supplicant";
          # avoid latency spikes on Steam Link / Steam Frame wireless streaming
          powersave = false;
        };
      };

    homeManager =
      {
        lib,
        osConfig ? null,
        pkgs,
        ...
      }:
      let
        steamPkg =
          if osConfig != null && (osConfig.programs.steam.enable or false) then
            osConfig.programs.steam.package
          else
            pkgs.steam;
      in
      {
        # after noctalia.service (Type=notify), so the tray watcher exists when steam registers its icon
        systemd.user.services.steam = {
          Unit = {
            Description = "Steam";
            PartOf = [ "graphical-session.target" ];
            After = [
              "graphical-session.target"
              "noctalia.service"
            ];
          };
          Service.ExecStart = "${lib.getExe' steamPkg "steam"} -silent";
          Install.WantedBy = [ "graphical-session.target" ];
        };

        programs.umbriel.settings = {
          keybinds."Mod+S" = {
            action = "spawn focus-or-spawn steam steam";
            repeat = false;
          };

          window_rule = [
            {
              match.title = "^notificationtoasts_\\d+_desktop$";
              match.app_id = "^steam$";
              default_position = {
                x = 10;
                y = 10;
                anchor = "bottom_right";
              };
            }
          ];
        };
      };
  };
}
