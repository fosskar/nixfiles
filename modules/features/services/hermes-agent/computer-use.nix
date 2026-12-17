{ inputs, ... }:
{
  nixfiles.features.hermes-computer-use.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      display = ":99";
      driver = inputs.cua.packages.${pkgs.stdenv.hostPlatform.system}.cua-driver;
      inherit (config.services.hermes-agent) user group;
      botDesktop = pkgs.buildEnv {
        name = "hermes-bot-desktop";
        paths = [
          pkgs.tigervnc
          pkgs.xfwm4
          pkgs.xfce4-panel
          pkgs.xfdesktop
          pkgs.xfce4-settings
          pkgs.xfce4-terminal
          pkgs.xfconf
          pkgs.dbus
          pkgs.xauth
          pkgs.xdpyinfo
          pkgs.setxkbmap
          pkgs.xprop
          pkgs.xsetroot
          pkgs.xset
          pkgs.adwaita-icon-theme
          pkgs.hicolor-icon-theme
        ];
        pathsToLink = [
          "/bin"
          "/share"
        ];
      };
    in
    {
      # needed for org.a11y.Bus so cua-driver capture(mode='som') gets accessibility trees
      services.gnome.at-spi2-core.enable = true;

      services.hermes-agent = {
        extraPackages = [
          driver
          # capture.rs shells out to `import` for window screenshots
          pkgs.imagemagick
          botDesktop
        ];

        managed.environment = {
          DISPLAY = display;
          # pins nix cua-driver and prevents hermes from running its own installer
          HERMES_CUA_DRIVER_CMD = lib.getExe driver;
          # dbus-run-session needs botDesktop/share on XDG_DATA_DIRS to find xfconfd
          XDG_DATA_DIRS = "${botDesktop}/share:/etc/profiles/per-user/${user}/share:/run/current-system/sw/share";
        };
      };

      # hermes-agent needs the shared /tmp for Xvfb/Xvnc sockets and locks
      systemd.services.hermes-agent.serviceConfig.PrivateTmp = lib.mkForce false;

      systemd.services.hermes-xvfb = {
        description = "virtual display for the Hermes agent";
        wantedBy = [ "multi-user.target" ];
        before = [ "hermes-agent.service" ];
        serviceConfig = {
          ExecStart = "${lib.getExe' pkgs.xorg-server "Xvfb"} ${display} -screen 0 1920x1080x24 -nolisten tcp";
          User = user;
          Group = group;
          Restart = "always";
          RestartSec = 5;
        };
      };

      # cua-driver needs a WM for EWMH window properties
      systemd.services.hermes-openbox = {
        description = "window manager on the Hermes virtual display";
        wantedBy = [ "multi-user.target" ];
        after = [ "hermes-xvfb.service" ];
        requires = [ "hermes-xvfb.service" ];
        environment.DISPLAY = display;
        serviceConfig = {
          ExecStart = lib.getExe' pkgs.openbox "openbox";
          User = user;
          Group = group;
          Restart = "always";
          RestartSec = 5;
        };
      };
    };
}
