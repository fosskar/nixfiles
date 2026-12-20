{
  nixfiles.features.tracing.nixos =
    { lib, pkgs, ... }:
    {
      environment.systemPackages = [
        pkgs.strace
        (lib.lowPrio pkgs.perf)
      ];
    };

  nixfiles.features.tracing.ebpf.nixos =
    { pkgs, ... }:
    {
      programs.bcc.enable = !pkgs.stdenv.hostPlatform.isRiscV;
      programs.sysdig.enable = !pkgs.stdenv.hostPlatform.isAarch64 && !pkgs.stdenv.hostPlatform.isRiscV;
    };
}
