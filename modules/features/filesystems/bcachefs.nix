{
  nixfiles.features.bcachefs = {
    optionPaths.nixos = [ "local.bcachefs" ];

    nixos =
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

        parseTags =
          device:
          if lib.hasPrefix "LABEL=" device then
            "/dev/disk/by-label/" + lib.removePrefix "LABEL=" device
          else if lib.hasPrefix "UUID=" device then
            "/dev/disk/by-uuid/" + lib.removePrefix "UUID=" device
          else if lib.hasPrefix "PARTLABEL=" device then
            "/dev/disk/by-partlabel/" + lib.removePrefix "PARTLABEL=" device
          else if lib.hasPrefix "PARTUUID=" device then
            "/dev/disk/by-partuuid/" + lib.removePrefix "PARTUUID=" device
          else if lib.hasPrefix "ID=" device then
            "/dev/disk/by-id/" + lib.removePrefix "ID=" device
          else
            device;

        entries = lib.mapAttrsToList (mp: fs: {
          mountPoint = mp;
          escapedMountPoint = utils.escapeSystemdPath mp;
          serviceName = "unlock-bcachefs-${utils.escapeSystemdPath mp}";
          rawDevice = firstDevice fs;
          device = parseTags (firstDevice fs);
        }) bcachefsBootFs;

        groups = lib.attrValues (lib.groupBy (e: e.rawDevice) entries);

        sortedProviders = lib.sort (a: b: a.priority < b.priority) config.local.bcachefs.unlockProviders;
        providerWants = lib.unique (lib.concatMap (p: p.wants) sortedProviders);
        providerAfter = lib.unique (lib.concatMap (p: p.after) sortedProviders);

        mkUnlockScript =
          entry:
          let
            unlockCmd = ''${config.boot.bcachefs.package}/bin/bcachefs unlock "${entry.device}"'';
            providerScripts = map (
              p:
              p.mkScript {
                inherit (entry) mountPoint device escapedMountPoint;
                inherit unlockCmd;
              }
            ) sortedProviders;
          in
          ''
            set -eu
            ${lib.concatStringsSep "\n" providerScripts}
            ${config.boot.initrd.systemd.package}/bin/systemd-ask-password --timeout=0 "enter passphrase for ${entry.mountPoint}" | exec ${unlockCmd}
          '';

        mkGroup =
          group:
          let
            sorted = lib.sort (a: b: a.serviceName < b.serviceName) group;
            firstEntry = lib.head sorted;
            first = firstEntry.serviceName;
            rest = map (e: e.serviceName) (lib.tail sorted);
          in
          {
            inherit first;
            services = {
              # first service unlocks and links key to session keyring; rest are no-ops waiting on it
              ${first} = {
                wants = lib.mkIf (providerWants != [ ]) providerWants;
                after = lib.mkIf (providerAfter != [ ]) providerAfter;
                script = lib.mkIf (sortedProviders != [ ]) (lib.mkForce (mkUnlockScript firstEntry));
                serviceConfig = {
                  KeyringMode = "inherit";
                  ExecStartPost = "${pkgs.keyutils}/bin/keyctl link @u @s";
                };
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
        options.local.bcachefs.unlockProviders = lib.mkOption {
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                name = lib.mkOption {
                  type = lib.types.str;
                  description = "Identifier for this bcachefs initrd unlock provider.";
                };
                priority = lib.mkOption {
                  type = lib.types.int;
                  default = 50;
                  description = "Execution order; lower numbers run first.";
                };
                wants = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Systemd units wanted by the first unlock service.";
                };
                after = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Systemd units ordered before the first unlock service.";
                };
                mkScript = lib.mkOption {
                  type = lib.types.functionTo lib.types.str;
                  description = "Function taking { mountPoint, device, escapedMountPoint, unlockCmd } and returning a shell fragment that exits 0 on success.";
                };
              };
            }
          );
          default = [ ];
          description = "Ordered initrd unlock providers tried before falling back to an interactive passphrase prompt.";
        };

        config = {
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
      };
  };
}
