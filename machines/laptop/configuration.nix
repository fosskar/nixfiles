{
  self,
  lib,
  inputs,
  ...
}:
{
  imports = [
    inputs.nixos-hardware.nixosModules.framework-amd-ai-300-series
    self.modules.nixos.amdGpu
    self.modules.nixos.amdCpu
    self.modules.nixos.lanzaboote
    self.modules.nixos.usbguard
    ./home
    ./networking.nix
  ];

  hardware.fw-fanctrl.enable = true;

  services.lact.enable = lib.mkForce false;

  # overdrive clears PP_GFXOFF_MASK, breaking s0i3 hw sleep on strix point
  hardware.amdgpu.overdrive.enable = lib.mkForce false;

  clan.core.deployment.requireExplicitUpdate = true;
}
