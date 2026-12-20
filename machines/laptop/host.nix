{
  nixfiles.hosts.laptop = {
    lan = "192.168.10.150";
    roaming = true;

    profile = "laptop";

    features = {
      bcachefs = true;
      preservation = true;
      lanzaboote = true;
      cpu.amd = true;
      gpu.amd = true;
      usbguard = true;
      noctalia = {
        enable = true;
        greeter = true;
      };
      yubikey = {
        gpg-ssh = true;
        u2f = true;
      };
      displays = {
        profile = "internal";
        outputs = [
          {
            output = "eDP-1";
            mode = "2880x1920@120Hz";
            scale = 1.75;
            adaptiveSync = true;
          }
        ];
      };
    };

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
      profile = "workstation";
      features.herdr.core.machines = [ "workspace" ];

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
