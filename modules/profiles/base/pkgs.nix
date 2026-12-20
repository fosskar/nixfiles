{
  nixfiles.profiles.base.nixos =
    { lib, pkgs, ... }:
    {
      environment = {
        defaultPackages = lib.mkForce [ ];
        systemPackages = [
          pkgs.fd
          pkgs.lsof
          pkgs.openssl
          pkgs.nmap
          pkgs.wget
          pkgs.unzip
          pkgs.ripgrep
          pkgs.rsync
          pkgs.yq-go
          pkgs.pciutils
          pkgs.nvme-cli
          pkgs.smartmontools
        ];
      };
    };
}
