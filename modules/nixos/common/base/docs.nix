{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      # disable all local documentation (man, doc, info, nixos) on every host
      documentation = {
        enable = lib.mkDefault false;
        # programs.fish mkDefault-enables this even when documentation.enable = false
        man.cache.enable = false;
      };
    };
}
