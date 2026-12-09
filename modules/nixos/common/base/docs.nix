{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      documentation = {
        enable = lib.mkDefault false;
        # programs.fish mkDefault-enables this even when documentation.enable = false
        man.cache.enable = false;
      };
    };
}
