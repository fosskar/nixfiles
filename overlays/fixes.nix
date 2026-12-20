# temporary package build fixes; drop entries once fixed upstream
_: final: prev: {
  # bump dumbpipe 0.39.0 -> 0.40.4:
  # - https://redirect.github.com/n0-computer/dumbpipe/pull/112 (stop listen-tcp exiting on stray UDP/QAD packets)
  # - https://redirect.github.com/n0-computer/dumbpipe/pull/116 (write tracing logs to stderr, not stdout)
  # - https://redirect.github.com/NixOS/nixpkgs/pull/600662 (drop once nixpkgs updates dumbpipe >= 0.40)
  dumbpipe = prev.dumbpipe.overrideAttrs (
    finalAttrs: _old: {
      version = "0.40.4";
      src = final.fetchFromGitHub {
        owner = "n0-computer";
        repo = "dumbpipe";
        tag = "v${finalAttrs.version}";
        hash = "sha256-M/+LF1ha3r63Ac+tOElNRsU38bX0B1fvAoOT15HSgRg=";
      };
      cargoDeps = final.rustPlatform.fetchCargoVendor {
        inherit (finalAttrs) pname;
        inherit (finalAttrs) version;
        inherit (finalAttrs) src;
        hash = "sha256-Lr3rCmYH03o5r00XYOMa/TbEMWFOIl4yrspLq85SSoM=";
      };
    }
  );
}
