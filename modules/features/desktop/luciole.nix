{ inputs, ... }:
{
  nixfiles.features.luciole.nixos =
    { lib, pkgs, ... }:
    let
      pollenPkgs = inputs.pollen.packages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      environment.systemPackages = [ pollenPkgs.luciole ];
      xdg.portal.extraPortals = [ pollenPkgs.luciole ];

      # nixfiles sets xdg.portal.config.{umbriel,pollen}, which replaces the FileChooser line of packaged portals.conf
      xdg.portal.config.umbriel."org.freedesktop.impl.portal.FileChooser" = "luciole;gtk";
      xdg.portal.config.pollen."org.freedesktop.impl.portal.FileChooser" = "luciole;gtk";

      services.gvfs.enable = lib.mkDefault true;
      services.udisks2.enable = lib.mkDefault true;
    };
}
