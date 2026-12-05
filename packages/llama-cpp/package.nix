{
  lib,
  pkgs,
  fetchFromGitHub,
  nix-update-script,
  cudaSupport ? true,
  vulkanSupport ? true,
  rpcSupport ? true,
}:
# one build for every host: GGML_BACKEND_DL loads the cuda backend on nixbox
# and the vulkan backend on nixworker at runtime. the llama-cpp router and
# its rpc servers must run the same build: the ggml rpc protocol is versioned
(pkgs.llama-cpp.override { inherit cudaSupport vulkanSupport rpcSupport; }).overrideAttrs (
  finalAttrs: old: {
    version = "1.1.1";

    src = fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      tag = "v${finalAttrs.version}";
      hash = "sha256-TbaztJwADE4M3BsdAQ/tz44UuzHWDRU6uWZWInzjgLw=";
    };

    npmDepsHash = "sha256-QtlMC9hCg/FG6oy5r5vwZKudJuLi1VoBuWnwHT86uEI=";

    # the web ui layout and build number belong to the pinned src, not to
    # the version nixpkgs packages
    npmRoot = "ui/lib/ui";
    preConfigure = ''
      pushd ${finalAttrs.npmRoot}
      substituteInPlace package.json --replace-fail " && publint" ""
      LLAMA_BUILD_NUMBER=12359 npm run build
      popd
    '';

    # nixbox's gpu (cudaCapabilities 12.0 in nvidia.nix); the flake pkgs keep
    # the default capabilities, which compile kernels for every architecture
    cmakeFlags =
      lib.filter (flag: !lib.hasPrefix "-DCMAKE_CUDA_ARCHITECTURES" flag) old.cmakeFlags
      ++ lib.optional cudaSupport (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "120");

    # semver releases only; upstream also tags every nightly build as
    # b<number>, which pushes semver releases out of the atom feed
    passthru = old.passthru // {
      updateScript = nix-update-script {
        extraArgs = [
          "--use-github-releases"
          # the newest semver release is among the last few nightlies
          "--github-releases-limit"
          "100"
          "--version-regex"
          "^v(\\d+\\.\\d+\\.\\d+)$"
        ];
      };
    };
  }
)
