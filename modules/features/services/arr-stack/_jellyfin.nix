{ config, ... }:
let
  serviceName = "jellyfin";
  localHost = "${serviceName}.${config.flake.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8096;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arrStack = {
    exports.homepage = [
      {
        "apps" = [
          {
            "Jellyfin" = {
              href = "https://${localHost}";
              icon = "sh-jellyfin";
              description = "movies, series, media";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Jellyfin";
        url = "https://${localHost}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        pluginsDir = "${config.services.jellyfin.dataDir}/plugins";
        plugins = [
          pkgs.local.jellyfin-plugin-intro-skipper
          pkgs.local.jellyfin-plugin-ldapauth
          pkgs.local.jellyfin-plugin-tvdb
        ];
        jq = lib.getExe pkgs.jq;
      in
      {
        config = {
          services.jellyfin = {
            enable = true;
            openFirewall = false;
            group = "media";
            forceEncodingConfig = true;
            hardwareAcceleration = {
              enable = true;
              device = "/dev/nvidia0";
              type = "nvenc";
            };
            transcoding = {
              deleteSegments = true;
              enableHardwareEncoding = true;
              hardwareDecodingCodecs = {
                h264 = true;
                hevc = true;
                vc1 = true;
                vp9 = true;
                av1 = true;
                hevc10bit = true;
              };
            };
          };

          users.users.jellyfin.extraGroups = [
            "render"
            "video"
          ];

          systemd.tmpfiles.rules = [
            "d /dev/shm/jellyfin-transcodes 0750 jellyfin media -"
          ];

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            reverse_proxy ${listenUrl} {
              flush_interval -1
            }
          '';

          clan.core.state.jellyfin = {
            folders = [ "/var/backup/jellyfin" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/jellyfin
              sqlite3 -nofollow /var/lib/jellyfin/data/jellyfin.db ".backup '/var/backup/jellyfin/jellyfin.db'"
            '';
          };

          systemd.services.jellyfin.unitConfig.RequiresMountsFor = [ "/tank/media" ];

          systemd.services.jellyfin.environment = {
            FONTCONFIG_FILE = pkgs.makeFontsConf {
              fontDirectories = [ pkgs.dejavu_fonts.minimal ];
              impureFontDirectories = [ ];
              includes = [ ];
            };
            XDG_CACHE_HOME = config.services.jellyfin.cacheDir;
          };

          systemd.services.jellyfin.serviceConfig.DeviceAllow = [
            "/dev/nvidiactl rw"
            "/dev/nvidia-modeset rw"
            "/dev/nvidia-uvm rw"
            "/dev/nvidia-uvm-tools rw"
          ];

          # intro skipper shells out to a bare `ffmpeg`
          systemd.services.jellyfin.path = [ pkgs.jellyfin-ffmpeg ];

          # mkBefore: upstream forceEncodingConfig preStart can exit 0; meta.json must be writable
          systemd.services.jellyfin.preStart = lib.mkBefore (
            ''
              declared=" ${lib.concatMapStringsSep " " (plugin: plugin.name) plugins} "
              for dir in ${pluginsDir}/jellyfin-plugin-*; do
                [ -e "$dir" ] || continue
                case $declared in
                  *" $(basename "$dir") "*) ;;
                  *) rm -rf -- "$dir" ;;
                esac
              done
            ''
            + lib.concatMapStrings (plugin: ''
              guid=$(${jq} -r .guid ${plugin}/meta.json)
              dest=${pluginsDir}/${plugin.name}
              for meta in ${pluginsDir}/*/meta.json; do
                [ -e "$meta" ] || continue
                dir=$(dirname "$meta")
                if [ "$dir" != "$dest" ] && [ "$(${jq} -r .guid "$meta")" = "$guid" ]; then
                  rm -rf -- "$dir"
                fi
              done
              mkdir -p "$dest"
              for f in ${plugin}/*; do
                [ "$(basename "$f")" = meta.json ] || ln -sfn "$f" "$dest/"
              done
              ${jq} '. + {status: "Active", autoUpdate: false}' ${plugin}/meta.json > "$dest/meta.json"
            '') plugins
            # bind address is only configurable via network.xml after first start
            + ''
              network=${config.services.jellyfin.configDir}/network.xml
              if [ -e "$network" ]; then
                ${lib.getExe pkgs.xmlstarlet} ed -L \
                  -d '/NetworkConfiguration/LocalNetworkAddresses/*' \
                  -s '/NetworkConfiguration/LocalNetworkAddresses' -t elem -n string -v ${listenAddress} \
                  "$network"
              fi
            ''
          );
        };
      };
  };
}
