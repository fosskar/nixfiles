_: {
  flake.modules.homeManager.workspaceClient =
    { pkgs, lib, ... }:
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
            }"
          ];
          ExecStart = "${lib.getExe pkgs.local.remote-portal} serve";
        };
      };
    };
}
