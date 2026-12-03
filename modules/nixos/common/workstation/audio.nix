{
  flake.modules.nixos.workstation =
    {
      lib,
      pkgs,
      ...
    }:
    let
      rate = 48000;
      minQuantum = 32;
      defaultQuantum = 256;
      maxQuantum = 2048;
      minQr = "${toString minQuantum}/${toString rate}";
      defaultQr = "${toString defaultQuantum}/${toString rate}";
      maxQr = "${toString maxQuantum}/${toString rate}";
    in
    {
      services.pipewire = {
        alsa.support32Bit = lib.mkDefault true;

        wireplumber.extraConfig = {
          "10-disable-camera" = {
            "wireplumber.profiles".main."monitor.libcamera" = "disabled";
          };
          "11-usb-audio-autoprofile" = {
            "monitor.alsa.rules" = [
              {
                matches = [ { "device.bus" = "usb"; } ];
                actions.update-props = {
                  "api.acp.auto-profile" = true;
                  "api.acp.auto-port" = true;
                };
              }
            ];
          };
          "98-alsa-low-latency" = {
            "monitor.alsa.rules" = [
              {
                matches = [ { "node.name" = "~alsa_output.*"; } ];
                actions.update-props = {
                  "audio.rate" = rate;
                  "api.alsa.period-size" = 512;
                  "api.alsa.period-num" = 3;
                };
              }
            ];
          };
        };

        extraConfig = {
          pipewire."99-low-latency" = {
            "context.properties" = {
              "default.clock.rate" = rate;
              "default.clock.quantum" = defaultQuantum;
              "default.clock.allowed-rates" = [
                44100
                48000
              ];
              "default.clock.min-quantum" = minQuantum;
              "default.clock.max-quantum" = maxQuantum;
            };
          };
          pipewire-pulse."92-pulse-low-latency" = {
            "pulse.properties" = {
              "pulse.min.req" = minQr;
              "pulse.min.quantum" = minQr;
              "pulse.default.req" = defaultQr;
              "pulse.max.req" = maxQr;
              "pulse.max.quantum" = maxQr;
            };
            "stream.properties" = {
              "node.latency" = defaultQr;
              "resample.quality" = 4;
            };
          };
        };
      };

      environment.systemPackages = [
        pkgs.pwvucontrol
        pkgs.playerctl
        pkgs.pamixer
      ];
    };
}
