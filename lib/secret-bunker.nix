{
  config,
  inputs,
  lib,
  self,
  ...
}:
let
  inherit (config.nixfiles) lanAddress;
  placeholderId = "0000000000000000000000000000000000000000000000000000000000000000";
  metaPath = self + "/vars/secret-bunker.json";
  meta =
    if builtins.pathExists metaPath then
      lib.importJSON metaPath
    else
      {
        id = placeholderId;
        adminId = placeholderId;
        backupPubkey = "";
      };

  hasInvalidPart = s: s == "" || lib.hasInfix "@" s || lib.hasInfix "/" s || lib.hasInfix ":" s;

  settingsExtension =
    { config, lib, ... }:
    {
      options = {
        secretStore = lib.mkOption {
          type = lib.types.enum [ "secret-bunker" ];
        };

        secret-bunker = {
          host = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Clan machine that hosts the authoritative secret-bunker-iroh server.";
          };
          port = lib.mkOption {
            type = lib.types.port;
            default = 4433;
            description = "UDP port for secret-bunker-iroh.";
          };
          adminName = lib.mkOption {
            type = lib.types.str;
            default = "admin";
            description = "Service-admin identity name registered on initialization.";
          };
          adminMachines = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            example = {
              desktop = "simon";
              laptop = "simon";
            };
            description = "Machines that automatically get a local service-admin client.key for the given Linux user.";
          };
          secretLocation = lib.mkOption {
            type = lib.types.str;
            default = "/var/lib/bunker-creds";
            description = "Target path where clan uploads bunker-creds bootstrap files.";
          };
        };
      };

      config = {
        stores.secret-bunker.pythonModule = "clan_bunker_vars";

        fileModule =
          file:
          lib.mkIf (config.secretStore == "secret-bunker" && file.config.secret) {
            path =
              if file.config.neededFor == "users" then
                # userborn reads password hashes before bunker-creds starts; keep them on disk
                "/var/lib/bunker-creds/users/${file.config.rel_dir}/${file.config.name}"
              else if file.config.neededFor == "services" then
                "/run/bunker-files/${file.config.rel_dir}/${file.config.name}"
              else if file.config.neededFor == "partitioning" then
                "/run/partitioning-secrets/${file.config.rel_dir}/${file.config.name}"
              else
                throw "secret-bunker vars store does not support neededFor = '${file.config.neededFor}' on ${file.config.rel_dir}/${file.config.name}";
          };
      };
    };

  nixosBackendModule =
    {
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    let
      varsSettings = config.clan.core.vars.settings;
      bCfg = varsSettings.secret-bunker;
      active = varsSettings.secretStore == "secret-bunker";
      hostName = config.networking.hostName;
      isBunkerServer = active && (bCfg.host == hostName);
      # Inactive `optionPaths` stubs `options.preservation` with a single sink option (`lib.isOption == true`).
      hasPreservation =
        (options ? preservation) && !(lib.isOption options.preservation) && config.preservation.enable;

      directLanIp =
        if bCfg.host == null then
          null
        else if hostName == bCfg.host then
          "127.0.0.1"
        else
          lanAddress hostName bCfg.host;

      bunkerAddrs = lib.optional (directLanIp != null) "${directLanIp}:${toString bCfg.port}";

      deployedSecretFiles = lib.concatLists (
        lib.mapAttrsToList (
          genName: gen:
          lib.concatLists (
            lib.mapAttrsToList (
              fileName: file:
              lib.optional
                (file.secret && file.deploy && (file.neededFor == "users" || file.neededFor == "services"))
                {
                  inherit genName fileName;
                  inherit (gen) share;
                  inherit (file)
                    path
                    rel_dir
                    owner
                    group
                    mode
                    neededFor
                    restartUnits
                    ;
                  # Short slug keeps systemd's abstract AF_UNIX peer name under Linux's 108-byte sun_path limit.
                  slug = builtins.substring 0 10 (builtins.hashString "sha256" "${file.rel_dir}/${fileName}");
                  bunkerGroup = if gen.share then "clan-shared-${genName}--${fileName}" else "clan-host-${hostName}";
                  credentialName = if gen.share then "value" else "${genName}--${fileName}";
                }
            ) gen.files
          )
        ) config.clan.core.vars.generators
      );

      invalidSecretFiles = lib.filter (
        f:
        hasInvalidPart f.genName
        || hasInvalidPart f.fileName
        || hasInvalidPart hostName
        || (builtins.stringLength f.bunkerGroup > 255)
        || (
          1
          + 16
          + 6
          + builtins.stringLength "bunker-file-${f.slug}.service"
          + 1
          + builtins.stringLength f.credentialName > 107
        )
      ) deployedSecretFiles;

      nonRootUserSecrets = lib.filter (
        f: f.neededFor == "users" && (f.owner != "root" || f.group != "root")
      ) deployedSecretFiles;
    in
    {
      imports = [
        inputs.secret-bunker-iroh.nixosModules.bunker
        inputs.secret-bunker-iroh.nixosModules.bunker-creds
      ];

      config = lib.mkMerge [
        {
          clan.core.vars.settings.secret-bunker.secretLocation = lib.mkDefault (
            if hasPreservation then "/persist/var/lib/bunker-creds" else "/var/lib/bunker-creds"
          );
        }
        (lib.mkIf active (
          lib.mkMerge [
            {
              warnings =
                lib.optional (meta.id == placeholderId)
                  "vars/secret-bunker.json is missing; run 'clan machines update ${toString bCfg.host}' to initialize.";

              assertions = [
                {
                  assertion = bCfg.host != null;
                  message = "clan.vars.settings.secret-bunker.host must be set when secretStore = \"secret-bunker\".";
                }
                {
                  assertion =
                    !lib.any (
                      gen: lib.any (f: f.secret && f.deploy && f.neededFor == "activation") (lib.attrValues gen.files)
                    ) (lib.attrValues config.clan.core.vars.generators);
                  message = "secret-bunker vars store does not support neededFor = \"activation\"; use \"users\" or \"services\".";
                }
                {
                  assertion = invalidSecretFiles == [ ];
                  message = "secret-bunker vars names cannot contain '@', '/', or ':' and credential IDs must be <= 255 bytes.";
                }
                {
                  assertion = nonRootUserSecrets == [ ];
                  message = "secret-bunker neededFor = \"users\" files live under 0700 /var/lib/bunker-creds and must be owned by root:root.";
                }
              ];

              services.bunker-creds = {
                enable = deployedSecretFiles != [ ];
                bunker = meta.id;
                addr = bunkerAddrs;
                units = lib.listToAttrs (
                  map (
                    f:
                    lib.nameValuePair "bunker-file-${f.slug}" {
                      group = f.bunkerGroup;
                    }
                  ) deployedSecretFiles
                );
                files = lib.listToAttrs (
                  map (
                    f:
                    lib.nameValuePair f.slug {
                      inherit (f)
                        path
                        owner
                        group
                        mode
                        ;
                      credentials = [ f.credentialName ];
                      # Avoid sysinit/basic.target cycle: userborn reads "users" secrets in early boot.
                      restartUnits =
                        if f.neededFor == "users" then [ ] else map (lib.removeSuffix ".service") f.restartUnits;
                    }
                  ) deployedSecretFiles
                );
              };
            }
            (lib.mkIf (bCfg.adminMachines ? ${hostName}) (
              let
                tuiPkg = inputs.secret-bunker-iroh.packages.${pkgs.stdenv.hostPlatform.system}.secret-bunker-tui;
                tuiWrapped =
                  if meta.id == placeholderId then
                    tuiPkg
                  else
                    pkgs.writeShellScriptBin "secret-bunker-tui" ''
                      has_server=0
                      has_addr=0
                      for arg in "$@"; do
                        case "$arg" in
                          --server|--server=*) has_server=1 ;;
                          --server-addr|--server-addr=*) has_addr=1 ;;
                          -h|--help|-V|--version) exec ${lib.getExe tuiPkg} "$@" ;;
                        esac
                      done
                      extra=()
                      [ "$has_server" -eq 0 ] && extra+=(--server ${lib.escapeShellArg meta.id})
                      ${lib.concatMapStringsSep "\n" (
                        addr: ''[ "$has_addr" -eq 0 ] && extra+=(--server-addr ${lib.escapeShellArg addr})''
                      ) bunkerAddrs}
                      exec ${lib.getExe tuiPkg} "''${extra[@]}" "$@"
                    '';
              in
              {
                environment.systemPackages = [
                  inputs.secret-bunker-iroh.packages.${pkgs.stdenv.hostPlatform.system}.secret-bunker-iroh
                  tuiWrapped
                ];
              }
            ))
            (lib.mkIf isBunkerServer {
              services.bunker = {
                enable = true;
                inherit (bCfg) port;
                openFirewall = true;
                endpointKeyFile = "/var/lib/bunker-creds/server.key";
                init =
                  if meta.id != placeholderId then
                    {
                      inherit (meta) adminId backupPubkey;
                      inherit (bCfg) adminName;
                    }
                  else
                    null;
              };

              # Snapshot only the encrypted DB (not operational.key) to avoid WAL tearing and key exposure.
              clan.core.state.secret-bunker = {
                folders = [ "/var/backup/secret-bunker" ];
                preBackupScript = ''
                  export PATH=${
                    lib.makeBinPath [
                      pkgs.coreutils
                      pkgs.sqlite
                    ]
                  }
                  install -d -m 0700 /var/backup/secret-bunker
                  rm -f /var/backup/secret-bunker/bunker.sqlite.tmp
                  if [ -f /var/lib/private/secret-bunker/bunker.sqlite ]; then
                    sqlite3 -cmd ".timeout 5000" /var/lib/private/secret-bunker/bunker.sqlite \
                      "VACUUM INTO '/var/backup/secret-bunker/bunker.sqlite.tmp'"
                    chmod 0600 /var/backup/secret-bunker/bunker.sqlite.tmp
                    mv /var/backup/secret-bunker/bunker.sqlite.tmp /var/backup/secret-bunker/bunker.sqlite
                  fi
                '';
              };
            })
          ]
        ))
      ];
    };
in
{
  flake.clan.vars.settings = settingsExtension;

  flake.clan.outputs.moduleForMachine = lib.mapAttrs (
    _name: _v:
    { _class, ... }:
    {
      imports = lib.optional (_class == "nixos") nixosBackendModule;
    }
  ) config.flake.clan.clanInternals.inventoryClass.machines;

  perSystem =
    {
      inputs',
      pkgs,
      self',
      ...
    }:
    let
      clanCli = inputs'.clan-core.packages.clan-cli;
    in
    {
      checks.clan-bunker-vars-tests = pkgs.runCommand "clan-bunker-vars-tests" { } ''
        export PATH="${
          lib.makeBinPath [
            inputs'.secret-bunker-iroh.packages.secret-bunker-iroh
          ]
        }:$PATH"
        PYTHONPATH="${clanCli}/${clanCli.pythonRuntime.sitePackages}:${self'.packages.clan-bunker-vars}/lib/clan-bunker-vars" \
          ${clanCli.pythonRuntime}/bin/python3 -m unittest discover \
          -s "${self'.packages.clan-bunker-vars}/share/clan-bunker-vars/tests" -v
        touch $out
      '';
    };
}
