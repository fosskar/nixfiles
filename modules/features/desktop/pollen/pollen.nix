{ inputs, ... }:
{
  nixfiles.features.pollen = {
    optionPaths.homeManager = [ "programs.pollen" ];
    includes.pollen.storage-calendar = true;

    nixos =
      { pkgs, ... }:
      let
        pollenPkgs = inputs.pollen.packages.${pkgs.stdenv.hostPlatform.system};
      in
      {
        environment.systemPackages = [
          pollenPkgs.pollen-session
          pollenPkgs.pollen-desktop
          pollenPkgs.pollen-settings
          pollenPkgs.pollen-greeter
          pollenPkgs.pollen-calc
        ];

        services.displayManager.sessionPackages = [ pollenPkgs.pollen-session ];
        systemd.packages = [ pollenPkgs.pollen-session ];

        xdg.portal.configPackages = [ pollenPkgs.pollen-session ];
        xdg.portal.extraPortals = [ pollenPkgs.pollen-desktop ];
        xdg.portal.config.pollen = {
          default = [
            "umbriel"
            "gtk"
          ];
          "org.freedesktop.impl.portal.Settings" = [
            "gtk"
            "pollen"
          ];
        };
      };

    homeManager =
      {
        nixfiles,
        config,
        lib,
        pkgs,
        ...
      }:
      let
        pollenPkgs = inputs.pollen.packages.${pkgs.stdenv.hostPlatform.system};
        pollenMsg = lib.getExe' pollenPkgs.pollen-desktop "pollen-msg";
        theme = nixfiles.features.theme.meta.active;

        msgBinds = {
          "Mod+Space" = {
            cmd = "panel-toggle launcher";
          };
          "Mod+B" = {
            cmd = "panel-toggle clipboard";
          };
          "Mod+X" = {
            cmd = "panel-toggle session";
          };
          "Mod+M" = {
            cmd = "panel-toggle control-center";
          };
          "XF86AudioRaiseVolume" = {
            locked = true;
            cmd = "volume-up";
          };
          "XF86AudioLowerVolume" = {
            locked = true;
            cmd = "volume-down";
          };
          "XF86AudioMute" = {
            locked = true;
            cmd = "volume-mute-toggle";
          };
          "XF86AudioMicMute" = {
            locked = true;
            cmd = "mic-mute-toggle";
          };
          "XF86MonBrightnessUp" = {
            locked = true;
            cmd = "brightness-up";
          };
          "XF86MonBrightnessDown" = {
            locked = true;
            cmd = "brightness-down";
          };
          "Print" = {
            cmd = "screenshot-region";
          };
          "Ctrl+Print" = {
            cmd = "screenshot-all";
          };
          "Alt+Print" = {
            cmd = "screenshot-window";
          };
        };

        shellUmbrielBinds =
          (lib.mapAttrs (
            _: bind:
            let
              action = "spawn ${pollenMsg} ${bind.cmd}";
            in
            if bind.locked or false then
              {
                inherit action;
                allow_when_locked = true;
              }
            else
              {
                inherit action;
                repeat = false;
              }
          ) msgBinds)
          // {
            "Mod+Shift+L" = {
              action = "session-lock";
              repeat = false;
            };
            "Alt+Tab" = {
              action = "window-switcher-hold";
              repeat = false;
            };
            "Alt+Shift+Tab" = {
              action = "window-switcher-hold reverse";
              repeat = false;
            };
          };

        mkPalette = mode: ansi: {
          primary = mode.accent.primary;
          on_primary = mode.bg.base;
          secondary = mode.accent.secondary;
          on_secondary = mode.bg.base;
          tertiary = mode.accent.tertiary;
          on_tertiary = mode.bg.base;
          error = mode.semantic.error;
          on_error = mode.bg.base;
          surface = mode.bg.base;
          on_surface = mode.fg.base;
          surface_container = mode.bg.surface;
          on_surface_variant = mode.fg.muted;
          outline_variant = mode.fg.dim;
          shadow = mode.bg.base;
          terminal = {
            background = mode.bg.base;
            foreground = mode.fg.base;
            cursor = mode.fg.base;
            cursor_text = mode.bg.base;
            selection_bg = mode.fg.base;
            selection_fg = mode.bg.base;
            inherit (ansi) normal bright;
          };
        };

        palette = {
          version = 3;
          dark = mkPalette theme.dark theme.ansi;
          light = mkPalette theme.light theme.light.ansi;
        };
      in
      {
        imports = [ inputs.pollen.homeModules.pollen ];

        home.packages = [
          pkgs.ddcutil
          # For fosskar/displays plugin.
          pkgs.wlr-randr
          pkgs.wl-mirror
          pkgs.wdisplays
        ];

        xdg.configFile."pollen/palettes/grey-teal.json".text = builtins.toJSON palette;

        programs.pollen = {
          enable = lib.mkDefault true;
          package = null;

          settings = {
            shell = {
              launch_apps_as_systemd_services = lib.mkDefault true;
              lang = lib.mkDefault "en";
              date_format = lib.mkDefault "%d.%m.%y";
              icon_theme = lib.mkDefault "Papirus-Dark";
              font = {
                family = lib.mkDefault theme.fonts.sans;
                monospace = lib.mkDefault theme.fonts.mono;
              };
              screen_corners.enabled = lib.mkDefault true;
              umbriel_overview_type_to_launch_enabled = lib.mkDefault true;
              umbriel_audio_provider_enabled = lib.mkDefault true;
              settings_always_expanded = lib.mkDefault true;
              readline_shortcuts = lib.mkDefault true;
              material = {
                background_opacity = lib.mkDefault 0.7;
                compositor_blur = lib.mkDefault true;
              };
              panel = {
                background_opacity = lib.mkDefault 0.7;
                open_near_click_control_center = lib.mkDefault true;
                session_placement = lib.mkDefault "floating";
                session_position = lib.mkDefault "center";
              };
            };

            osd = {
              position = lib.mkDefault "center_right";
              # sliders are vertical, so their placement comes from position_vertical
              position_vertical = lib.mkDefault "center_right";
              orientation = lib.mkDefault "vertical";
              background_opacity = lib.mkDefault 0.80;
              follow_focused_output = lib.mkDefault true;
              kinds = {
                lock_keys = lib.mkDefault false;
                keyboard_layout = lib.mkDefault false;
                media = lib.mkDefault false;
              };
            };

            theme = {
              source = lib.mkDefault "custom";
              custom_palette = lib.mkDefault "grey-teal";
              qt_widget_style = lib.mkDefault "Fusion";
              qt_color_scheme = lib.mkDefault "pollen-theme";
              templates = {
                builtin_ids = [
                  "qt"
                  "luciole"
                ];
                community_ids = [
                  "zathura"
                  "papirus-icons"
                ];
              };
            };

            bar = {
              order = [ "main" ];
              main = {
                enabled = lib.mkDefault true;
                margin_ends = lib.mkDefault 10;
                margin_edge = lib.mkDefault 5;
                widget_spacing = lib.mkDefault 10;
                start = [
                  "control-center"
                  "workspaces"
                  "disk"
                  "ram"
                  "cpu"
                  "cpu-temp"
                  "gpu-temp"
                ];
                center = [
                  "clock"
                  "weather"
                ];
                end = [
                  "tray"
                  "tray-volume-spacer"
                  "input-volume"
                  "output-volume"
                  "displays"
                  "brightness"
                  "network"
                  "bluetooth"
                  "battery"
                  "notifications"
                  "caffeine"
                  "session"
                ];
              };
            };

            backdrop = {
              enabled = lib.mkDefault true;
            };

            plugins = {
              enabled = [
                "fosskar/displays"
              ];
              source = [
                {
                  kind = "path";
                  name = "nixfiles";
                  location = ./plugins;
                }
              ];
            };

            widget = {
              displays = {
                type = "fosskar/displays:indicator";
              };
              clock = {
                anchor = lib.mkDefault true;
                format = lib.mkDefault "%H:%M\n%d.%m.%y";
              };
              workspaces = {
                label_source = lib.mkDefault "name";
                hide_when_empty = lib.mkDefault true;
                empty_color = lib.mkDefault "on_surface_variant";
              };
              disk = {
                type = "sysmon";
                stat = "disk_used_pct";
              };
              ram = {
                type = "sysmon";
                stat = "ram_pct";
              };
              cpu = {
                type = "sysmon";
                stat = "cpu_usage";
              };
              cpu-temp = {
                type = "sysmon";
                stat = "cpu_temp";
              };
              gpu-temp = {
                type = "sysmon";
                stat = "gpu_temp";
              };
              input-volume = {
                type = "volume";
                device = "input";
                peek = lib.mkDefault true;
              };
              output-volume = {
                type = "volume";
                device = "output";
                peek = lib.mkDefault true;
              };
              brightness.peek = lib.mkDefault true;
              tray-volume-spacer = {
                type = "spacer";
                length = lib.mkDefault 20;
              };
              tray.drawer = lib.mkDefault false;
              network.peek = lib.mkDefault true;
              notifications.hide_when_no_unread = lib.mkDefault false;
              session.color = lib.mkDefault "error";
            };

            idle.behavior = {
              screen-off = {
                enabled = lib.mkDefault true;
                timeout = lib.mkDefault 300;
                action = "screen_off";
              };
              lock = {
                enabled = lib.mkDefault true;
                timeout = lib.mkDefault 1800;
                action = "lock";
              };
              suspend = {
                enabled = lib.mkDefault true;
                timeout = lib.mkDefault 3600;
                action = "suspend";
                lock_before_suspend = lib.mkDefault true;
              };
            };

            battery.device.hidpp_battery_0.warning_threshold = lib.mkDefault 15;

            brightness.enable_ddcutil = lib.mkDefault true;

            bluetooth.connection_notifications = lib.mkDefault true;

            calendar = {
              enabled = lib.mkDefault true;
              refresh_minutes = lib.mkDefault 15;
            };

            lockscreen.lock_before_suspend = lib.mkDefault true;

            location.auto_locate = lib.mkDefault true;

            wallpaper.directory = lib.mkDefault "${config.home.homeDirectory}/Pictures/Wallpapers";

            weather = {
              enabled = lib.mkDefault true;
            };

            notification = {
              position = lib.mkDefault "top_right";
              background_opacity = lib.mkDefault 0.80;
              follow_focused_output = lib.mkDefault true;
            };
          };
        };

        # Prepend mutable UI-saved kanshi profiles so they shadow declarative ones.
        services.kanshi.settings = lib.mkBefore [
          { include = "${config.xdg.configHome}/kanshi/pollen.conf"; }
        ];

        # kanshi fails to start when an included file is missing; seed it empty.
        home.activation.seedPollenKanshiConf = lib.mkIf config.services.kanshi.enable (
          lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            if [ ! -f "${config.xdg.configHome}/kanshi/pollen.conf" ]; then
              run mkdir -p "${config.xdg.configHome}/kanshi"
              run touch "${config.xdg.configHome}/kanshi/pollen.conf"
            fi
          ''
        );

        programs.umbriel.settings = {
          keybinds = shellUmbrielBinds;
          window_rule = [
            {
              match.app_id = "^dev\\.noctalia\\.Pollen\\.Settings$";
              default_floating = true;
              default_floating_size_px = {
                width = 1080;
                height = 920;
              };
            }
          ];
          layer_rule = [
            {
              match.namespace = "^pollen-(bar-[^\"]+|notification|panel|attached-panel|osd|desktop-widget-[^\"]*)$";
              blur = true;
              blur_ignore_alpha = 0.5;
              blur_popups = true;
              blur_optimized = false;
            }
          ];
        };
      };
  };
}
