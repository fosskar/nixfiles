{
  nixfiles.features.vdirsyncer.nixos =
    {
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    let
      # simon's radicale principal
      radicaleUser = "3aa30ef9-033e-4821-b492-2cee2a94b45b";
      collectionsRoot = "/var/lib/radicale/collections/collection-root/${radicaleUser}";
      stagingDir = "/run/vdirsyncer-staging";
      calendarNames = [
        "Family"
        "Hobby"
        "Personal"
        "Work"
      ];
      emailFile = config.clan.core.vars.generators.vdirsyncer-mailbox.files."email".path;
      passwordFile = config.clan.core.vars.generators.vdirsyncer-mailbox.files."password".path;
      mailboxAuth = {
        "username.fetch" = [
          "command"
          "cat"
          emailFile
        ];
        "password.fetch" = [
          "command"
          "cat"
          passwordFile
        ];
      };
    in
    {
      config = {
        clan.core.vars.generators.vdirsyncer-mailbox = {
          prompts.email = {
            description = "mailbox.org login email (DAV username)";
            type = "hidden";
            persist = true;
          };
          prompts.password = {
            description = "mailbox.org app-specific password (Settings -> Security)";
            type = "hidden";
            persist = true;
          };
          files."email" = {
            owner = "radicale";
            group = "radicale";
          };
          files."password" = {
            owner = "radicale";
            group = "radicale";
          };
          script = ''
            cp "$prompts/email" "$out/email"
            cp "$prompts/password" "$out/password"
          '';
        };

        services.vdirsyncer = {
          enable = true;
          jobs.mailbox-backup = {
            user = "radicale";
            group = "radicale";
            forceDiscover = true;
            timerConfig = {
              OnBootSec = "15m";
              OnUnitActiveSec = "1h";
            };
            config = {
              storages = {
                radicale_cal = {
                  type = "filesystem";
                  path = "${stagingDir}/events";
                  fileext = ".ics";
                  read_only = true;
                };
                radicale_todo = {
                  type = "filesystem";
                  path = "${stagingDir}/todos";
                  fileext = ".ics";
                  read_only = true;
                };
                radicale_card = {
                  type = "filesystem";
                  path = collectionsRoot;
                  fileext = ".vcf";
                  read_only = true;
                };
                mailbox_cal = mailboxAuth // {
                  type = "caldav";
                  url = "https://dav.mailbox.org/";
                };
                mailbox_card = mailboxAuth // {
                  type = "carddav";
                  url = "https://dav.mailbox.org/";
                };
                mailbox_todo = mailboxAuth // {
                  type = "caldav";
                  # "Aufgaben" task folder; the only mailbox collection accepting VTODO.
                  url = "https://dav.mailbox.org/caldav/MzU/";
                };
              };
              pairs = {
                calendars = {
                  a = "radicale_cal";
                  b = "mailbox_cal";
                  conflict_resolution = "a wins";
                  # OX rewrites items on store; default "revert" loops/412s
                  partial_sync = "ignore";
                  # mailbox.org matches collections by id, not name
                  collections = [
                    [
                      "Family"
                      "Family"
                      "Y2FsOi8vMC80NA"
                    ]
                    [
                      "Hobby"
                      "Hobby"
                      "Y2FsOi8vMC80NQ"
                    ]
                    [
                      "Personal"
                      "Personal"
                      "Y2FsOi8vMC80Ng"
                    ]
                    [
                      "Work"
                      "Work"
                      "Y2FsOi8vMC80Nw"
                    ]
                  ];
                  metadata = [
                    "displayname"
                    "color"
                  ];
                };
                contacts = {
                  a = "radicale_card";
                  b = "mailbox_card";
                  conflict_resolution = "a wins";
                  partial_sync = "ignore";
                  collections = [
                    [
                      "contacts"
                      "contacts"
                      "48"
                    ]
                  ];
                  metadata = [ "displayname" ];
                };
                # mailbox calendars reject VTODO, so staging splits tasks into Aufgaben
                todos = {
                  a = "radicale_todo";
                  b = "mailbox_todo";
                  conflict_resolution = "a wins";
                  partial_sync = "ignore";
                  collections = null;
                };
              };
            };
          };
        };
        systemd.services."vdirsyncer@mailbox-backup".serviceConfig = {
          RuntimeDirectory = "vdirsyncer-staging";
          ExecStartPre = pkgs.writeShellScript "vdirsyncer-stage" ''
            set -eu
            rm -rf ${stagingDir}/events ${stagingDir}/todos
            mkdir -p ${stagingDir}/todos
            stage() {
              # pin high SEQUENCE so PUTs beat OX's auto-bumped SEQUENCE (avoids 412 CAL-4121)
              ${pkgs.gawk}/bin/awk '
                /^BEGIN:(VEVENT|VTODO)/ { inComp = 1; seen = 0 }
                /^SEQUENCE/ && inComp   { print "SEQUENCE:9000\r"; seen = 1; next }
                /^END:(VEVENT|VTODO)/ && inComp { if (!seen) print "SEQUENCE:9000\r"; inComp = 0 }
                { print }
              ' "$1" > "$2"
            }
            for coll in ${lib.concatStringsSep " " calendarNames}; do
              mkdir -p "${stagingDir}/events/$coll"
              for f in "${collectionsRoot}/$coll"/*.ics; do
                [ -e "$f" ] || continue
                if grep -q '^BEGIN:VTODO' "$f"; then
                  # mailbox rejects recurring tasks (WEBDAV-1000); don't mirror them.
                  if ${pkgs.gawk}/bin/awk '/^BEGIN:VTODO/{t=1} t && /^RRULE/{exit 1} /^END:VTODO/{t=0}' "$f"; then
                    stage "$f" "${stagingDir}/todos/''${f##*/}"
                  fi
                else
                  stage "$f" "${stagingDir}/events/$coll/''${f##*/}"
                fi
              done
            done
          '';
        };
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = [
          {
            directory = "/var/lib/vdirsyncer";
            user = "radicale";
            group = "radicale";
          }
        ];
      };
    };
}
