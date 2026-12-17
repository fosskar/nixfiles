_: {
  nixfiles.features.workspace-host.homeManager =
    { pkgs, lib, ... }:
    let
      remote-portal = lib.getExe pkgs.local.remote-portal;
    in
    {
      home.packages = [
        pkgs.local.remote-portal
        (pkgs.writeShellScriptBin "xdg-open" ''exec ${remote-portal} open "$@"'')
        (pkgs.writeShellScriptBin "notify-send" ''exec ${remote-portal} notify "$@"'')
      ];
    };
}
