{ inputs, ... }:
{
  flake.modules.nixos.umbriel = {
    imports = [ inputs.umbriel.nixosModules.default ];

    programs.umbriel.enable = true;
  };
}
