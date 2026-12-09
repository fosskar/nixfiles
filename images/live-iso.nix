{
  config,
  pkgs,
  lib,
  modulesPath,
  ...
}:
let
  hostName = "nixos";
in
{
  imports = [
    "${modulesPath}/profiles/all-hardware.nix"
    "${modulesPath}/installer/cd-dvd/iso-image.nix"
    "${modulesPath}/installer/cd-dvd/channel.nix"
  ];

  isoImage = {
    isoName = "${config.isoImage.isoBaseName}-${config.system.nixos.label}-${pkgs.stdenv.hostPlatform.system}.iso";
    makeEfiBootable = true;
    makeUsbBootable = true;
    appendToMenuLabel = " live";
    squashfsCompression = lib.mkDefault "zstd";
  };

  documentation = {
    enable = lib.mkForce false;
    man.enable = lib.mkForce false;
    doc.enable = lib.mkForce false;
    nixos.enable = lib.mkForce false;
  };

  nixpkgs = {
    hostPlatform = lib.mkDefault "x86_64-linux";
    config.allowUnfree = true;
  };

  services = {
    openssh.settings.PermitRootLogin = lib.mkForce "yes";
  };

  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    supportedFilesystems = lib.mkForce [
      "btrfs"
      "reiserfs"
      "vfat"
      "f2fs"
      "xfs"
      "ntfs"
      "cifs"
    ];
    loader.grub.memtest86.enable = lib.mkForce false;
    # overcommit heuristics break installer in low-memory environments
    kernel.sysctl."vm.overcommit_memory" = "1";
    swraid.enable = true;
    # remove warning about unset mail
    swraid.mdadmConf = "PROGRAM ${pkgs.coreutils}/bin/true";
  };

  networking = {
    inherit hostName;
  };

  environment = {
    systemPackages = [
      pkgs.neovim
      pkgs.git

      pkgs.testdisk
      pkgs.ms-sys
      pkgs.efibootmgr
      pkgs.efivar
      pkgs.parted
      pkgs.gptfdisk
      pkgs.ddrescue
      pkgs.ccrypt
      pkgs.cryptsetup

      pkgs.fuse
      pkgs.fuse3
      pkgs.sshfs-fuse
      pkgs.socat
      pkgs.screen
      pkgs.tcpdump

      pkgs.sdparm
      pkgs.hdparm
      pkgs.pciutils
      pkgs.usbutils
      pkgs.nvme-cli
    ];
    # aggressive evaluator gc: no swap yet on installer
    variables.GC_INITIAL_HEAP_SIZE = "1M";
  };

  users = {
    mutableUsers = false;
    extraUsers.root.password = "nixos";
  };

  swapDevices = lib.mkImageMediaOverride [ ];
  fileSystems = lib.mkImageMediaOverride config.lib.isoFileSystems;

  system = {
    stateVersion = lib.version;
    # pre-seed build deps on the ISO to speed up installation
    extraDependencies = [
      pkgs.stdenv
      pkgs.stdenvNoCC
      pkgs.busybox
      pkgs.jq
      pkgs.makeInitrdNGTool
    ];
  };
}
