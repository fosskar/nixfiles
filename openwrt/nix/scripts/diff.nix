# diff script: shows what a deploy would change, computed on the device
{
  pkgs,
  lib,
  deploy,
  deviceNames,
}:
pkgs.writeShellApplication {
  name = "openwrt-diff";
  text = ''
    if [ $# -ne 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
      echo "usage: openwrt-diff <device>"
      echo ""
      echo "devices: ${deviceNames}"
      exit 1
    fi
    exec ${lib.getExe deploy} "$1" --dry-run
  '';
}
