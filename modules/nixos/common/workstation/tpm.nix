{
  flake.modules.nixos.workstation =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
      security.tpm2 = {
        enable = lib.mkDefault true;
        tctiEnvironment.enable = lib.mkDefault true;
      };

      users.groups.tss.members = lib.mkIf config.security.tpm2.enable (
        lib.mkAfter config.users.groups.wheel.members
      );

      environment.systemPackages = lib.mkIf config.security.tpm2.enable [
        pkgs.tpm2-tools
        pkgs.tpm2-tss
        pkgs.age-plugin-tpm
      ];
    };
}
