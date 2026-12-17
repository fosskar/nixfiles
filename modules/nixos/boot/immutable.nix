{
  # perlless erofs /etc overlay (mutable default); forbiddenDependenciesRegexes off for grub/git/etc.
  nixfiles.features.immutable.nixos =
    {
      config,
      lib,
      modulesPath,
      pkgs,
      ...
    }:
    {
      imports = [ "${modulesPath}/profiles/perlless.nix" ];

      system.forbiddenDependenciesRegexes = lib.mkForce [ ];

      system.etc.overlay = {
        enable = true;
        mutable = lib.mkDefault true;
      };

      # hide etc-metadata erofs loop device from udisks/udiskie
      services.udev.extraRules = ''
        SUBSYSTEM=="block", KERNEL=="loop[0-9]*", ATTR{loop/backing_file}=="*-etc-metadata.erofs", ENV{UDISKS_IGNORE}="1"
      '';

      environment.etc = lib.mkIf (!config.system.etc.overlay.mutable) {
        # stage-2-init creates /etc/nixos unless it is a symlink
        "nixos".source = pkgs.emptyDirectory;
        # replaces systemd's credstore.conf, whose /etc dirs cannot be created on a read-only /etc
        "tmpfiles.d/credstore.conf".text = ''
          z /run/credstore 0700 root root
          z /run/credstore.encrypted 0700 root root
        '';
      };
    };
}
