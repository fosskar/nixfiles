{
  nixfiles.features.usbguard.nixos = _: {
    services.usbguard = {
      enable = true;
      dbus.enable = true;

      # allow devices attached at boot so internal keyboard/touchpad/fprint aren't locked out
      presentDevicePolicy = "allow";
      presentControllerPolicy = "allow";

      implicitPolicyTarget = "block";
      insertedDevicePolicy = "apply-policy";

      IPCAllowedGroups = [ "wheel" ];

      # store-backed rules prevent persistent drift; hot-plug needs per-session usbguard allow-device
      rules = ''
        allow id 1050:*
      '';
    };
  };
}
