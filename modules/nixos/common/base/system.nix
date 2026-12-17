{
  nixfiles.features.base.nixos =
    { lib, ... }:
    {
      disabledModules = [
        "profiles/all-hardware.nix"
        "profiles/base.nix"
      ];

      system.tools.nixos-generate-config.enable = false;

      systemd.enableStrictShellChecks = lib.mkDefault true;

      services.journald.settings.Journal.SystemMaxUse = lib.mkDefault "500M";

      services.fwupd.enable = lib.mkDefault true;
    };
}
