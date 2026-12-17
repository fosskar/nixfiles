{
  nixfiles.features.base.nixos =
    { lib, pkgs, ... }:
    {
      environment = {
        defaultPackages = lib.mkForce [ ];
        systemPackages = [
          pkgs.curl
          pkgs.dnsutils
          pkgs.fd
          pkgs.lsof
          pkgs.jq
          pkgs.openssl
          pkgs.tcpdump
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
