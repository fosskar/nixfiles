{ nixfiles, ... }:
{
  nixfiles.users.simon.workstation = {
    features = {
      cursor = true;
      editorconfig = true;
      ghostty = true;
      gomuks = true;
      gtk = true;
      hcloud = true;
      herdr.app = true;
      herdr.core.machines = [ "workspace" ];
      hex = true;
      mpv = true;
      nix-index = true;
      opencloud-desktop = true;
      proton = true;
      qt = true;
      radicle.client.lazy = true;
      rbw = true;
      tern.client.hosts = [
        {
          spec = "simon@nixworker.nb.${nixfiles.domains.public}";
          name = "nixworker";
        }
      ];
      udiskie = true;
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
