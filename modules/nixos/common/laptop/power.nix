{
  flake.modules.nixos.laptop = _: {
    boot.kernelParams = [
      # use native screen backlight interface for systemd-backlight restore
      "acpi_backlight=native"
    ];
  };
}
