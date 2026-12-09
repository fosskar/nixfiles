{
  flake.modules.nixos.tangledKnot =
    {
      flake-self,
      inputs,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "knot";
      publicHost = "${serviceName}.${flake-self.domains.public}";
      listenPort = 5555;
      ownerDid = "did:plc:an4f4yxu6sfuhvc7ih56dyl2";
      ownerHandle = flake-self.domains.public;
      indexDir = "/var/lib/tangled-index";
      indexFile = "${indexDir}/index.html";
      indexEnv = {
        KNOT_URL = "http://127.0.0.1:${toString listenPort}";
        KNOT_HOST = publicHost;
        KNOT_SSH_PORT = "2222";
        OWNER_DID = ownerDid;
        OWNER_HANDLE = ownerHandle;
        HOME_URL = "https://simon.${flake-self.domains.public}";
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
        # losing this key makes the knot's sealed signing key, and with it
        # every repo DID it hosts, unrecoverable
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
            # netbird-proxy is the socket peer of every public client; without
            # the header all relays share one events_max_per_peer bucket of 8.
            # the proxy peer is ephemeral, so trust the whole netbird range
            xrpc = {
              trusted_proxy_header = "x-forwarded-for";
              trusted_proxies = [ "100.116.0.0/16" ];
            };
            contact.email = "admin@${flake-self.domains.public}";
          };
        };

        users.users.tangled-index = {
          isSystemUser = true;
          group = "tangled-index";
        };
        users.groups.tangled-index = { };

        # knot-rs rejects a missing homepage.path at startup, so seed an empty
        # page before the first index run populates the repo list.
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
          # re-render right after a deployment that changes the generator
          restartTriggers = [ index ];
          timerConfig = {
            OnActiveSec = "5s";
            OnBootSec = "30s";
            OnUnitInactiveSec = "5min";
          };
        };

        services.gatus.settings.endpoints = [
          {
            name = "Tangled Knot";
            url = "https://${publicHost}/xrpc/_health";
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
            conditions = [ "[STATUS] == 200" ];
          }
        ];

        clan.core.state.tangled-knot.folders = [ "/var/lib/knot" ];
      };
    };
}
