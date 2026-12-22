{
  nixfiles.features.tpm2-autounlock.nixos =
    { lib, ... }:
    {
      options.boot.initrd.luks.devices = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            config.crypttabExtraOpts = [ "tpm2-device=auto" ];
          }
        );
      };
    };
}
