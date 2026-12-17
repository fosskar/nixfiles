{
  nixfiles.profiles.base.nixos =
    { lib, pkgs, ... }:
    {
      users.defaultUserShell = pkgs.zsh;
      environment.pathsToLink = [ "/share/zsh" ];
      programs.zsh.enable = lib.mkDefault true;
    };
}
