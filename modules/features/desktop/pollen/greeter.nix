{ inputs, ... }:
{
  nixfiles.features.pollen.greeter.nixos =
    {
      nixfiles,
      config,
      lib,
      pkgs,
      utils,
      ...
    }:
    let
      pollenPkgs = inputs.pollen.packages.${pkgs.stdenv.hostPlatform.system};
      theme = nixfiles.features.theme.meta.active;
    in
    {
      users.groups.pollen-greeter = { };
      users.users.pollen-greeter = {
        isSystemUser = true;
        group = "pollen-greeter";
        home = "/var/lib/pollen-greeter";
        createHome = true;
        description = "Pollen login screen";
      };

      services.displayManager.enable = true;
      environment.pathsToLink = [ "/share/wayland-sessions" ];
      systemd.packages = [ pollenPkgs.pollen-greeter ];
      systemd.tmpfiles.packages = [ pollenPkgs.pollen-greeter ];
      services.dbus.packages = [ pollenPkgs.pollen-greeter ];
      security.polkit.enable = true;

      systemd.services."autovt@tty1".enable = false;
      systemd.services.pollen-login = {
        enable = true;
        wantedBy = [ "graphical.target" ];
        aliases = [ "display-manager.service" ];
        restartIfChanged = false;
      };

      # regular file (pollen-login rejects symlinks)
      environment.etc."pollen-greeter/config.toml" = {
        mode = "0644";
        source = (pkgs.formats.toml { }).generate "pollen-greeter-config.toml" {
          session.default = "pollen";
          appearance = {
            theme_mode = "dark";
            font_family = theme.fonts.sans;
            palette = {
              primary = theme.dark.accent.primary;
              on_primary = theme.dark.bg.base;
              secondary = theme.dark.accent.secondary;
              on_secondary = theme.dark.bg.base;
              tertiary = theme.dark.accent.tertiary;
              on_tertiary = theme.dark.bg.base;
              error = theme.dark.semantic.error;
              on_error = theme.dark.bg.base;
              surface = theme.dark.bg.base;
              on_surface = theme.dark.fg.base;
              on_surface_variant = theme.dark.fg.muted;
              surface_container = theme.dark.bg.surface;
              outline_variant = theme.dark.fg.dim;
              shadow = theme.dark.bg.base;
            };
          };
        };
      };

      security.pam.services.pollen-login-greeter.text = ''
        auth     required ${pkgs.linux-pam}/lib/security/pam_permit.so
        account  required ${pkgs.linux-pam}/lib/security/pam_permit.so
        password required ${pkgs.linux-pam}/lib/security/pam_deny.so
        session  required ${config.security.pam.pam_unixModulePath}
        session  required ${config.systemd.package}/lib/security/pam_systemd.so
        session  required ${pkgs.linux-pam}/lib/security/pam_env.so
      '';

      security.pam.services.pollen-login = lib.mkMerge [
        (lib.mkIf config.security.shadow.enable {
          useDefaultRules = false;
          rules = {
            auth = utils.pam.autoOrderRules [
              {
                name = "login";
                control = "substack";
                modulePath = "login";
              }
            ];
            account = utils.pam.autoOrderRules [
              {
                name = "login";
                control = "include";
                modulePath = "login";
              }
            ];
            password = utils.pam.autoOrderRules [
              {
                name = "login";
                control = "substack";
                modulePath = "login";
              }
            ];
            session = utils.pam.autoOrderRules [
              {
                name = "login";
                control = "include";
                modulePath = "login";
              }
            ];
          };
        })
        (lib.mkIf (!config.security.shadow.enable) { startSession = true; })
      ];

      preservation.preserveAt."/persist".directories = [
        {
          directory = "/var/lib/pollen-greeter";
          user = "pollen-greeter";
          group = "pollen-greeter";
          mode = "0700";
        }
        {
          directory = "/var/lib/pollen-login-appearance";
          user = "root";
          group = "root";
          mode = "0755";
        }
      ];
    };
}
