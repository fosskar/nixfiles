{
  nixfiles.users.simon.workstation = {
    features = {
      cursor = true;
      editorconfig = true;
      element = true;
      ghostty = true;
      gtk = true;
      hcloud = true;
      herdr.app = true;
      hex = true;
      mpv = true;
      nix-index = true;
      qt = true;
      rbw = true;
      tmux = true;
      udiskie = true;
      wezterm = true;
      workspace.client = true;
      zathura = true;
      zed = true;
      zen = true;
    };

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
