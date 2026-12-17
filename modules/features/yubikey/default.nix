{
  nixfiles.features.yubikey.nixos =
    {
      pkgs,
      ...
    }:
    {
      services.pcscd.enable = true;

      services.udev.packages = [
        pkgs.yubikey-personalization
      ];

      programs.yubikey-touch-detector.enable = true;

      environment.systemPackages = [
        pkgs.yubikey-manager
        pkgs.yubikey-personalization
        pkgs.age-plugin-yubikey
      ];
    };
}
