{
  nixfiles.features.dev-host.nixos =
    { inputs, ... }:
    {
      boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

      programs.nix-ld.enable = true;

      nix.settings.nix-path = [ "nixpkgs=${inputs.nixpkgs}" ];
    };
}
