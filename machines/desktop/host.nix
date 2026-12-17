{ nixfiles, ... }:
{
  nixfiles.hosts.desktop = {
    lan = "192.168.10.100";

    features = [
      nixfiles.features.workstationProfile
      nixfiles.features.btrfs
      nixfiles.features.preservation
      nixfiles.features.systemdBoot
      nixfiles.features.amdCpu
      nixfiles.features.amdGpu
      nixfiles.features.tunedPpd
      nixfiles.features.deepSleep
      nixfiles.features.podman
      nixfiles.features.betaflight
      nixfiles.features.wooting
      nixfiles.features.gaming
      nixfiles.features.noctalia
      nixfiles.features.noctalia-greeter
      nixfiles.features.yubikeyGpgSsh
      nixfiles.features.yubikeyU2f
    ];

    nixos = {
      imports = [
        ./bluetooth.nix
        ./mouse-wakeup.nix
        ./networking.nix
      ];
    };

    users.simon = {
      features = [
        nixfiles.features.simonWorkstation
        nixfiles.features.voiceAssistant
      ];

      homeManager = {
        imports = [
          ./home/kanshi.nix
          ./home/pkgs.nix
          ./home/steam.nix
          ./home/umbriel.nix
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
    };
  };
}
