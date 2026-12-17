_: {
  services.kanshi = {
    enable = true;
    settings = [
      {
        profile.name = "internal";
        profile.outputs = [
          {
            criteria = "eDP-1";
            mode = "2880x1920@120Hz";
            position = "0,0";
            scale = 1.75;
            adaptiveSync = true;
          }
        ];
      }
    ];
  };

  programs.noctalia.settings.idle.behavior = {
    lock.timeout = 900;
    suspend.timeout = 1800;
  };

  programs.noctalia.settings.lockscreen_widgets.widget."lockscreen-login-box@eDP-1" = {
    type = "login_box";
    output = "eDP-1";
    cx = 823.0;
    cy = 978.0;
    box_width = 400.0;
    box_height = 70.0;
    rotation = 0.0;
    settings = {
      layout = "compact";
      show_media = false;
    };
  };
}
