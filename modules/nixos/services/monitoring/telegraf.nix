{
  flake.modules.nixos.telegraf =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.telegraf;

      zfsEnabled = config.boot.supportedFilesystems.zfs or false;
      ext4Enabled = lib.any (fs: fs.fsType == "ext4") (lib.attrValues config.fileSystems);
      mdraidEnabled = config.boot.swraid.enable or false;
      upsdEnabled = config.power.ups.enable && (config.power.ups.upsd.enable or false);
      postgresqlEnabled = config.services.postgresql.enable;
      # redis has no auth, so joining a socket group grants every command; never
      # poll the authelia session store or the buzz event bus
      redisServers = lib.filterAttrs (
        name: server:
        server.enable
        && !(lib.elem name [
          "authelia"
          "buzz"
        ])
      ) config.services.redis.servers;
      redisEnabled = redisServers != { };
      redisSocketServers = lib.filterAttrs (_: server: server.port == 0) redisServers;

      isVM = lib.any (m: m == "xen-blkfront" || m == "virtio_console") config.boot.initrd.kernelModules;
      nvidiaEnabled = config.hardware.nvidia.enabled or false;

      ipv6DadCheck = pkgs.writeShellScript "ipv6-dad-check" ''
        ${pkgs.iproute2}/bin/ip --json addr | \
          ${pkgs.jq}/bin/jq -r 'map(.addr_info) | flatten(1) | map(select(.dadfailed == true)) | map(.local) | @text "ipv6_dad_failures count=\(length)i"'
      '';

      # a switch cannot replace the running kernel or its loaded modules (nvidia included)
      rebootRequired = pkgs.writeShellScript "reboot-required" ''
        export PATH=${
          lib.makeBinPath [
            pkgs.coreutils
            pkgs.findutils
            pkgs.gnused
          ]
        }
        # store package names of a component; an aggregated module tree links to nvidia, zfs, ...
        packages() {
          { readlink "$1"; find -H "$1" -type l -printf '%l\n'; } |
            sed -E 's|^/nix/store/[a-z0-9]{32}-([^/]+).*|\1|' | sort -u
        }
        # influx tag value: space separated and escaped, never empty
        tag() { paste -sd' ' | sed -e 's/^$/none/' -e 's/ /\\ /g'; }
        for component in kernel kernel-modules; do
          booted=/run/booted-system/$component
          current=/run/current-system/$component
          if [ "$(readlink "$booted")" = "$(readlink "$current")" ]; then
            echo "reboot,component=$component required=0i"
          else
            b=$(comm -23 <(packages "$booted") <(packages "$current") | tag)
            c=$(comm -13 <(packages "$booted") <(packages "$current") | tag)
            echo "reboot,component=$component,booted=$b,current=$c required=1i"
          fi
        done
      '';

      # logind logs the shutdown line only when a reboot or poweroff is requested through systemd
      previousShutdown = pkgs.writeShellScript "previous-shutdown" ''
        export PATH=${
          lib.makeBinPath [
            pkgs.coreutils
            config.systemd.package
          ]
        }
        # no previous boot in the journal: nothing to judge
        [ "$(journalctl --list-boots -q | wc -l)" -ge 2 ] || exit 0
        if journalctl -b -1 -t systemd-logind -g '^System is (rebooting|powering down|halting)' -n 1 -q >/dev/null; then
          echo "previous_shutdown unclean=0i"
        else
          echo "previous_shutdown unclean=1i"
        fi
      '';

      zpoolHealth = pkgs.writeScript "zpool-health" ''
        #!${pkgs.gawk}/bin/awk -f
        BEGIN {
          while ("${config.boot.zfs.package}/bin/zpool status" | getline) {
            if ($1 ~ /pool:/) { printf "zpool_status,name=%s ", $2 }
            if ($1 ~ /state:/) { printf "state=\"%s\",", $2 }
            if ($1 ~ /errors:/) {
              if (index($2, "No")) printf "errors=0i\n"; else printf "errors=%di\n", $2
            }
          }
        }
      '';
    in
    {
      config = lib.mkIf cfg.enable {
        services.telegraf = {
          extraConfig = {
            agent = {
              interval = "30s";
              flush_interval = "30s";
            };

            inputs = {
              cpu = [ { } ];
              mem = [ { } ];
              swap = [ { } ];
              disk = [
                {
                  tagdrop = {
                    fstype = [
                      "tmpfs"
                      "ramfs"
                      "devtmpfs"
                      "devfs"
                      "iso9660"
                      "overlay"
                      "aufs"
                      "squashfs"
                      "efivarfs"
                    ];
                    device = [
                      "rpc_pipefs"
                      "lxcfs"
                      "nsfs"
                      "borgfs"
                    ];
                  };
                }
              ];
              diskio = [ { } ];
              net = [ { } ];
              system = [ { } ];
              processes = [ { } ];
              kernel_vmstat = [ { } ];
              timex = [ { } ];
              internal = [ { } ];

              systemd_units.fieldinclude = [ "active_code" ];

              mdstat = lib.mkIf mdraidEnabled { };

              file = lib.mkIf ext4Enabled [
                {
                  name_override = "ext4_errors";
                  files = [ "/sys/fs/ext4/*/errors_count" ];
                  data_format = "value";
                }
              ];

              sensors = lib.mkIf (!isVM) [ { } ];

              nvidia_smi = lib.mkIf nvidiaEnabled [
                {
                  bin_path = "${config.hardware.nvidia.package.bin}/bin/nvidia-smi";
                  # power state flips between P0 and P8 and would split every series
                  tagexclude = [ "pstate" ];
                }
              ];

              smart = lib.mkIf (!isVM) [
                {
                  path_smartctl = "/run/wrappers/bin/smartctl-telegraf";
                  path_nvme = "/run/wrappers/bin/nvme-telegraf";
                  attributes = true;
                  nocheck = "standby"; # skip disks in standby, do not wake sleeping disks
                }
              ];

              zfs = lib.mkIf zfsEnabled [
                {
                  poolMetrics = true;
                  kstatMetrics = [
                    "abdstats"
                    "arcstats"
                    "dbufcachestats"
                    "dnodestats"
                    "dmu_tx"
                    "fm"
                    "vdev_mirror_stats"
                    "zfetchstats"
                    "zil"
                  ];
                }
              ];

              upsd = lib.mkIf upsdEnabled [
                {
                  server = "127.0.0.1";
                  port = 3493;
                }
              ];

              postgresql = lib.mkIf postgresqlEnabled [
                {
                  address = "host=/run/postgresql user=telegraf dbname=postgres sslmode=disable";
                }
              ];

              redis = lib.mkIf redisEnabled [
                {
                  servers = lib.mapAttrsToList (
                    _: server:
                    if server.port != 0 then
                      "tcp://${server.bind}:${toString server.port}"
                    else
                      "unix://${server.unixSocket}"
                  ) redisServers;
                  tagexclude = [ "replication_role" ];
                  fieldexclude = [
                    "aof_last_bgrewrite_status"
                    "aof_last_write_status"
                    "db*_distrib_*"
                    "io_thread_*"
                    "master_failover_state"
                    "maxmemory_policy"
                    "module"
                    "rdb_last_bgsave_status"
                    "redis_version"
                  ];
                }
              ];

              exec = [
                {
                  commands = map lib.singleton (
                    [
                      ipv6DadCheck
                      rebootRequired
                      previousShutdown
                    ]
                    ++ lib.optional zfsEnabled zpoolHealth
                  );
                  data_format = "influx";
                }
              ];
            };

            outputs.prometheus_client = lib.mkDefault [
              {
                listen = ":9273";
                metric_version = 2;
              }
            ];
          };
        };

        systemd.services.telegraf = {
          path = lib.optional (!isVM) pkgs.lm_sensors;
          serviceConfig = {
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            # ProtectClock blocks adjtimex(2) with EPERM, breaking inputs.timex;
            # telegraf runs unprivileged without CAP_SYS_TIME so it cannot set the clock
            ProtectControlGroups = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            LockPersonality = true;
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
              "AF_NETLINK"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
          }
          # bare-metal hosts invoke capability-wrapped smartctl/nvme and read /dev/{zfs,nvidia*}
          // lib.optionalAttrs (isVM && !zfsEnabled && !nvidiaEnabled) {
            NoNewPrivileges = true;
            PrivateDevices = true;
            CapabilityBoundingSet = [ "CAP_NET_RAW" ];
            SystemCallFilter = [
              "@system-service"
              "~@privileged"
              "~@resources"
              # inputs.timex reads kernel NTP state via adjtimex/clock_adjtime
              "adjtimex"
              "clock_adjtime"
            ];
          };
        };

        # --- grafana ---

        services.grafana.provision = {
          dashboards.settings.providers = [
            {
              name = "machines";
              folder = "Machines";
              options.path = ./machines.dashboard.json;
            }
          ]
          ++ lib.optional postgresqlEnabled {
            name = "postgresql";
            folder = "Database";
            options.path = ./postgresql.dashboard.json;
          };
          alerting.rules.settings.groups =
            lib.importJSON ./machines.alerts.json
            ++ lib.optionals (!isVM) (lib.importJSON ./smart.alerts.json)
            ++ lib.optionals postgresqlEnabled (lib.importJSON ./postgresql.alerts.json)
            ++ lib.optionals redisEnabled (lib.importJSON ./redis.alerts.json);
        };

        services.postgresql.ensureUsers = lib.mkIf postgresqlEnabled [
          {
            name = "telegraf";
            ensureDBOwnership = false;
          }
        ];

        # systemd-journal lets the previous-shutdown check read the journal
        users.users.telegraf.extraGroups = [
          "systemd-journal"
        ]
        ++ lib.unique (map (server: server.group) (lib.attrValues redisSocketServers));

        security.wrappers = lib.mkIf (!isVM) {
          smartctl-telegraf = {
            owner = "telegraf";
            group = "telegraf";
            permissions = "u+rx,g+x";
            capabilities = "cap_sys_admin,cap_dac_override,cap_sys_rawio+ep";
            source = "${pkgs.smartmontools}/bin/smartctl";
          };
          nvme-telegraf = {
            owner = "telegraf";
            group = "telegraf";
            permissions = "u+rx,g+x";
            capabilities = "cap_sys_admin,cap_dac_override,cap_sys_rawio+ep";
            source = "${pkgs.nvme-cli}/bin/nvme";
          };
        };
      };
    };
}
