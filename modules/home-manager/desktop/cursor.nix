_: {
  nixfiles.features.cursor.homeManager =
    { pkgs, ... }:
    {
      home.pointerCursor = {
        enable = true;
        name = "phinger-cursors-light"; # alt: Bibata-Modern-Classic
        package = pkgs.phinger-cursors;
        size = 20;
        gtk.enable = true;
        x11.enable = true;
      };
    };
}
