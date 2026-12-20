{
  nixfiles.features.localsend.nixos =
    { lib, ... }:
    {
      programs.localsend = {
        enable = lib.mkDefault true;
        openFirewall = lib.mkDefault true;
      };
    };
}
