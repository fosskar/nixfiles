# forward browser-open, file-open, and notify-send requests to the attached
# ssh client: agent logins (claude, gh auth, ...) call $BROWSER or xdg-open,
# and scripts call notify-send; requests travel through the RemoteForward
# socket (client.nix) to the desktop/laptop with the newest live
# workspace-relay forward (host-socket-relay.nix).
_: {
  flake.modules.homeManager.workspaceHost =
    { pkgs, lib, ... }:
    let
      remote-open = lib.getExe pkgs.local.remote-open;
    in
    {
      home.packages = [
        pkgs.local.remote-open
        # agents that ignore $BROWSER shell out to xdg-open; same path
        (pkgs.writeShellScriptBin "xdg-open" ''exec ${remote-open} open "$@"'')
        (pkgs.writeShellScriptBin "notify-send" ''exec ${remote-open} notify "$@"'')
      ];
    };
}
