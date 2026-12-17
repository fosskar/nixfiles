{ config, pkgs, ... }:
{
  services.kanshi = {
    enable = true;
    settings = [
      {
        profile.name = "desktop";
        profile.outputs = [
          {
            criteria = "DP-1";
            mode = "3440x1440@164.900Hz";
            position = "0,0";
            scale = 1.0;
          }
          {
            criteria = "HDMI-A-2";
            mode = "1920x1080@119.982Hz";
            position = "3440,-450";
            scale = 1.0;
            transform = "270";
            adaptiveSync = false;
          }
        ];
      }
    ];
  };

  programs.umbriel.settings = {
    keybinds."Mod+S" = {
      action = "spawn focus-or-spawn steam steam";
      repeat = false;
    };

    workspace = [
      {
        name = "main";
        output = "DP-1";
      }
      {
        name = "chat";
        output = "HDMI-A-2";
      }
    ];

    window_rule = [
      {
        match.app_id = [
          "^element-desktop$"
          "^WebCord$"
          "^steam$"
        ];
        default_workspace = "chat";
      }
    ];

    # outputs in include so main config doesn't override gamemode.toml; absolute paths (nix store symlink)
    include = {
      files = [ "${config.xdg.configHome}/umbriel/outputs.toml" ];
      # written by the noctalia displays plugin's game mode
      optional.files = [ "${config.xdg.configHome}/umbriel/gamemode.toml" ];
    };
  };

  xdg.configFile."umbriel/outputs.toml".source =
    (pkgs.formats.toml { }).generate "umbriel-outputs.toml"
      {
        # mirrors the kanshi profile above (aw3423dwf qd-oled)
        output."DP-1" = {
          mode = "3440x1440@165";
          position = [
            0
            0
          ];
          hdr = "on";
          vrr = "disabled";
          # only allows tearing; the gaming feature's window rule requests it
          tearing = true;
        };

        output."HDMI-A-2" = {
          mode = "1920x1080@120";
          position = [
            3440
            (-450)
          ];
          transform = "270";
        };
      };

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
}
