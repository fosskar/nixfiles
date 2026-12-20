{
  nixfiles.features.proton = {
    homeManager =
      { pkgs, ... }:
      {
        home.packages = [ pkgs.proton-pass-cli ];
        home.sessionVariables.PROTON_PASS_LINUX_KEYRING = "dbus";
      };

    mail-bridge.homeManager =
      { pkgs, ... }:
      {
        home.packages = [ pkgs.protonmail-bridge ];
      };
  };
}
