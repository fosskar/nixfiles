{
  lib,
  modulesPath,
  ...
}:
{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
  ];

  users = {
    users = {
      root = {
        hashedPassword = lib.mkForce "!";
        initialHashedPassword = lib.mkForce null;
        openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID3AsDe157avF+iFa1TavZHwjDpugyePDqJ6gaRNzGIA openpgp:0xDA6712BE"
        ];
      };
    };
  };

  # silence zfs forceImportRoot warning from installation-cd profile
  boot.zfs.forceImportRoot = false;
  networking.hostId = "8425e349";

  services.qemuGuest.enable = true;

  hardware.firmware = lib.mkForce [ ];

  isoImage.includeSystemBuildDependencies = false;
  # avoid lib.cleanSource pkgs.path in nix-channel-init (https://redirect.github.com/numtide/iets/issues/875)
  system.installer.channel.enable = false;

  nixpkgs.hostPlatform = "x86_64-linux";

  system.stateVersion = "25.05";
}
