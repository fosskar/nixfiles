_: {
  wayland.windowManager.niri.settings = {
    # outputs managed by kanshi

    _children = [
      {
        workspace = {
          _args = [ "1" ];
          open-on-output = "DP-1";
        };
      }
      {
        workspace = {
          _args = [ "2" ];
          open-on-output = "HDMI-A-2";
        };
      }

      {
        window-rule = {
          _children = [
            { match._props.app-id = "^Element$"; }
            { match._props.app-id = "^element$"; }
            { match._props.app-id = "^io\\.element\\.desktop$"; }
            # Element reports app-id "electron" here
            {
              match._props = {
                app-id = "^electron$";
                title = ".*Element.*";
              };
            }
            { match._props.app-id = "^steam$"; }
          ];
          open-on-workspace = "2";
        };
      }
      {
        window-rule = {
          _children = [
            { match._props.app-id = "^dev\\.zed\\.Zed(-Nightly)?$"; }
          ];
          default-column-width.fixed = 1800;
        };
      }
      {
        window-rule = {
          _children = [
            { match._props.app-id = "^zen-beta$"; }
          ];
          default-column-width.fixed = 1700;
        };
      }
    ];

    # spawning steam against the silent instance surfaces the main window
    binds."Mod+S".spawn = [
      "focus-or-spawn"
      "steam"
      "steam"
    ];
  };
}
