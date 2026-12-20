{
  nixfiles.features.gomuks.homeManager =
    { lib, pkgs, ... }:
    let
      gomuks = pkgs.symlinkJoin {
        name = "gomuks-desktop";
        paths = [ pkgs.gomuks-desktop ];
        buildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/gomuks-desktop \
            --add-flags "--password-store=gnome-libsecret"
        '';
      };
    in
    {
      home.packages = [ gomuks ];

      # after noctalia.service (Type=notify), so the tray watcher exists when gomuks registers its icon
      systemd.user.services.gomuks-desktop = {
        Unit = {
          Description = "Gomuks";
          PartOf = [ "graphical-session.target" ];
          After = [
            "graphical-session.target"
            "noctalia.service"
          ];
        };
        Service.ExecStart = lib.getExe' gomuks "gomuks-desktop";
        Install.WantedBy = [ "graphical-session.target" ];
      };

      programs.umbriel.settings.keybinds."Mod+Y" = {
        action = "spawn focus-or-spawn gomuks-desktop gomuks-desktop";
        repeat = false;
      };
    };
}
