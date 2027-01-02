{
  nixfiles.features.dev-host.nixos = {
    boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

    programs.nix-ld.enable = true;
  };
}
