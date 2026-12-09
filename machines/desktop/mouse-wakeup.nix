_: {
  # disable wakeup on logitech receiver; boot-kbd reports abort s3 suspend
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="046d", ATTR{idProduct}=="c094", ATTR{power/wakeup}="disabled"
  '';
}
