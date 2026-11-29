# one file per fix, each adding to flake.modules.nixos.securityFixes. a fix
# warns once upstream contains it, so the file gets removed. name patch files
# after their CVE id: vulnix then stops reporting that CVE for the package.
# pkgs.patched (overlays/patched-pkgs.nix) has packages from unmerged nixpkgs PRs
{
  flake.modules.nixos.securityFixes = { };
}
