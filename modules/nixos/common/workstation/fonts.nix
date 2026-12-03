{ config, ... }:
let
  themeFonts = config.flake.themes.${config.flake.theme}.fonts;
in
{
  flake.modules.nixos.workstation =
    { lib, pkgs, ... }:
    {
      fonts = {
        enableDefaultPackages = false;
        fontDir = {
          enable = lib.mkDefault true;
          decompressFonts = lib.mkDefault true;
        };
        fontconfig = {
          defaultFonts = {
            serif = lib.mkDefault [
              "Noto Serif"
              "Noto Color Emoji"
            ];
            sansSerif = lib.mkDefault [
              themeFonts.sans
              "Noto Color Emoji"
            ];
            monospace = lib.mkDefault [
              themeFonts.mono
              "Noto Color Emoji"
            ];
            emoji = lib.mkDefault [ "Noto Color Emoji" ];
          };
          cache32Bit = lib.mkDefault true;
          allowBitmaps = lib.mkDefault false;
          hinting = {
            autohint = lib.mkDefault true;
            style = lib.mkDefault "full";
          };
        };
        packages = [
          pkgs.inter
          pkgs.nerd-fonts.commit-mono
          pkgs.nerd-fonts.symbols-only
          pkgs.noto-fonts
          pkgs.noto-fonts-cjk-sans
          pkgs.noto-fonts-color-emoji
          pkgs.liberation_ttf
          pkgs.dejavu_fonts
        ];
      };
    };
}
