{ nixfiles, ... }:
{
  nixfiles.features.yubikey-lock-on-remove = {
    includes = [ nixfiles.features.yubikey ];

    nixos =
      { pkgs, ... }:
      {
        services.udev.extraRules = ''
          # lock screen when yubikey is unplugged
          ACTION=="remove", \
          ENV{ID_BUS}=="usb", \
          ENV{ID_MODEL_ID}=="0407", \
          ENV{ID_VENDOR_ID}=="1050", \
          ENV{ID_VENDOR}=="Yubico", \
          RUN+="${pkgs.systemd}/bin/loginctl lock-sessions"
        '';
      };
  };
}
