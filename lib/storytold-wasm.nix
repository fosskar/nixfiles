{
  fetchCrate,
  buildWasmBindgenCli,
  rustPlatform,
}:
let
  mkWasmBindgenCli =
    {
      version,
      hash,
      cargoHash,
    }:
    buildWasmBindgenCli rec {
      src = fetchCrate {
        pname = "wasm-bindgen-cli";
        inherit version hash;
      };

      cargoDeps = rustPlatform.fetchCargoVendor {
        inherit src;
        inherit (src) pname version;
        hash = cargoHash;
      };
    };
in
{
  # trunk requires the wasm-bindgen version pinned in Cargo.lock; nixpkgs ships 0.2.127
  wasm-bindgen-cli = mkWasmBindgenCli {
    version = "0.2.129";
    hash = "sha256-pcecKQd7E8Opw6bkFoE569epUi7gh5qpQF1e5PJY6V8=";
    cargoHash = "sha256-vmUrWVU7kPJJxO5qIVeAkwQyWDELO1Z4Z5gitz2kco8=";
  };

  # photocraft 0.24.2 pins 0.2.130 while pdfcraft and vectorcraft still pin 0.2.129
  wasm-bindgen-cli_0_2_130 = mkWasmBindgenCli {
    version = "0.2.130";
    hash = "sha256-9Og1O/6/VC3sc5hBjoIWBErmLW2UHGMsTQO+6+m/dng=";
    cargoHash = "sha256-j81sUf1m5yXU4FJfGj7GV+hdqVCV8mRmNb0QIsMCjqw=";
  };

  # fetchCargoVendor skips [[patch.unused]] crates, so offline cargo cannot resolve those patches
  stripUnusedPatches = ''
    for crate in $(sed -n '/^\[\[patch.unused\]\]/{n;s/^name = "\(.*\)"$/\1/p}' Cargo.lock); do
      sed -i "/^\[patch.crates-io\]/,/^\[/{/^$crate = /d}" Cargo.toml
    done
    sed -i '/^\[\[patch.unused\]\]/,$d' Cargo.lock
  '';
}
