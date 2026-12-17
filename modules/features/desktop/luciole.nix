{ inputs, ... }:
{
  nixfiles.features.luciole.nixos =
    { pkgs, ... }:
    {
      xdg.portal.extraPortals = [ inputs.luciole.packages.${pkgs.stdenv.hostPlatform.system}.default ];

      # nixfiles sets xdg.portal.config.umbriel, which replaces the FileChooser line of umbriel's packaged portals.conf
      xdg.portal.config.umbriel."org.freedesktop.impl.portal.FileChooser" = "luciole;gtk";
    };
}
