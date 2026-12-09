{
  lib,
  pkgs,
  fetchFromGitHub,
  nix-update-script,
  cudaSupport ? true,
  vulkanSupport ? true,
  rpcSupport ? true,
}:
# Single build for all hosts (GGML_BACKEND_DL loads cuda/vulkan at runtime; rpc protocol is versioned).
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

    # Web UI layout and build number match the pinned src, not nixpkgs.
    npmRoot = "ui/lib/ui";
    preConfigure = ''
      pushd ${finalAttrs.npmRoot}
      substituteInPlace package.json --replace-fail " && publint" ""
      LLAMA_BUILD_NUMBER=12359 npm run build
      popd
    '';

    # Target nixbox GPU (sm_120) instead of compiling kernels for all CUDA architectures.
    cmakeFlags =
      lib.filter (flag: !lib.hasPrefix "-DCMAKE_CUDA_ARCHITECTURES" flag) old.cmakeFlags
      ++ lib.optional cudaSupport (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "120");

    # Filter semver releases; nightly b<n> tags crowd them out of the atom feed.
    passthru = old.passthru // {
      updateScript = nix-update-script {
        extraArgs = [
          "--use-github-releases"
          "--github-releases-limit"
          "100"
          "--version-regex"
          "^v(\\d+\\.\\d+\\.\\d+)$"
        ];
      };
    };
  }
)
