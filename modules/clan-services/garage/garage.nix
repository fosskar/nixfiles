_: {
  flake.clan.modules.garage =
    _:
    let
      rpcPort = 3901;
      s3Port = 3900;
      webPort = 3902;
      adminPort = 3903;
    in
    {
      manifest.name = "garage";
      manifest.description = "S3-compatible object store, clustered with replication and an optional web ui";
      manifest.categories = [ "System" ];
      manifest.readme = builtins.readFile ./README.md;

      roles.node = {
        description = "garage storage node; joins the cluster and stores data";

        interface =
          { lib, ... }:
          {
            options = {
              zone = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "garage layout zone; defaults to the machine name. use a distinct zone per physical node so replicas spread across nodes.";
              };
              capacity = lib.mkOption {
                type = lib.types.str;
                description = "advertised storage capacity for this node, e.g. \"250G\". per-node; nodes may differ.";
              };
              dataPath = lib.mkOption {
                type = lib.types.str;
                default = "/var/lib/garage/data";
                description = "filesystem path for this node's garage data blocks.";
              };
              metaPath = lib.mkOption {
                type = lib.types.str;
                default = "/var/lib/garage/meta";
                description = "filesystem path for this node's garage metadata database.";
              };
              rpcAddr = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = ''
                  address other nodes use to reach this node's rpc port. defaults to
                  the clan yggdrasil name `<machine>.s` (resolved via /etc/hosts on
                  every machine), so it normally needs no value. override with a LAN
                  IP if you prefer raw-LAN rpc over the overlay.
                '';
              };
              ui.enable = lib.mkEnableOption "the garage-ui web interface on this node";
              buckets = lib.mkOption {
                type = lib.types.attrsOf (
                  lib.types.submodule {
                    options = {
                      website = lib.mkEnableOption "anonymous reads for this bucket via the s3 web endpoint (:3902)";
                      owner = lib.mkEnableOption "owner permission for the bucket key, needed for bucket configuration such as cors rules over the s3 api";
                      aliases = lib.mkOption {
                        type = lib.types.listOf lib.types.str;
                        default = [ ];
                        description = "extra global aliases, e.g. Host names the web endpoint routes to this bucket.";
                      };
                    };
                  }
                );
                default = { };
                description = ''
                  cluster-wide s3 buckets to create automatically, each with its own
                  pre-generated read+write key in the shared `garage-buckets` vars
                  generator. must be identical on every node (asserted); set at role
                  level (roles.node.settings.buckets).
                '';
              };
            };
          };

        perInstance =
          { settings, roles, ... }:
          {
            nixosModule =
              {
                config,
                pkgs,
                lib,
                ...
              }:
              let
                nodeNames = lib.attrNames roles.node.machines;
                bootstrapNode = lib.head (lib.sort (a: b: a < b) nodeNames);
                # garage requires replication_factor <= node count.
                replicationFactor = lib.min 3 (lib.length nodeNames);

                inherit ((nodeSettings bootstrapNode)) buckets;
                bucketNames = lib.attrNames buckets;

                nodeKeyGen = config.clan.core.vars.generators.garage-node;
                nodeId = name: lib.removeSuffix "\n" nodeKeyGen.files."node_id_${name}".value;
                nodeIdShort = name: builtins.substring 0 16 (nodeId name);

                nodeSettings = name: roles.node.machines.${name}.settings;
                zoneOf =
                  name:
                  let
                    z = (nodeSettings name).zone;
                  in
                  if z != null then z else name;
                rpcAddrOf =
                  name:
                  let
                    s = (nodeSettings name).rpcAddr;
                  in
                  if s != null then s else "${name}.${config.clan.core.settings.domain}";
                bootstrapPeers = map (name: "${nodeId name}@${rpcAddrOf name}:${toString rpcPort}") nodeNames;
                peerLanIps = lib.filter (addr: builtins.match "[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+" addr != null) (
                  map rpcAddrOf (lib.remove hostName nodeNames)
                );

                metadataDir = config.services.garage.settings.metadata_dir;
                hostName = config.networking.hostName;

                # boot-time tmpfiles can't resolve DynamicUser; run as root (+) once allocated
                placeNodeKey = pkgs.writeShellScript "garage-place-node-key" ''
                  set -euo pipefail
                  # refuse symlinks so root's install can't be steered to chown arbitrary targets
                  for d in ${metadataDir} ${settings.dataPath}; do
                    if [ -L "$d" ]; then
                      echo "garage-place-node-key: $d is a symlink, refusing" >&2
                      exit 1
                    fi
                  done
                  install -d -m 0700 -o garage -g garage ${metadataDir} ${settings.dataPath}
                  ${lib.optionalString (settings.metaPath != "/var/lib/garage/meta") ''
                    # paths outside StateDirectory=garage are not idmapped to DynamicUser 65534
                    chown -Rh garage:garage ${metadataDir}
                  ''}
                  install -m 0600 -o garage -g garage \
                    ${config.clan.core.vars.generators.garage-node-key.files.node_key.path} ${metadataDir}/node_key
                  install -m 0644 -o garage -g garage \
                    ${nodeKeyGen.files."node_key_${hostName}_pub".path} ${metadataDir}/node_key.pub
                '';

                assignCmds = lib.concatMapStringsSep "\n" (
                  name:
                  "garage layout assign -z ${lib.escapeShellArg (zoneOf name)} "
                  + "-c ${lib.escapeShellArg (nodeSettings name).capacity} ${nodeIdShort name}"
                ) nodeNames;

                # only peers before "FAILED NODES" count; capture output first to avoid cli SIGPIPE core dump
                waitForHealthyPeers = lib.concatMapStringsSep "\n" (name: ''
                  healthy=""
                  for _ in $(seq 1 60); do
                    if status=$(garage status 2>/dev/null) \
                      && printf '%s\n' "$status" | sed '/FAILED NODES/q' | grep -q ${nodeIdShort name}; then
                      healthy=1
                      break
                    fi
                    sleep 2
                  done
                  if [ -z "$healthy" ]; then
                    echo "peer ${name} not healthy after 120s; not applying staged layout" >&2
                    exit 1
                  fi
                '') nodeNames;
              in
              {
                imports = [ ./_ui.nix ];

                assertions = [
                  {
                    assertion = lib.all (n: (nodeSettings n).buckets == buckets) nodeNames;
                    message = "garage: buckets must be identical on every node; set them at role level (roles.node.settings.buckets).";
                  }
                ];

                services.garage-ui = {
                  enable = settings.ui.enable;
                  adminTokenFile = config.clan.core.vars.generators.garage.files.admin_token.path;
                };

                services.garage = {
                  enable = true;
                  package = pkgs.garage_2;
                  # info logs every s3 request, including presigned url signatures
                  logLevel = "warn";
                  settings = {
                    metadata_dir = settings.metaPath;
                    data_dir = lib.mkDefault [
                      {
                        path = settings.dataPath;
                        inherit (settings) capacity;
                      }
                    ];
                    replication_factor = replicationFactor;
                    rpc_bind_addr = "[::]:${toString rpcPort}";
                    rpc_public_addr = "${rpcAddrOf hostName}:${toString rpcPort}";
                    bootstrap_peers = bootstrapPeers;
                    s3_api = {
                      s3_region = lib.mkDefault config.networking.hostName;
                      api_bind_addr = "[::]:${toString s3Port}";
                    };
                    s3_web = {
                      bind_addr = "[::]:${toString webPort}";
                      root_domain = "";
                      index = "index.html";
                    };
                    admin.api_bind_addr = "127.0.0.1:${toString adminPort}";
                  };
                };

                networking.firewall = {
                  allowedTCPPorts = [
                    s3Port
                    webPort
                  ];
                  interfaces.ygg.allowedTCPPorts = [ rpcPort ];
                  extraInputRules = lib.mkIf (peerLanIps != [ ]) ''
                    ip saddr { ${lib.concatStringsSep ", " peerLanIps} } tcp dport ${toString rpcPort} accept
                  '';
                };

                systemd.services.garage = {
                  # wait for backing mounts so garage never initializes on the wrong fs
                  unitConfig.RequiresMountsFor = [
                    settings.dataPath
                    settings.metaPath
                  ];
                  # tighten beyond upstream's minimal sandbox
                  serviceConfig = {
                    ReadWritePaths = lib.optional (settings.metaPath != "/var/lib/garage/meta") settings.metaPath;
                    CapabilityBoundingSet = "";
                    LockPersonality = true;
                    MemoryDenyWriteExecute = true;
                    PrivateDevices = true;
                    ProtectClock = true;
                    ProtectControlGroups = true;
                    ProtectHostname = true;
                    ProtectKernelLogs = true;
                    ProtectKernelModules = true;
                    ProtectKernelTunables = true;
                    ProtectProc = "invisible";
                    RestrictAddressFamilies = [
                      "AF_UNIX"
                      "AF_INET"
                      "AF_INET6"
                    ];
                    RestrictNamespaces = true;
                    RestrictRealtime = true;
                    RestrictSUIDSGID = true;
                    SystemCallArchitectures = "native";
                    SystemCallFilter = [
                      "@system-service"
                      "~@privileged"
                    ];
                    UMask = "0077";
                    ExecStartPre = [ "+${placeNodeKey}" ];
                    LoadCredential = [
                      "rpc_secret_path:${config.clan.core.vars.generators.garage-shared.files.rpc_secret.path}"
                      "admin_token_path:${config.clan.core.vars.generators.garage.files.admin_token.path}"
                      "metrics_token_path:${config.clan.core.vars.generators.garage.files.metrics_token.path}"
                    ];
                    Environment = [
                      "GARAGE_ALLOW_WORLD_READABLE_SECRETS=true"
                      "GARAGE_RPC_SECRET_FILE=%d/rpc_secret_path"
                      "GARAGE_ADMIN_TOKEN_FILE=%d/admin_token_path"
                      "GARAGE_METRICS_TOKEN_FILE=%d/metrics_token_path"
                    ];
                  };
                };

                clan.core.vars.generators.garage = {
                  files.admin_token.restartUnits = [
                    "garage.service"
                  ]
                  ++ lib.optional settings.ui.enable "garage-ui.service";
                  files.metrics_token.restartUnits = [ "garage.service" ];
                  runtimeInputs = [
                    pkgs.coreutils
                    pkgs.openssl
                  ];
                  script = ''
                    openssl rand -base64 -out "$out"/admin_token 32
                    openssl rand -base64 -out "$out"/metrics_token 32
                  '';
                };

                clan.core.vars.generators.garage-shared = {
                  share = true;
                  files.rpc_secret.restartUnits = [
                    "garage.service"
                  ]
                  ++ lib.optional (hostName == bootstrapNode) "garage-init.service";
                  runtimeInputs = [
                    pkgs.coreutils
                    pkgs.openssl
                  ];
                  script = ''
                    openssl rand -hex -out "$out"/rpc_secret 32
                  '';
                };

                # pre-seed ed25519 node keys so bootstrap_peers is known at eval time
                clan.core.vars.generators.garage-node = {
                  share = true;
                  files = lib.foldl' (
                    acc: name:
                    acc
                    // {
                      "node_key_${name}".deploy = false;
                      "node_key_${name}_pub".secret = false;
                      "node_id_${name}".secret = false;
                    }
                  ) { } nodeNames;
                  runtimeInputs = [ (pkgs.python3.withPackages (ps: [ ps.pynacl ])) ];
                  script = ''
                    python3 - <<'PY'
                    import os
                    from nacl.signing import SigningKey
                    out = os.environ["out"]
                    for p in "${lib.concatStringsSep " " nodeNames}".split():
                        sk = SigningKey.generate()
                        seed = bytes(sk)
                        pub = bytes(sk.verify_key)
                        with open(f"{out}/node_key_{p}", "wb") as f:
                            f.write(seed + pub)
                        with open(f"{out}/node_key_{p}_pub", "wb") as f:
                            f.write(pub)
                        with open(f"{out}/node_id_{p}", "w") as f:
                            f.write(pub.hex())
                    PY
                  '';
                };

                # deploy only this node's private key
                clan.core.vars.generators.garage-node-key = {
                  dependencies = [ "garage-node" ];
                  files.node_key.restartUnits = [ "garage.service" ];
                  script = ''
                    cp "$in/garage-node/node_key_${hostName}" "$out/node_key"
                  '';
                };

                # back up a consistent lmdb snapshot, not the live meta db.
                clan.core.state.garage = {
                  folders = [ "/var/backup/garage" ];
                  preBackupScript = ''
                    export PATH=${
                      lib.makeBinPath [
                        pkgs.coreutils
                        pkgs.findutils
                      ]
                    }
                    export GARAGE_RPC_SECRET_FILE=${config.clan.core.vars.generators.garage-shared.files.rpc_secret.path}
                    ${pkgs.garage_2}/bin/garage meta snapshot
                    # NUL-delimited real dirs only so garage-owned symlinks/names can't steer root's cp/rm
                    snapshots=${metadataDir}/snapshots
                    mapfile -d "" -t entries < <(
                      find "$snapshots" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %P\0' | sort -z -rn
                    )
                    if [ "''${#entries[@]}" -eq 0 ]; then
                      echo "garage preBackupScript: no snapshot found in $snapshots" >&2
                      exit 1
                    fi
                    rm -rf /var/backup/garage
                    mkdir -p /var/backup/garage
                    cp -a -- "$snapshots/''${entries[0]#* }" /var/backup/garage/meta
                    for entry in "''${entries[@]:1}"; do
                      rm -rf -- "$snapshots/''${entry#* }"
                    done
                  '';
                };

                # pre-generate garage-format keys (GK + 24 hex id) for `clan vars get`
                clan.core.vars.generators.garage-buckets = lib.mkIf (buckets != { }) {
                  share = true;
                  files = lib.foldl' (
                    acc: b:
                    acc
                    // {
                      "${b}_access_key_id".restartUnits = lib.optional (hostName == bootstrapNode) "garage-init.service";
                      "${b}_secret_access_key".restartUnits = lib.optional (
                        hostName == bootstrapNode
                      ) "garage-init.service";
                    }
                  ) { } bucketNames;
                  runtimeInputs = [
                    pkgs.coreutils
                    pkgs.openssl
                  ];
                  script = lib.concatMapStringsSep "\n" (b: ''
                    printf 'GK%s' "$(openssl rand -hex 12)" > "$out"/${b}_access_key_id
                    printf '%s' "$(openssl rand -hex 32)" > "$out"/${b}_secret_access_key
                  '') bucketNames;
                };

                # reconcile layout and buckets on bootstrapNode; node removal stays manual
                systemd.services.garage-init = lib.mkIf (hostName == bootstrapNode) {
                  description = "garage cluster layout and buckets reconcile";
                  after = [ "garage.service" ];
                  requires = [ "garage.service" ];
                  wantedBy = [ "multi-user.target" ];
                  path = [
                    pkgs.garage_2
                    pkgs.coreutils
                    pkgs.gnugrep
                    pkgs.gnused
                  ];
                  environment.GARAGE_RPC_SECRET_FILE = "/run/credentials/garage-init.service/rpc_secret";
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                    LoadCredential = [
                      "rpc_secret:${config.clan.core.vars.generators.garage-shared.files.rpc_secret.path}"
                    ]
                    ++ lib.concatMap (b: [
                      "${b}_access_key_id:${
                        config.clan.core.vars.generators.garage-buckets.files."${b}_access_key_id".path
                      }"
                      "${b}_secret_access_key:${
                        config.clan.core.vars.generators.garage-buckets.files."${b}_secret_access_key".path
                      }"
                    ]) bucketNames;
                  };
                  script = ''
                    set -euo pipefail

                    peers_verified=0
                    wait_for_healthy_peers() {
                      [ "$peers_verified" -eq 1 ] && return 0
                      ${waitForHealthyPeers}
                      peers_verified=1
                    }

                    for _ in $(seq 1 60); do
                      garage status >/dev/null 2>&1 && break
                      sleep 2
                    done

                    ${assignCmds}

                    version=$(garage layout show 2>/dev/null | grep -oP 'apply --version \K[0-9]+' || true)
                    if [ -n "$version" ]; then
                      wait_for_healthy_peers
                      garage layout apply --version "$version"
                    fi

                    ${lib.optionalString (buckets != { }) ''
                      for _ in $(seq 1 60); do
                        garage layout show 2>/dev/null | grep -q 'Current cluster layout version' && break
                        sleep 2
                      done

                      wait_for_healthy_peers

                      ${lib.concatStringsSep "\n" (
                        lib.mapAttrsToList (b: def: ''
                          if ! garage bucket info ${b} >/dev/null 2>&1; then
                            garage bucket create ${b}
                          fi

                          key_id=$(cat "$CREDENTIALS_DIRECTORY"/${b}_access_key_id)
                          if ! garage key info "$key_id" >/dev/null 2>&1; then
                            garage key import --yes -n ${b} \
                              "$key_id" "$(cat "$CREDENTIALS_DIRECTORY"/${b}_secret_access_key)"
                          fi

                          garage bucket allow --read --write ${lib.optionalString def.owner "--owner"} --key "$key_id" ${b}
                          ${lib.optionalString def.website "garage bucket website --allow ${b}"}
                          ${lib.concatMapStringsSep "\n" (a: "garage bucket alias ${b} ${a}") def.aliases}
                        '') buckets
                      )}
                    ''}
                  '';
                };
              };
          };
      };

    };
}
