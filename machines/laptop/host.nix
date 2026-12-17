{ nixfiles, ... }:
{
  nixfiles.hosts.laptop = {
    lan = "192.168.10.150";
    roaming = true;

    features = [
      nixfiles.features.laptopProfile
      nixfiles.features.bcachefs
      nixfiles.features.preservation
      nixfiles.features.lanzaboote
      nixfiles.features.amdCpu
      nixfiles.features.amdGpu
      nixfiles.features.usbguard
      nixfiles.features.noctalia
      nixfiles.features.noctalia-greeter
      nixfiles.features.yubikeyGpgSsh
      nixfiles.features.yubikeyU2f
    ];

    nixos =
      { inputs, lib, ... }:
      {
        imports = [
          inputs.nixos-hardware.nixosModules.framework-amd-ai-300-series
          ./networking.nix
        ];

        hardware.fw-fanctrl.enable = true;

        services.lact.enable = lib.mkForce false;

        # overdrive clears PP_GFXOFF_MASK, breaking s0i3 hw sleep on strix point
        hardware.amdgpu.overdrive.enable = lib.mkForce false;

        clan.core.deployment.requireExplicitUpdate = true;
      };

    users.simon = {
      features = [
        nixfiles.features.simonWorkstation
      ];

      homeManager = {
        imports = [
          ./home/kanshi.nix
          ./home/noctalia.nix
        ];

        programs.herdr-core.machines = [ "workspace" ];
      };
    };
  };
}
