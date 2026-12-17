{
  nixfiles.profiles.server.nixos =
    {
      lib,
      pkgs,
      ...
    }:
    {
      environment.systemPackages = [
        pkgs.strace
        (lib.lowPrio pkgs.perf)
      ];
    };
}
