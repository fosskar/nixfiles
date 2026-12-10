{
  self,
  ...
}:
{
  home-manager.users.simon = {
    imports = [
      self.modules.homeManager.gaming
      self.modules.homeManager.herdrApp
      self.modules.homeManager.herdrCore
      self.modules.homeManager.voiceAssistant
      self.modules.homeManager.noctalia
      ./kanshi.nix
      ./niri.nix
      ./pkgs.nix
      ./steam.nix
      ./umbriel.nix
    ];
    programs.herdr-core.machines = [ "workspace" ];
    # 16:9 on the ultrawide; the monitor's aspect ratio setting "auto" adds the black bars
    programs.noctalia.settings.plugin_settings."fosskar/displays" = {
      gamemode_output = "DP-1";
      gamemode_mode = "2560x1440@164.900Hz";
    };
    programs.noctalia.settings.lockscreen_widgets.widget = {
      clock_main = {
        type = "clock";
        output = "DP-1";
        cx = 1720.0;
        cy = 360.0;
        rotation = 0.0;
        settings.format = "{:%H:%M}";
      };
      weather_main = {
        type = "weather";
        output = "DP-1";
        cx = 1720.0;
        cy = 540.0;
        rotation = 0.0;
      };
      "lockscreen-login-box@DP-1" = {
        type = "login_box";
        output = "DP-1";
        cx = 1720.0;
        cy = 1321.0;
        box_width = 400.0;
        box_height = 70.0;
        rotation = 0.0;
        settings = {
          layout = "compact";
          show_media = false;
        };
      };
      "lockscreen-login-box@HDMI-A-2" = {
        type = "login_box";
        output = "HDMI-A-2";
        cx = 960.0;
        cy = 961.0;
        box_width = 400.0;
        box_height = 70.0;
        rotation = 0.0;
        settings = {
          layout = "compact";
          show_media = false;
        };
      };
    };
  };
}
