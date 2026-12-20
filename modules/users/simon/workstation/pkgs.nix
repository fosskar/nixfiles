{
  nixfiles.users.simon.workstation.homeManager =
    { pkgs, ... }:
    {
      home.packages = [
        # small channel: signal hard-expires old clients; stay ahead of the cutoff
        pkgs.small.signal-desktop

        pkgs.spotify
        pkgs.imv

        # Session QML2_IMPORT_PATH hides QtQuick.Controls from opencloud-desktop.
        (pkgs.symlinkJoin {
          name = "opencloud-desktop";
          paths = [ pkgs.opencloud-desktop ];
          buildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/opencloud --unset QML2_IMPORT_PATH
          '';
        })
        pkgs.obsidian

        pkgs.ausweisapp

        pkgs.pdfcraft
        pkgs.photocraft
        pkgs.vectorcraft
      ];
    };
}
