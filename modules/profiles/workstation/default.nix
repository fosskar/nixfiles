{ inputs, nixfiles, ... }: {
  nixfiles.profiles.workstation = {
    includes = [
      nixfiles.profiles.base
      nixfiles.features.nix-access-tokens
      nixfiles.features.hcloud
      nixfiles.features.yubikey
      nixfiles.features.umbriel
      nixfiles.features.luciole
      nixfiles.features.cursor
      nixfiles.features.editorconfig
      nixfiles.features.ghostty
      nixfiles.features.gtk
      nixfiles.features.herdr-app
      nixfiles.features.hex
      nixfiles.features.bluetooth
      nixfiles.features.mpv
      nixfiles.features.nix-index
      nixfiles.features.qt
      nixfiles.features.rbw
      nixfiles.features.tmux
      nixfiles.features.tuios
      nixfiles.features.udiskie
      nixfiles.features.wezterm
      nixfiles.features.workspace-client
      nixfiles.features.zed
      nixfiles.features.zathura
      nixfiles.features.zen
    ];
    nixos = { lib, pkgs, ... }: {
      imports = [ inputs.srvos.nixosModules.desktop ];
      programs.nh.flake = lib.mkDefault "/home/simon/Projects/nixfiles";
      users.users.simon.shell = pkgs.fish;
    };
    homeManager = { lib, pkgs, ... }: {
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
