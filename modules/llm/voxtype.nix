{ inputs, ... }:
{
  flake.modules.homeManager.voxtype =
    { lib, pkgs, ... }:
    let
      # Symlink siblings into one dir so encoder-model.onnx finds its .data file.
      fetchParakeetModel =
        name: files:
        pkgs.runCommand name { } (
          ''
            mkdir -p "$out"
          ''
          + lib.concatStrings (
            lib.mapAttrsToList (file: hash: ''
              ln -s ${
                pkgs.fetchurl {
                  url = "https://models.voxtype.io/parakeet/${name}/${file}";
                  inherit hash;
                }
              } "$out/${file}"
            '') files
          )
        );

      # English-only v2; multilingual v3 misdetects short English clips as Cyrillic.
      parakeetModel = fetchParakeetModel "parakeet-tdt-0.6b-v2" {
        "config.json" = "sha256-ZmkDx2uXmMrywhCv1PbNYLCKjb+YAOyNejvA0hSKxGY=";
        "decoder_joint-model.onnx" = "sha256-y7UqB71wq1tn+EOdSzzYcEsYRntEMLysta2r4VS40ZE=";
        "encoder-model.onnx" = "sha256-OYe80oF12CnRKIiplqhOj2Kg43TZ/9ZAZiwVFa3GedM=";
        "encoder-model.onnx.data" = "sha256-TatzYtSHTYWWUEWx5BstYd0swPslZxp/az3Ee/EgzEE=";
        "vocab.txt" = "sha256-7BgrcN1CETr/bFNyx1ysWMlSRD6yIyL1e71/U5d9SX0=";
      };
    in
    {
      services.voxtype = {
        enable = true;
        # voxtype uses vendored oniguruma/sqlite, which cargoUseSystemLibs forbids.
        package =
          let
            voxtypePackages = inputs.voxtype.packages.${pkgs.stdenv.hostPlatform.system};
          in
          voxtypePackages.parakeet-migraphx.overrideAttrs {
            paths = [
              (voxtypePackages.voxtype-parakeet-migraphx-unwrapped.overrideAttrs {
                dontCargoUseSystemLibs = true;
              })
            ];
          };
        settings = {
          engine = "parakeet";

          audio.max_duration_secs = 300;

          hotkey = {
            enabled = true;
            mode = "toggle";
            key = "RIGHTCTRL";
          };

          osd.enabled = false;

          output = {
            mode = "type";
            fallback_to_clipboard = true;
            notification.on_transcription = false;
          };

          text = {
            spoken_punctuation = true;
            # Say "submit" to press Enter (batch mode only).
            smart_auto_submit = true;
            replacements = {
              "vox type" = "Voxtype";
              "nick sauce" = "NixOS";
              "nicks" = "nix";
              "mixed graphs" = "MIGraphX";
              "pie chat" = "pi-chat";
              "near eye" = "niri";
            };
          };

          parakeet = {
            model = toString parakeetModel;
            streaming = false;
          };
          vad = {
            enabled = true;
            backend = "energy";
            threshold = 0.4;
          };
        };
      };
    };
}
