{ nixfiles, ... }: {
  nixfiles.profiles.laptop.includes = [
    nixfiles.profiles.workstation
    nixfiles.features.logind
    (nixfiles.features.tuned "ppd")
    nixfiles.features.upower
    nixfiles.features.fprint
    nixfiles.features.yubikey-lock-on-remove
  ];
}
