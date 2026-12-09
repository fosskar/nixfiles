_: {
  wayland.windowManager.niri.settings = {
    # outputs managed by kanshi

    _children = [
      {
        workspace = {
          _args = [ "primary" ];
          open-on-output = "eDP-1";
        };
      }
    ];
  };
}
