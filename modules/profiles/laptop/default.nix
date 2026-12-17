{ nixfiles, ... }: {
  nixfiles.profiles.laptop.includes = [
    nixfiles.profiles.workstation
    nixfiles.features.logind
    nixfiles.features.tunedPpd
    nixfiles.features.upower
    nixfiles.features.fprint
    nixfiles.features.yubikeyLockOnRemove
  ];
}
