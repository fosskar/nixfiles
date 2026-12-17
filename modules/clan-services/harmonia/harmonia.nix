{ nixfiles, ... }:
{
  flake.clan.modules.harmonia =
    { clanLib, lib, ... }:
    let
      generatorName = instanceName: "harmonia-${instanceName}";
    in
    {
      manifest.name = "harmonia";
      manifest.description = "serve local nix store as binary cache";
      manifest.readme = builtins.readFile ./README.md;
      manifest.categories = [ "Development" ];
      manifest.constraints.roles.server.minMachines = 1;

      roles.server = {
        description = "harmonia binary cache server";

        interface.options = {
          port = lib.mkOption {
            type = lib.types.port;
            default = 5000;
            description = "harmonia listen port";
          };
        };

        perInstance =
          {
            settings,
            instanceName,
            machine,
            ...
          }:
          {
            nixosModule =
              {
                config,
                pkgs,
                ...
              }:
              {
                # one key per server: a leaked key only compromises that server's cache
                clan.core.vars.generators.${generatorName instanceName} = {
                  files.sign-key.secret = true;
                  files.pub-key.secret = false;
                  runtimeInputs = [ pkgs.nix ];
                  script = ''
                    nix-store --generate-binary-cache-key ${instanceName}-${machine.name}-1 \
                      $out/sign-key \
                      $out/pub-key
                  '';
                };

                services.harmonia.cache = {
                  enable = true;
                  settings.bind = "[::]:${toString settings.port}";
                  signKeyPaths = [
                    config.clan.core.vars.generators.${generatorName instanceName}.files.sign-key.path
                  ];
                };

                nix.settings.extra-allowed-users = [ "harmonia" ];
                networking.firewall.allowedTCPPorts = [ settings.port ];
              };
          };
      };

      roles.client = {
        description = "machine using harmonia cache";

        perInstance =
          {
            exports,
            instanceName,
            roles,
            ...
          }:
          {
            nixosModule =
              {
                config,
                lib,
                ...
              }:
              let
                serverMachines = roles.server.machines or { };
              in
              {
                nix.settings = lib.mkIf (!(serverMachines ? ${config.networking.hostName})) {
                  substituters =
                    let
                      inherit (config.clan.core.settings) domain;
                      dotDomain = if domain != null then ".${domain}" else "";
                    in
                    lib.mapAttrsToList (
                      machineName: srv:
                      let
                        host = lib.defaultTo (lib.defaultTo "${machineName}${dotDomain}" (
                          nixfiles.netbirdHost clanLib exports machineName
                        )) (nixfiles.lanAddress config.networking.hostName machineName);
                      in
                      "http://${host}:${toString srv.settings.port}?priority=3"
                    ) serverMachines;

                  trusted-public-keys = map (
                    machine:
                    lib.trim (
                      clanLib.getPublicValue {
                        flake = config.clan.core.settings.directory;
                        inherit machine;
                        generator = generatorName instanceName;
                        file = "pub-key";
                      }
                    )
                  ) (lib.attrNames serverMachines);
                };
              };
          };
      };
    };
}
