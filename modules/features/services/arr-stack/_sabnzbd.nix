{ config, ... }:
let
  serviceName = "sabnzbd";
  localHost = "${serviceName}.${config.flake.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 8085;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.arrStack = {
    exports.homepage = [
      {
        "arr-stack" = [
          {
            "SABnzbd" = {
              href = "https://${localHost}";
              icon = "sh-sabnzbd";
              description = "usenet downloads";
              siteMonitor = listenUrl;
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "SABnzbd";
        # check backend directly; edge tinyauth returns 302
        url = listenUrl;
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
        mediaRoot = "/tank/media";

        servers = {
          primary.priority = 0;
          secondary.priority = 1;
        };

        serverFields = {
          host = "hostname, e.g. news.example.com";
          username = "login username";
          password = "login password";
        };

        secretNames = lib.concatMap (
          server: map (field: "${server}-${field}") (lib.attrNames serverFields)
        ) (lib.attrNames servers);
      in

      {
        config = {
          services.sabnzbd = {
            enable = true;
            openFirewall = false;
            group = "media";
            allowConfigWrite = true;
            secretValues = lib.listToAttrs (
              map (
                name: lib.nameValuePair "@${name}@" config.clan.core.vars.generators.sabnzbd.files.${name}.path
              ) secretNames
            );
            settings = {
              # section key is an opaque id (host field holds the secret address)
              servers = lib.mapAttrs (
                server: settings:
                {
                  name = "@${server}-host@";
                  displayname = "@${server}-host@";
                  host = "@${server}-host@";
                  username = "@${server}-username@";
                  password = "@${server}-password@";
                  port = 563;
                  ssl = true;
                  ssl_verify = "strict";
                  connections = 25;
                  # nullOr default renders as literal "None"
                  expire_date = "";
                }
                // settings
              ) servers;
              misc = {
                port = listenPort;
                host_whitelist = "${config.networking.hostName}, ${localHost}";
                download_dir = "${mediaRoot}/downloads/incomplete";
                complete_dir = "${mediaRoot}/downloads/complete";
                permissions = "770";
                # trash-guides: keep nzbs, tag dupes, abort encrypted rars and fake executables
                nzb_backup_dir = "history";
                no_dupes = 4;
                pause_on_pwrar = 2;
                unwanted_extensions = lib.splitString " " (
                  lib.concatStringsSep " " [
                    "ade adp app application appref-ms asp aspx asx bas bat bgi cab cer chm cmd cnt com cpl crt csh"
                    "der diagcab exe fxp gadget grp hlp hpj hta htc inf ins iso isp its jar jnlp js jse ksh"
                    "lnk mad maf mag mam maq mar mas mat mau mav maw mcf mda mdb mde mdt mdw mdz msc"
                    "msh msh1 msh2 mshxml msh1xml msh2xml msi msp mst msu ops osd pcd pif pl plg prf prg printerexport ps1"
                    "ps1xml ps2 ps2xml psc1 psc2 psd1 psdm1 pst py pyc pyo pyw pyz pyzw reg scf scr sct shb shs"
                    "sln theme tmp url vb vbe vbp vbs vcxproj vhd vhdx vsmacros vsw webpnp website ws wsc wsf wsh xbap xll xnk"
                  ]
                );
                unwanted_extensions_mode = 0;
                action_on_unwanted_extensions = 2;
              };
              categories =
                lib.genAttrs
                  [
                    "movies"
                    "tv"
                    "music"
                    "audiobooks"
                    "ebooks"
                    "books"
                  ]
                  (name: {
                    inherit name;
                  })
                // {
                  podcasts = {
                    name = "podcasts";
                    script = "Default";
                  };
                  "*" = {
                    name = "*";
                    pp = 3;
                    script = "Default";
                  };
                };
            };
          };

          systemd.services.sabnzbd = {
            unitConfig.RequiresMountsFor = [ mediaRoot ];
            serviceConfig.UMask = lib.mkForce "0002";
          };

          services.caddy.virtualHosts.${localHost}.extraConfig = ''
            ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
            reverse_proxy ${listenUrl}
          '';

          clan.core.state.sabnzbd = {
            folders = [ "/var/backup/sabnzbd" ];
            preBackupScript = ''
              export PATH=${
                lib.makeBinPath [
                  pkgs.sqlite
                  pkgs.coreutils
                ]
              }
              mkdir -p /var/backup/sabnzbd
              sqlite3 -nofollow /var/lib/sabnzbd/admin/history1.db ".backup '/var/backup/sabnzbd/history1.db'"
            '';
          };
        };
      };
  };
}
