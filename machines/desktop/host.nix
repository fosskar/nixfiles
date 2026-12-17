{ nixfiles, ... }:
{
  nixfiles.hosts.desktop = {
    lan = "192.168.10.100";

    profiles = [ nixfiles.profiles.workstation ];

    features = [
      nixfiles.features.btrfs
      nixfiles.features.preservation
      nixfiles.features.systemd-boot
      nixfiles.features.amd-cpu
      nixfiles.features.amd-gpu
      (nixfiles.features.tuned "ppd")
      nixfiles.features.deep-sleep
      nixfiles.features.podman
      nixfiles.features.betaflight
      nixfiles.features.wooting
      nixfiles.features.gaming
      nixfiles.features.noctalia
      nixfiles.features.noctalia-greeter
      nixfiles.features.yubikey-gpg-ssh
      nixfiles.features.yubikey-u2f
      (nixfiles.features.static-lan { networkmanager = "lan"; })
      (nixfiles.features.displays {
        profile = "desktop";
        umbriel = true;
        # 16:9 on the ultrawide; the monitor's aspect ratio setting "auto" adds the black bars
        gamemode = {
          output = "DP-1";
          mode = "2560x1440@164.900Hz";
        };
        outputs = [
          {
            output = "DP-1";
            mode = "3440x1440@164.900Hz";
            umbriel = {
              hdr = "on";
              vrr = "disabled";
              # only allows tearing; the gaming feature's window rule requests it
              tearing = true;
            };
          }
          {
            output = "HDMI-A-2";
            mode = "1920x1080@119.982Hz";
            position = [
              3440
              (-450)
            ];
            transform = "270";
            adaptiveSync = false;
          }
        ];
      })
    ];

    nixos = {
      # disable wakeup on logitech receiver; boot-kbd reports abort s3 suspend
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="046d", ATTR{idProduct}=="c094", ATTR{power/wakeup}="disabled"
      '';
    };

    users.simon = {
      profiles = [ nixfiles.users.simon.profiles.workstation ];

      features = [
        nixfiles.features.voice-assistant
        (nixfiles.features.herdr-core { machines = [ "workspace" ]; })
      ];

      homeManager =
        {
          lib,
          osConfig,
          pkgs,
          ...
        }:
        {
          home.packages = [
            pkgs.protonmail-bridge
            pkgs.teamspeak6-client
          ];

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
            Service.ExecStart = "${lib.getExe' osConfig.programs.steam.package "steam"} -silent";
            Install.WantedBy = [ "graphical-session.target" ];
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
