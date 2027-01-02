{ nixfiles, ... }:
let
  serviceName = "knot";
  publicHost = "${serviceName}.${nixfiles.domains.public}";
in
{
  nixfiles.features.tangled.includes.tangled = {
    knot = true;
    mirror = true;
  };

  nixfiles.features.tangled.knot = {
    exports.homepage = [
      {
        "management" = [
          {
            "Tangled Knot" = {
              href = "https://${publicHost}/";
              icon = "sh-git";
              description = "git, code";
              siteMonitor = "https://${publicHost}/xrpc/_health";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Tangled Knot";
        url = "https://${publicHost}/xrpc/_health";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        inputs,
        config,
        lib,
        pkgs,
        ...
      }:
      let
        listenPort = 5555;
        ownerDid = "did:plc:an4f4yxu6sfuhvc7ih56dyl2";
        ownerHandle = nixfiles.domains.public;
        indexDir = "/var/lib/tangled-index";
        indexFile = "${indexDir}/index.html";
        indexEnv = {
          KNOT_URL = "http://127.0.0.1:${toString listenPort}";
          KNOT_HOST = publicHost;
          KNOT_SSH_PORT = "2222";
          OWNER_DID = ownerDid;
          OWNER_HANDLE = ownerHandle;
          HOME_URL = "https://simon.${nixfiles.domains.public}";
          GITHUB_URL = "https://github.com/fosskar";
        };
        index = pkgs.writers.writePython3Bin "tangled-index" {
          flakeIgnore = [
            "E501" # long lines
            "E126" # continuation indent
            "W503" # line break before binary operator
          ];
        } (builtins.readFile ./index.py);
        initialPage = pkgs.runCommand "knot-homepage-initial.html" indexEnv ''
          ${lib.getExe index} --empty > "$out"
        '';
      in
      {
        imports = [ inputs.tangled.nixosModules.knot-rs ];

        config = {
          # losing KNOT_MASTER_KEY makes the knot's signing key and all repo DIDs unrecoverable
          clan.core.vars.generators.tangled-knot = {
            files.env = { };
            runtimeInputs = [ pkgs.openssl ];
            script = ''
              printf 'KNOT_MASTER_KEY=%s\n' "$(openssl rand -base64 32)" > "$out/env"
            '';
          };

          services.tangled.knot-rs = {
            enable = true;
            environmentFile = config.clan.core.vars.generators.tangled-knot.files.env.path;
            openFirewall = false;
            settings = {
              server = {
                hostname = publicHost;
                admins = [ ownerDid ];
                listen_addr = "0.0.0.0:${toString listenPort}";
              };
              homepage.path = indexFile;
              # nix cannot open sha256 repositories, so nixbot could not build them
              git.object_format = "sha1";
              atproto.plc_directory = "https://plc.directory";
              # trust netbird range so relays don't share one events_max_per_peer bucket via proxy
              xrpc = {
                trusted_proxy_header = "x-forwarded-for";
                trusted_proxies = [ "100.116.0.0/16" ];
              };
              contact.email = "admin@${nixfiles.domains.public}";
            };
          };

          users.users.tangled-index = {
            isSystemUser = true;
            group = "tangled-index";
          };
          users.groups.tangled-index = { };

          # knot-rs rejects a missing homepage.path at startup; seed an empty page
          systemd.tmpfiles.rules = [
            "d ${indexDir} 0755 tangled-index tangled-index -"
            "C ${indexFile} 0644 tangled-index tangled-index - ${initialPage}"
          ];

          systemd.services.tangled-index = {
            description = "Render the knot.nix homepage for ${publicHost}";
            after = [ "knot-rs.service" ];
            wants = [ "knot-rs.service" ];
            environment = indexEnv;
            serviceConfig = {
              Type = "oneshot";
              ExecStart = lib.getExe index;
              User = "tangled-index";
              Group = "tangled-index";
              StateDirectory = "tangled-index";
              StateDirectoryMode = "0755";
            };
          };

          systemd.timers.tangled-index = {
            wantedBy = [ "timers.target" ];
            restartTriggers = [ index ];
            timerConfig = {
              OnActiveSec = "5s";
              OnBootSec = "30s";
              OnUnitInactiveSec = "5min";
            };
          };

          clan.core.state.tangled-knot.folders = [ "/var/lib/knot" ];
        };
      };
  };
}
