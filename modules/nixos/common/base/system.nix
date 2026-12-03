{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      disabledModules = [
        "profiles/all-hardware.nix"
        "profiles/base.nix"
      ];

      system.tools.nixos-generate-config.enable = false;

      # shellcheck all unit scripts at build time
      systemd.enableStrictShellChecks = lib.mkDefault true;

      # cap local journal size (servers ship logs to victorialogs)
      services.journald.settings.Journal.SystemMaxUse = lib.mkDefault "500M";

      services.fwupd.enable = lib.mkDefault true;
    };
}
