{
  flake.modules.nixos.niri =
    { pkgs, ... }:
    {
      programs.niri = {
        enable = true;
        # luciole is the file chooser; true puts nautilus on the session bus
        useNautilus = false;
      };

      # niri 26.04 lacks GrabAccelerators; disable so apps fall back to niri binds (https://redirect.github.com/niri-wm/niri/pull/4744)
      xdg.portal.config.niri."org.freedesktop.impl.portal.GlobalShortcuts" = "none";

      environment.systemPackages = [
        pkgs.xwayland-satellite
      ];
    };
}
