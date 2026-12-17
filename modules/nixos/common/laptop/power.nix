{
  nixfiles.features.laptop.nixos = _: {
    boot.kernelParams = [
      # use native screen backlight interface for systemd-backlight restore
      "acpi_backlight=native"
    ];
  };
}
