{
  nixfiles.hosts.laptop = {
    lan = "192.168.10.150";
    roaming = true;

    profile = "laptop";

    features = {
      bcachefs = true;
      preservation = true;
      lanzaboote = true;
      tpm2-autounlock = true;
      cpu.amd = true;
      gpu.amd = true;
      usbguard = true;
      pollen = {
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
      { inputs, ... }:
      {
        imports = [
          inputs.nixos-hardware.nixosModules.framework-amd-ai-300-series
        ];

        hardware.fw-fanctrl.enable = true;

        # retain Framework OEM Secure Boot keys so firmware/BIOS updates remain trusted
        boot.lanzaboote.autoEnrollKeys.includeFirmwareBuiltinKeys = true;

        clan.core.deployment.requireExplicitUpdate = true;
      };

    users.simon = {
      profile = "workstation";

      homeManager = {
        programs.pollen.settings.idle.behavior = {
          lock.timeout = 900;
          suspend.timeout = 1800;
        };
      };
    };
  };
}
