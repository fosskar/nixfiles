{
  nixfiles.profiles.workstation.nixos =
    { lib, ... }:
    {
      programs.localsend = {
        enable = lib.mkDefault true;
        openFirewall = lib.mkDefault true;
      };
    };
}
