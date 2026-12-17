{
  flake.modules.nixos.homeManager =
    {
      config,
      lib,
      inputs,
      pkgs,
      ...
    }:
    {
      key = "nixfiles:embedded-home-manager:nixos";
      imports = [
        inputs.home-manager.nixosModules.home-manager
      ];

      home-manager = {
        verbose = true;
        useGlobalPkgs = true;
        useUserPackages = true;
        backupCommand = pkgs.writeShellScript "hm-backup" ''
          src="$1"
          ts="$(date +%Y%m%d%H%M%S)"
          dst="$src.hm.$ts"
          i=0
          while [ -e "$dst" ]; do
            i=$((i+1))
            dst="$src.hm.$ts.$i"
          done
          mv -- "$src" "$dst"
        '';

        extraSpecialArgs = {
          inherit inputs;
          inherit (inputs) self;
        };

        sharedModules = [
          {
            key = "nixfiles:embedded-home-manager:shared-defaults";
            nix.package = lib.mkForce config.nix.package;
            programs.home-manager.enable = true;

            manual.manpages.enable = false;
          }
        ];
      };
    };
}
