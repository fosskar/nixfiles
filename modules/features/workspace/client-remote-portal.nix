_: {
  nixfiles.features.workspace-client.homeManager =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      systemd.user.sockets.remote-portal = {
        Unit.Description = "remote-portal request socket";
        Socket = {
          ListenStream = "%t/remote-portal.sock";
          Accept = true;
        };
        Install.WantedBy = [ "sockets.target" ];
      };

      systemd.user.services."remote-portal@" = {
        Unit.Description = "handle remotely requested open or notification";
        Service = {
          StandardInput = "socket";
          StandardOutput = "socket";
          Environment = [
            "PATH=${
              lib.makeBinPath [
                pkgs.systemd
                pkgs.xdg-utils
                pkgs.libnotify
                pkgs.zenity
              ]
            }:${config.home.profileDirectory}/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin"
          ];
          ExecStart = "${lib.getExe pkgs.local.remote-portal} serve";
        };
      };
    };
}
