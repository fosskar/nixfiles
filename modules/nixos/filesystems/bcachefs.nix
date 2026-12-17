{
  nixfiles.features.bcachefs.nixos =
    {
      lib,
      pkgs,
      config,
      utils,
      ...
    }:
    let
      bcachefsBootFs = lib.filterAttrs (
        _: fs: fs.fsType == "bcachefs" && utils.fsNeededForBoot fs
      ) config.fileSystems;

      unlockServices = lib.sort (a: b: a < b) (
        lib.mapAttrsToList (mp: _: "unlock-bcachefs-${utils.escapeSystemdPath mp}") bcachefsBootFs
      );

      firstUnlock = lib.head unlockServices;
      restUnlocks = lib.tail unlockServices;
    in
    {
      boot.supportedFilesystems = [ "bcachefs" ];
      environment.systemPackages = [ pkgs.bcachefs-tools ];
      boot.initrd.systemd = lib.mkIf (unlockServices != [ ]) {
        initrdBin = [ pkgs.keyutils ];

        services =
          # first service unlocks and links key to session keyring; rest are no-ops waiting on it
          {
            ${firstUnlock}.serviceConfig = {
              KeyringMode = "inherit";
              ExecStartPost = "${pkgs.keyutils}/bin/keyctl link @u @s";
            };
          }
          // lib.genAttrs restUnlocks (_: {
            after = [ "${firstUnlock}.service" ];
            requires = [ "${firstUnlock}.service" ];
            serviceConfig = {
              KeyringMode = "inherit";
              ExecCondition = lib.mkForce [ "" ];
              ExecStart = lib.mkForce [
                ""
                "${pkgs.coreutils}/bin/true"
              ];
            };
          })
          // {
            create-needed-for-boot-dirs = {
              serviceConfig.KeyringMode = "inherit";
              after = [
                "${firstUnlock}.service"
                "bcachefs-rollback.service"
              ];
            };
          };
      };
    };
}
