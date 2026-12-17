{ nixfiles, ... }:
{
  nixfiles.users.simon.workstation = {
    includes = [
      nixfiles.features.cursor
      nixfiles.features.editorconfig
      nixfiles.features.element
      nixfiles.features.ghostty
      nixfiles.features.gtk
      nixfiles.features.herdr-app
      nixfiles.features.hex
      nixfiles.features.mpv
      nixfiles.features.nix-index
      nixfiles.features.qt
      nixfiles.features.rbw
      nixfiles.features.tmux
      nixfiles.features.tuios
      nixfiles.features.udiskie
      nixfiles.features.wezterm
      nixfiles.features.workspace-client
      nixfiles.features.zathura
      nixfiles.features.zed
      nixfiles.features.zen
    ];

    nixos =
      { lib, ... }:
      {
        programs.nh.flake = lib.mkDefault "/home/simon/Projects/nixfiles";
      };

    homeManager =
      { lib, pkgs, ... }:
      {
        home.sessionVariables = {
          TERMINAL = "${lib.getExe pkgs.ghostty}";
          BROWSER = "zen";
          # --wait: git, jj and sudoedit prefer VISUAL and need it to block
          VISUAL = "${lib.getExe pkgs.zed-editor} --wait";
          NH_HOME_FLAKE = "/home/simon/Projects/nixfiles";
        };
      };
  };
}
