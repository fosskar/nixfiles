{ inputs, ... }:
{
  flake.modules.homeManager.hex =
    { lib, options, ... }:
    {
      imports = [ inputs.hex.homeManagerModules.hex ];
      config = lib.mkMerge [
        {
          programs.hex = {
            enable = true;
            autostart = true;
            # hold the key left of 1 (^ on the de layout) to dictate
            shortcut = "section";
            settings = {
              # terminals such as herdr paste on ctrl+shift+v only
              paste_with_shift = true;
              sound_theme = "soft";
              recording_audio_behavior = "do_nothing";
              indicator_position = "bottom";
              "labs.live_text" = true;
              "labs.spoken_symbols" = true;
              "labs.spoken_formatting" = true;
              "labs.filler_words" = true;
              "labs.live_typing" = true;
              "labs.section_key_alone" = true;
            };
          };
        }
        (lib.optionalAttrs (options.wayland.windowManager or { } ? niri) {
          # Niri lacks GrabAccelerators for GlobalShortcuts (https://redirect.github.com/niri-wm/niri/pull/4744).
          wayland.windowManager.niri.settings.binds."Alt+Space" = {
            spawn = [
              "hex"
              "dictation"
              "toggle"
            ];
            _props.hotkey-overlay-title = "Toggle Hex dictation";
          };
        })
        (lib.optionalAttrs (options.programs ? umbriel) {
          # Map hex's section keysym to dead_circumflex (key left of 1 on DE layout).
          programs.umbriel.settings.global_shortcuts."anomaly.hex"."dictation-section" = "dead_circumflex";
        })
      ];
    };
}
