{ self, ... }:
{
  flake.modules."clan.service".nix-grpc-store =
    { clanLib, ... }:
    let
      port = 50051;
      caGenerator = "nix-grpc-store-ca";
      certGenerator = "nix-grpc-store";

      # one private CA for the whole clan; the key never leaves the vars store
      caVars = pkgs: {
        clan.core.vars.generators.${caGenerator} = {
          share = true;
          files."ca.crt".secret = false;
          files."ca.key" = {
            secret = true;
            deploy = false;
          };
          runtimeInputs = [ pkgs.openssl ];
          script = ''
            openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
              -days 3650 -subj "/CN=nixfiles nix-grpc-store" \
              -keyout "$out/ca.key" -out "$out/ca.crt"
          '';
        };
      };

      # one cert per machine, CN = machine name (the daemon's access rules
      # match on it) and SAN = the names clients dial, plus extraSans such as
      # the builder's lan ip. serverAuth and clientAuth, so the same cert
      # works in either role
      certVars =
        {
          lib,
          pkgs,
          machineName,
          domain,
          keyOwner,
          keyGroup ? keyOwner,
          keyMode ? "0400",
          extraSans ? [ ],
        }:
        let
          sans = [
            "DNS:${machineName}.${domain}"
            "DNS:${machineName}"
          ]
          ++ extraSans;
        in
        {
          clan.core.vars.generators.${certGenerator} = {
            dependencies = [ caGenerator ];
            # a changed san list regenerates the cert; unset keeps existing certs
            validation = lib.mkIf (extraSans != [ ]) { sans = lib.concatStringsSep "," sans; };
            files."cert.pem".secret = false;
            files."key.pem" = {
              secret = true;
              owner = keyOwner;
              group = keyGroup;
              mode = keyMode;
            };
            runtimeInputs = [ pkgs.openssl ];
            script = ''
              openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
                -subj "/CN=${machineName}" -keyout "$out/key.pem" -out csr.pem
              printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth,clientAuth\n' \
                "${lib.concatStringsSep "," sans}" > ext.cnf
              openssl x509 -req -in csr.pem -days 3650 \
                -CA "$in/${caGenerator}/ca.crt" -CAkey "$in/${caGenerator}/ca.key" \
                -set_serial "0x$(openssl rand -hex 16)" -extfile ext.cnf \
                -out "$out/cert.pem"
            '';
          };
        };
    in
    {
      manifest.name = "nix-grpc-store";
      manifest.description = "nix remote builds over grpc with mtls";
      manifest.readme = builtins.readFile ./README.md;
      manifest.categories = [ "Development" ];

      roles.builder = {
        description = "machine running nix-grpc-daemon for the clan's builds";

        interface =
          { lib, ... }:
          {
            options = {
              maxJobs = lib.mkOption {
                type = lib.types.ints.positive;
                default = 8;
                description = "parallel builds advertised to clients";
              };
              systems = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ "x86_64-linux" ];
                description = "systems advertised to clients";
              };
              speedFactor = lib.mkOption {
                type = lib.types.ints.positive;
                default = 10;
                description = "relative builder speed advertised to clients";
              };
              supportedFeatures = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [
                  "nixos-test"
                  "big-parallel"
                  "kvm"
                  "uid-range"
                  "recursive-nix"
                ];
                description = "features advertised to clients; uid-range and recursive-nix also enable the matching nix settings on the builder";
              };
              writeOnlyClients = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "clients held to the write role: signed imports and server-side builds, no remote-builder offload";
              };
            };
          };

        perInstance =
          {
            exports,
            roles,
            settings,
            ...
          }:
          {
            nixosModule =
              {
                config,
                lib,
                pkgs,
                ...
              }:
              let
                builderMachines = roles.builder.machines or { };
                clientMachines = lib.filter (m: !(builderMachines ? ${m})) (
                  lib.attrNames (roles.client.machines or { })
                );
                machineName = config.clan.core.settings.machine.name;
                # clients on the home lan dial this builder's lan ip
                lanClients = lib.filter (m: self.lanAddress m machineName != null) clientMachines;
                nbHost = self.netbirdHost clanLib exports machineName;
                vars = config.clan.core.vars.generators;
              in
              {
                imports = [
                  self.inputs.nix-grpc-store.nixosModules.server
                  (caVars pkgs)
                  (certVars {
                    inherit lib pkgs machineName;
                    domain = config.clan.core.settings.domain;
                    keyOwner = "nix-grpc-daemon";
                    extraSans =
                      lib.optional (lanClients != [ ]) "IP:${self.hosts.${machineName}.lan}"
                      ++ lib.optional (nbHost != null) "DNS:${nbHost}";
                  })
                ];

                services.nix-grpc-daemon = {
                  enable = true;
                  # lan clients dial the lan ip, non-lan clients prefer netbird, else yggdrasil
                  listen = "[::]:${toString port}";
                  tls = {
                    certFile = vars.${certGenerator}.files."cert.pem".path;
                    keyFile = vars.${certGenerator}.files."key.pem".path;
                    clientCaFile = vars.${caGenerator}.files."ca.crt".path;
                  };
                  # nix.buildMachines uploads unsigned client-built inputs,
                  # which only a trusted user may do; the access rules limit
                  # that to the clan's client certificates
                  trustClients = true;
                  accessRules = map (machine: {
                    cn = machine;
                    role = if lib.elem machine settings.writeOnlyClients then "write" else "trusted";
                  }) clientMachines;
                };

                # the devshell exports this as CLAN_IETS_BUILDER; the builder has
                # no access rule for itself and builds through its local daemon
                environment.etc."nix-grpc-store/iets-builder".text = "daemon";

                # ygg traffic is already limited to clan peers by the yggdrasil
                # service; on the lan only the lan clients get the port
                networking.firewall.interfaces.ygg.allowedTCPPorts = [ port ];
                networking.firewall.extraInputRules = lib.mkIf (lanClients != [ ]) ''
                  ip saddr { ${
                    lib.concatMapStringsSep ", " (m: self.hosts.${m}.lan) lanClients
                  } } tcp dport ${toString port} accept
                '';

                nix.settings = {
                  max-jobs = lib.mkDefault settings.maxJobs;
                  experimental-features = lib.mkAfter (
                    [
                      "auto-allocate-uids"
                      "cgroups"
                    ]
                    ++ lib.optional (lib.elem "recursive-nix" settings.supportedFeatures) "recursive-nix"
                  );
                  auto-allocate-uids = lib.mkDefault true;
                  # nixbot builds untrusted pull requests here; contain every
                  # build in a cgroup so its process tree dies atomically
                  use-cgroups = lib.mkDefault true;
                  system-features = lib.mkAfter (
                    lib.intersectLists [
                      "uid-range"
                      "recursive-nix"
                    ] settings.supportedFeatures
                  );
                };
              };
          };
      };

      roles.client = {
        description = "machine offloading nix builds to the grpc builder";

        perInstance =
          {
            exports,
            roles,
            machine,
            ...
          }:
          {
            nixosModule =
              {
                config,
                lib,
                pkgs,
                ...
              }:
              let
                builderMachines = roles.builder.machines or { };
                isBuilder = builderMachines ? ${machine.name};
                vars = config.clan.core.vars.generators;
                # the plugin looks for client.crt/client.key here by default
                certDir = "/run/nix-grpc-store";
                builderHost =
                  builderName:
                  lib.defaultTo (lib.defaultTo "${builderName}.${config.clan.core.settings.domain}" (
                    self.netbirdHost clanLib exports builderName
                  )) (self.lanAddress machine.name builderName);
              in
              {
                imports = [
                  self.inputs.nix-grpc-store.nixosModules.client
                ]
                ++ lib.optionals (!isBuilder) [
                  (caVars pkgs)
                  (certVars {
                    inherit lib pkgs;
                    machineName = machine.name;
                    domain = config.clan.core.settings.domain;
                    keyOwner = "root";
                    # wheel users run `iets build` against the builder with this identity
                    keyGroup = "wheel";
                    keyMode = "0440";
                  })
                ];

                config = lib.mkIf (!isBuilder) {
                  programs.nix-grpc-store.enable = true;
                  nix.distributedBuilds = lib.mkDefault true;

                  systemd.tmpfiles.rules = [
                    "d ${certDir} 0750 root wheel -"
                    "L+ ${certDir}/ca.crt - - - - ${vars.${caGenerator}.files."ca.crt".path}"
                    "L+ ${certDir}/client.crt - - - - ${vars.${certGenerator}.files."cert.pem".path}"
                    "L+ ${certDir}/client.key - - - - ${vars.${certGenerator}.files."key.pem".path}"
                  ];

                  # the devshell exports this as CLAN_IETS_BUILDER; iets needs only the write role
                  environment.etc."nix-grpc-store/iets-builder" = lib.mkIf (builderMachines != { }) {
                    text = "grpc://${builderHost (lib.head (lib.attrNames builderMachines))}:${toString port}?ca-cert=${certDir}/ca.crt&client-cert=${certDir}/client.crt&client-key=${certDir}/client.key";
                  };

                  # nix.buildMachines needs the trusted role
                  nix.buildMachines = lib.mapAttrsToList (
                    builderName: builder:
                    let
                      inherit (builder) settings;
                    in
                    {
                      hostName = "grpc://${builderHost builderName}:${toString port}?ca-cert=${
                        vars.${caGenerator}.files."ca.crt".path
                      }";
                      protocol = null;
                      inherit (settings)
                        systems
                        maxJobs
                        speedFactor
                        supportedFeatures
                        ;
                    }
                  ) (lib.filterAttrs (_: b: !lib.elem machine.name b.settings.writeOnlyClients) builderMachines);
                };
              };
          };
      };
    };
}
