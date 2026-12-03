{
  # Ready-to-enable drop-in wrapper: puts iets's classic commands (nix,
  # nix-build, nix-shell, nix-instantiate, nix-eval-jobs) in front of C++ Nix,
  # falling back to C++ Nix on unsupported subcommands/flags. Unimported by
  # default while iets lacks IFD support.
  flake.modules.nixos.ietsClassic =
    {
      inputs,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [ inputs.iets.nixosModules.default ];

      iets.classic = {
        enable = true;
        nix = lib.mkDefault pkgs.nixVersions.stable;
      };
    };
}
