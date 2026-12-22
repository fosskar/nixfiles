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

      firstDevice = fs: lib.head (lib.splitString ":" fs.device);

      entries = lib.mapAttrsToList (mp: fs: {
        mountPoint = mp;
        serviceName = "unlock-bcachefs-${utils.escapeSystemdPath mp}";
        device = firstDevice fs;
      }) bcachefsBootFs;

      groups = lib.attrValues (lib.groupBy (e: e.device) entries);

      mkGroup =
        group:
        let
          sorted = lib.sort (a: b: a.serviceName < b.serviceName) group;
          first = (lib.head sorted).serviceName;
          rest = map (e: e.serviceName) (lib.tail sorted);
        in
        {
          inherit first;
          services = {
            # first service unlocks and links key to session keyring; rest are no-ops waiting on it
            ${first}.serviceConfig = {
              KeyringMode = "inherit";
              ExecStartPost = "${pkgs.keyutils}/bin/keyctl link @u @s";
            };
          }
          // lib.genAttrs rest (_: {
            after = [ "${first}.service" ];
            requires = [ "${first}.service" ];
            serviceConfig = {
              KeyringMode = "inherit";
              ExecCondition = lib.mkForce [ "" ];
              ExecStart = lib.mkForce [
                ""
                "${pkgs.coreutils}/bin/true"
              ];
            };
          });
        };

      builtGroups = map mkGroup groups;
      firstUnlocks = map (g: "${g.first}.service") builtGroups;
      groupServices = lib.foldl' (acc: g: acc // g.services) { } builtGroups;
    in
    {
      boot.supportedFilesystems = [ "bcachefs" ];
      environment.systemPackages = [ pkgs.bcachefs-tools ];
      boot.initrd.systemd = lib.mkIf (entries != [ ]) {
        initrdBin = [ pkgs.keyutils ];

        services = groupServices // {
          create-needed-for-boot-dirs = {
            serviceConfig.KeyringMode = "inherit";
            after = firstUnlocks ++ [ "bcachefs-rollback.service" ];
          };
        };
      };
    };
}
