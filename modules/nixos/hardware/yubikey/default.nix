{
  flake.modules.nixos.yubikey =
    {
      pkgs,
      ...
    }:
    {
      # smartcard support
      services.pcscd.enable = true;

      # card access is polkit-mediated via the pcsclite-with-polkit socket,
      # and the daemon reaches the device through its own pcscd group.

      # udev rules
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
