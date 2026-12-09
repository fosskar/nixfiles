# handle URL, file, and notification requests sent from the workspace host.
# the workspace host forwards its /run/user/1000/remote-open.sock here via ssh
# RemoteForward (client.nix); remote-open serve reads one JSON-framed request
# from the systemd socket, confirms URLs via xdg-desktop-portal and files via
# zenity, and replies with ok/error.
_: {
  flake.modules.homeManager.workspaceClient =
    { pkgs, lib, ... }:
    {
      systemd.user.sockets.remote-open = {
        Unit.Description = "remote-open request socket";
        Socket = {
          ListenStream = "%t/remote-open.sock";
          Accept = true;
        };
        Install.WantedBy = [ "sockets.target" ];
      };

      systemd.user.services."remote-open@" = {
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
          ExecStart = "${lib.getExe pkgs.local.remote-open} serve";
        };
      };
    };
}
