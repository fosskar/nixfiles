_: {
  flake.clan.inventory.instances = {
    snapshot-backup = {
      module = {
        name = "snapshot-backup";
        input = "self";
      };
      roles.client.machines = {
        "gateway".settings = {
          snapshotType = "btrfs";
          folders = [ "/persist" ];
        };
        "ha-green".settings = {
          snapshotType = "btrfs";
          folders = [ "/persist" ];
        };
        "nixbox".settings = {
          snapshotType = "zfs";
          folders = [
            "/tank/apps/immich"
            "/tank/apps/opencloud"
            "/tank/backup"
            "/tank/media/music"
          ];
        };
      };
    };

    borgbackup =
      let
        # sh:**/ matches inside snapshot paths; bare globs already match at any depth
        exclude = [
          "sh:**/var/cache"
          "sh:**/var/log"
          "sh:**/var/tmp"
          "sh:**/var/lib/systemd/coredump"
          # backed up via /var/backup/postgres dumps instead
          "sh:**/var/lib/postgresql"
          "*.pyc"
          "*.o"
          "*/node_modules/*"
        ];
      in
      {
        module = {
          name = "borgbackup";
          input = "clan-core";
        };
        roles = {
          client = {
            # block clan restore's piped `y` from accepting an unencrypted repo swap
            extraModules = [
              {
                services.borgbackup.jobs.storagebox.environment.BORG_UNKNOWN_UNENCRYPTED_REPO_ACCESS_IS_OK = "no";
              }
              # keep borg cache off ephemeral /root; StateDirectory works under ProtectSystem=strict
              {
                services.borgbackup.jobs.storagebox.environment.BORG_BASE_DIR = "/var/lib/borgbackup";
                systemd.services.borgbackup-job-storagebox.serviceConfig = {
                  # keep root pre-backup db dumps and staging dirs root-only
                  UMask = "0077";
                  StateDirectory = "borgbackup";
                  StateDirectoryMode = "0700";
                };
              }
              # pin Hetzner storagebox host key so ephemeral /root doesn't TOFU on reboot
              {
                programs.ssh.knownHosts.storagebox = {
                  hostNames = [ "[u499127.your-storagebox.de]:23" ];
                  publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIICf9svRenC/PLKIL9nk6K/pxQgoiFC41wTNvoIncOxs";
                };
              }
              # fail fast (~2.5m) instead of hanging on tcp_retries2 (~15m) if WAN drops mid-backup
              {
                programs.ssh.extraConfig = ''
                  Host u499127.your-storagebox.de
                    ServerAliveInterval 30
                    ServerAliveCountMax 5
                '';
              }
            ];
            machines = {
              "gateway".settings = {
                startAt = "*-*-* 04:00:00";
                # backed up via /var/backup/netbird-server sql dump; live dbs are torn at snapshot
                exclude = exclude ++ [
                  "sh:**/var/lib/netbird-server/store.db*"
                  "sh:**/var/lib/netbird-server/access_logs.db*"
                ];
                # isolated per-machine storagebox sub-accounts
                destinations = {
                  "storagebox" = {
                    repo = "ssh://u499127-sub2@u499127.your-storagebox.de:23/./";
                  };
                };
              };
              "nixbox".settings = {
                startAt = "*-*-* 03:00:00";
                exclude = exclude ++ [
                  # regenerable immich media (originals stay backed up)
                  "sh:**/tank/apps/immich/encoded-video"
                  "sh:**/tank/apps/immich/thumbs"
                  # regenerable opencloud caches
                  "sh:**/var/lib/opencloud/search"
                  "sh:**/var/lib/opencloud/nats"
                  "sh:**/var/lib/opencloud/thumbnails"
                  # regenerable vaultwarden favicon cache and upload staging
                  "sh:**/var/lib/vaultwarden/icon_cache"
                  "sh:**/var/lib/vaultwarden/tmp"
                ];
                destinations = {
                  "storagebox" = {
                    repo = "ssh://u499127-sub3@u499127.your-storagebox.de:23/./";
                  };
                };
              };
              "ha-green".settings = {
                startAt = "*-*-* 06:00:00";
                exclude = exclude ++ [
                  # ha's own local tarballs and z2m file logs duplicate state already in /persist and journald
                  "sh:**/var/lib/hass/backups"
                  "sh:**/var/lib/zigbee2mqtt/log"
                ];
                destinations = {
                  "storagebox" = {
                    repo = "ssh://u499127-sub5@u499127.your-storagebox.de:23/./";
                  };
                };
              };
              "nixworker".settings = {
                startAt = "*-*-* 05:00:00";
                inherit exclude;
                destinations = {
                  "storagebox" = {
                    repo = "ssh://u499127-sub4@u499127.your-storagebox.de:23/./";
                  };
                };
              };
            };
          };
          server.machines = { };
        };
      };
  };
}
