{
  nixfiles.profiles.base.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      isBareMetal =
        (config.hardware.facter.report.virtualisation or "none") == "none"
        && !config.services.qemuGuest.enable;
    in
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
        ]
        ++ lib.optionals isBareMetal [
          pkgs.pciutils
          pkgs.nvme-cli
          pkgs.smartmontools
        ];
      };
    };
}
