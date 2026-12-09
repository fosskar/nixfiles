{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      programs.gnupg.agent.enable = lib.mkDefault true;

      security = {
        # disables hibernation as side effect
        protectKernelImage = true;

        lsm = lib.mkForce [
          "landlock"
          "lockdown"
          "yama"
          "integrity"
          "bpf"
        ];
      };
    };
}
