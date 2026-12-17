{ nixfiles, ... }:
{
  nixfiles.hosts.laptop = {
    lan = "192.168.10.150";
    roaming = true;

    profiles = [ nixfiles.profiles.laptop ];

    features = [
      nixfiles.features.bcachefs
      nixfiles.features.preservation
      nixfiles.features.lanzaboote
      nixfiles.features.amd-cpu
      nixfiles.features.amd-gpu
      nixfiles.features.usbguard
      nixfiles.features.noctalia
      nixfiles.features.noctalia-greeter
      nixfiles.features.yubikey-gpg-ssh
      nixfiles.features.yubikey-u2f
      (nixfiles.features.static-lan {
        networkmanager = "home";
        wifi = true;
      })
      (nixfiles.features.displays {
        profile = "internal";
        outputs = [
          {
            output = "eDP-1";
            mode = "2880x1920@120Hz";
            scale = 1.75;
            adaptiveSync = true;
          }
        ];
      })
    ];

    nixos =
      { inputs, lib, ... }:
      {
        imports = [
          inputs.nixos-hardware.nixosModules.framework-amd-ai-300-series
        ];

        hardware.fw-fanctrl.enable = true;

        services.lact.enable = lib.mkForce false;

        # overdrive clears PP_GFXOFF_MASK, breaking s0i3 hw sleep on strix point
        hardware.amdgpu.overdrive.enable = lib.mkForce false;

        clan.core.deployment.requireExplicitUpdate = true;
      };

    users.simon = {
      profiles = [ nixfiles.users.simon.profiles.workstation ];

      features = [ (nixfiles.features.herdr-core { machines = [ "workspace" ]; }) ];

      homeManager = {
        programs.noctalia.settings.idle.behavior = {
          lock.timeout = 900;
          suspend.timeout = 1800;
        };

        programs.noctalia.settings.lockscreen_widgets.widget."lockscreen-login-box@eDP-1" = {
          type = "login_box";
          output = "eDP-1";
          cx = 823.0;
          cy = 978.0;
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
}
