{ inputs, nixfiles, ... }:
{
  nixfiles.exports.grafana = [
    {
      dashboards = [
        {
          name = "niks3";
          folder = "Nix";
          options.path = inputs.niks3.dashboards.niks3;
        }
      ];
    }
  ];

  flake.clan.modules.niks3 =
    { clanLib, lib, ... }:
    let
      inherit (lib) attrNames flip;

      niks3Vars = pkgs: {
        clan.core.vars.generators."niks3" = {
          share = true;
          files.sign-key.secret = true;
          files.sign-key.deploy = false;
          files.pub-key.secret = false;
          script = ''
            ${pkgs.nix}/bin/nix-store --generate-binary-cache-key niks3.${nixfiles.domains.public}-1 \
              $out/sign-key \
              $out/pub-key
          '';
        };
      };
    in
    {
      manifest.name = "niks3";
      manifest.description = "self-hosted nix binary cache via niks3 backed by garage s3";
      manifest.readme = builtins.readFile ./README.md;
      manifest.categories = [ "Development" ];
      manifest.constraints.roles.server.minMachines = 1;

      roles.server = {
        description = "niks3 server backed by the local garage s3 node";

        perInstance = _: {
          nixosModule =
            {
              config,
              pkgs,
              lib,
              ...
            }:
            let
              niks3Pkgs = inputs.niks3.packages.${pkgs.stdenv.hostPlatform.system};
              # provisioned by garage clan-service (key in garage-buckets)
              bucketName = "niks3-cache";
              niks3Port = 5751;
              garageS3Port = 3900;
              varsGarage = config.clan.core.vars.generators."niks3-garage";
              varsKeys = config.clan.core.vars.generators."niks3-private";
            in
            {
              imports = [
                (niks3Vars pkgs)
                inputs.niks3.nixosModules.niks3
                inputs.niks3.nixosModules.niks3-auto-upload
              ];

              clan.core.vars.generators."niks3-private" = {
                dependencies = [ "niks3" ];
                files.sign-key.secret = true;
                files.sign-key.owner = "niks3";
                files.sign-key.group = "niks3";
                script = "cp $in/niks3/sign-key $out/sign-key";
              };

              clan.core.vars.generators."niks3-garage" = {
                files.api-token.secret = true;
                files.api-token.owner = "niks3";
                files.api-token.group = "niks3";
                runtimeInputs = [ pkgs.openssl ];
                script = ''
                  openssl rand -hex 32 > "$out/api-token"
                '';
              };

              services.niks3 = {
                enable = true;
                httpAddr = "0.0.0.0:${toString niks3Port}";

                # keep S3 DeleteObjects batches well under minio-go's 10m ResponseHeaderTimeout on Garage RF2
                serverPackage = niks3Pkgs.niks3-server.overrideAttrs (old: {
                  postPatch = (old.postPatch or "") + ''
                    substituteInPlace server/objects_model.go \
                      --replace-fail 'DeletionBatchSize = 1000' 'DeletionBatchSize = 200'
                  '';
                });

                database.createLocally = false;
                database.connectionString = "postgres:///niks3?host=/run/postgresql";

                s3 = {
                  endpoint = "127.0.0.1:${toString garageS3Port}";
                  bucket = bucketName;
                  region = config.networking.hostName;
                  useSSL = false;
                  accessKeyFile = "/run/credentials/niks3.service/s3-access-key";
                  secretKeyFile = "/run/credentials/niks3.service/s3-secret-key";
                };

                apiTokenFile = varsGarage.files.api-token.path;
                signKeyFiles = [ varsKeys.files.sign-key.path ];

                readProxy.enable = true;

                # niks3 uploads a generated index.html landing page to the bucket
                cacheUrl = "https://niks3.${nixfiles.domains.public}";

                gc.enable = true;
                gc.olderThan = "336h";
              };

              # pass root-owned garage-buckets creds to niks3 via LoadCredential
              systemd.services.niks3 = {
                after = [
                  "garage.service"
                  "postgresql.service"
                ];
                serviceConfig.LoadCredential = [
                  "s3-access-key:${
                    config.clan.core.vars.generators.garage-buckets.files."${bucketName}_access_key_id".path
                  }"
                  "s3-secret-key:${
                    config.clan.core.vars.generators.garage-buckets.files."${bucketName}_secret_access_key".path
                  }"
                ];
              };

              clan.core.postgresql.enable = true;
              clan.core.postgresql.databases.niks3 = {
                create.enable = true;
                create.options.OWNER = "niks3";
                restore.stopOnRestore = [ "niks3.service" ];
              };
              clan.core.postgresql.users.niks3 = { };

              services.niks3-auto-upload = {
                enable = true;
                package = niks3Pkgs.niks3-hook;
                serverUrl = "http://127.0.0.1:${toString niks3Port}";
                authTokenFile = varsGarage.files.api-token.path;
              };
              # the hook daemon registers gc roots through nix-daemon as its DynamicUser
              nix.settings.extra-allowed-users = [ "niks3-auto-upload" ];

              services.telegraf.extraConfig.inputs.prometheus = lib.mkIf config.services.telegraf.enable [
                {
                  urls = [ "http://127.0.0.1:${toString niks3Port}/metrics" ];
                  metric_version = 2;
                  fieldinclude = [ "niks3_*" ];
                }
              ];

              networking.firewall.allowedTCPPorts = [ niks3Port ];
            };
        };
      };

      roles.client = {
        description = "machine using niks3 cache as substituter";

        perInstance =
          {
            exports,
            roles,
            ...
          }:
          {
            nixosModule =
              {
                config,
                pkgs,
                ...
              }:
              let
                serverMachines = roles.server.machines or { };
              in
              {
                imports = [ (niks3Vars pkgs) ];

                # Include the server itself: Garage S3 retains paths after local /nix/store GC.
                nix.settings = {
                  substituters =
                    let
                      inherit (config.clan.core.settings) domain;
                      dotDomain = if domain != null then ".${domain}" else "";
                    in
                    # s3 web routes by Host and rejects IP aliases, so lan clients use <machine>.lan
                    flip map (attrNames serverMachines) (
                      machineName:
                      let
                        nbHost = nixfiles.netbirdHost clanLib exports machineName;
                        host =
                          if nixfiles.lanAddress config.networking.hostName machineName != null then
                            "${machineName}.lan"
                          else if nbHost != null then
                            nbHost
                          else
                            "${machineName}${dotDomain}";
                      in
                      "http://${host}:3902?priority=1"
                    );

                  trusted-public-keys = [
                    config.clan.core.vars.generators."niks3".files.pub-key.value
                    # pre-rotation key; narinfos already in the bucket are still signed with it
                    "niks3-1:d6Qcrq5PlBta7X/blWvZp2mh5SKgGFbQftZudUknfUE="
                  ];
                };
              };
          };
      };
    };
}
