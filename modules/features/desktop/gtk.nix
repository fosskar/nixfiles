_: {
  nixfiles.features.gtk.homeManager =
    {
      nixfiles,
      pkgs,
      config,
      ...
    }:
    let
      settings = {
        gtk-decoration-layout = "appmenu:none";
        gtk-error-bell = 0;
      };
    in
    {
      gtk = {
        enable = true;
        font.name = nixfiles.features.theme.meta.active.fonts.sans;
        theme = {
          name = "adw-gtk3-dark";
          package = pkgs.adw-gtk3;
        };
        iconTheme = {
          name = "Papirus-Dark";
          package = pkgs.papirus-icon-theme;
        };
        colorScheme = "dark";
        gtk2.configLocation = "${config.xdg.configHome}/gtk-2.0/gtkrc";
        gtk3.extraConfig = settings;
        gtk4 = {
          theme = config.gtk.theme;
          extraConfig = settings;
        };
      };
    };
}
