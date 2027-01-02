{
  nixfiles.hosts.desktop = {
    lan = "192.168.10.100";

    profile = "workstation";

    features = {
      btrfs = true;
      preservation = true;
      systemd-boot = true;
      cpu.amd = true;
      gpu.amd = {
        enable = true;
        overclock = true;
      };
      power = {
        tuned = "ppd";
        deep-sleep = true;
      };
      podman = true;
      betaflight = true;
      wooting = true;
      gaming = {
        enable = true;
        prismlauncher = true;
        star-citizen = true;
      };
      pollen = {
        enable = true;
        greeter = true;
      };
      yubikey = {
        gpg-ssh = true;
        u2f = true;
      };
      displays = {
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
      };
    };

    nixos = {
      # disable wakeup on logitech receiver; boot-kbd reports abort s3 suspend
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="046d", ATTR{idProduct}=="c094", ATTR{power/wakeup}="disabled"
      '';
    };

    users.simon = {
      profile = "workstation";
      features = {
        proton.mail-bridge = true;
      };

      homeManager =
        { pkgs, ... }:
        {
          home.packages = [
            pkgs.teamspeak6-client
          ];

          programs.umbriel.settings = {
            workspace = [
              {
                name = "main";
                home_output = "DP-1";
              }
              {
                name = "chat";
                home_output = "HDMI-A-2";
              }
            ];

            window_rule = [
              {
                match.app_id = [
                  "^gomuks-desktop$"
                  "^steam$"
                ];
                default_workspace = "chat";
              }
            ];
          };
        };
    };
  };
}
