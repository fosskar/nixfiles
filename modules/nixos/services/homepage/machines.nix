{
  # machines tab: an export job reads the local beszel hub as its readonly
  # reader (beszel clan service) into machines.json; machines.js renders it
  # over the beszel module's machine tiles
  flake.modules.nixos.homepage =
    {
      config,
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      hub = config.services.beszel.hub;
      api = "http://${hub.host}:${toString hub.port}/api";

      # beszel collects no addresses; flake.hosts, flake.router, and flake.ap
      # hold the static ones, keyed by beszel system name
      toAddresses = lib.mapAttrsToList (label: address: { inherit label address; });
      addresses = lib.mapAttrs (_: toAddresses) flake-self.hosts // {
        openwrt = toAddresses flake-self.router;
        "openwrt-ap" = toAddresses flake-self.ap;
      };

      exportScript = pkgs.writeShellScript "homepage-beszel-export" ''
        set -euo pipefail
        export PATH=${
          lib.makeBinPath [
            pkgs.curl
            pkgs.jq
            pkgs.coreutils
          ]
        }

        # keep password and cached token private (0600); only machines.json is
        # made world-readable for caddy
        umask 077
        auth="$RUNTIME_DIRECTORY/auth.header"

        login() {
          jq -cn '{identity: $ENV.BESZEL_READER_EMAIL, password: $ENV.BESZEL_READER_PASSWORD}' \
            | curl -sf --max-time 10 -X POST ${api}/collections/users/auth-with-password \
                -H 'content-type: application/json' --data-binary @- \
            | jq -er '"Authorization: \(.token)"' > "$auth.tmp"
          mv "$auth.tmp" "$auth"
        }

        get() {
          local url="${api}/collections/$1/records?$2"
          local out="$3"
          local code
          code=$(curl -s --max-time 10 -o "$out" -w '%{http_code}' -H @"$auth" "$url")
          if [ "$code" = "401" ] || [ "$code" = "403" ]; then
            login
            curl -sf --max-time 10 -H @"$auth" "$url" -o "$out"
          elif [ "$code" != "200" ]; then
            echo "beszel api error: HTTP $code on $1" >&2
            return 1
          fi
        }

        # refresh the cached jwt every 12 h instead of running bcrypt every 30 s;
        # pocketbase's listRule returns 200 with items:[] for an invalid token,
        # so re-authenticate once if systems comes back empty
        now=$(date +%s)
        if [ ! -s "$auth" ] || [ $((now - $(stat -c %Y "$auth"))) -ge 43200 ]; then
          login
        fi

        get systems 'perPage=500&fields=id,name,status,info' /tmp/systems.json
        if jq -e '.items | length == 0' /tmp/systems.json >/dev/null; then
          login
          get systems 'perPage=500&fields=id,name,status,info' /tmp/systems.json
        fi
        get system_details 'perPage=500&fields=system,os_name,kernel,cpu,cores,memory' /tmp/details.json
        get zfs_pools 'perPage=500&fields=system,name,display_name,health,size,alloc,scrub,vdevs,datasets' /tmp/pools.json
        get smart_devices 'perPage=500&fields=system,name,model,serial,state,capacity,temp,hours' /tmp/smart.json
        get system_stats 'filter=(type%3D%271m%27)&sort=-created&perPage=50&fields=system,stats' /tmp/stats.json

        out="$RUNTIME_DIRECTORY/machines.json"
        jq -n \
          --slurpfile systems /tmp/systems.json \
          --slurpfile details /tmp/details.json \
          --slurpfile pools /tmp/pools.json \
          --slurpfile smart /tmp/smart.json \
          --slurpfile stats /tmp/stats.json \
          -f ${./machines.jq} > "$out.tmp"
        chmod 0644 "$out.tmp"
        mv "$out.tmp" "$out"
      '';
    in
    # the reader var and the machine tiles exist only next to the hub
    lib.mkIf hub.enable {
      services.homepage-dashboard.customCSS = builtins.readFile ./machines.css;
      services.homepage-dashboard.customJS = ''
        window.homepageMachineAddresses = ${builtins.toJSON addresses};
        ${builtins.readFile ./machines.js}
      '';

      services.caddy.virtualHosts."home.${flake-self.domains.local}".extraConfig = lib.mkBefore ''
        handle /machines.json {
          root * /run/homepage-beszel
          file_server
        }
      '';

      systemd.services.homepage-beszel-export = {
        description = "Export beszel machines, pools and drives for the homepage machines tab";
        wantedBy = [ "multi-user.target" ];
        after = [ "beszel-reconcile.service" ];
        wants = [ "beszel-reconcile.service" ];
        serviceConfig = {
          Type = "oneshot";
          # a static user: with DynamicUser a preserved RuntimeDirectory moves
          # under /run/private (0700), where caddy cannot reach it
          User = "homepage-beszel";
          Group = "homepage-beszel";
          EnvironmentFile = config.clan.core.vars.generators.beszel-reader.files.env.path;
          ExecStart = exportScript;
          # caddy reads the export, so the directory and file are world-readable
          RuntimeDirectory = "homepage-beszel";
          RuntimeDirectoryMode = "0755";
          RuntimeDirectoryPreserve = "yes";
          PrivateTmp = true;
          ProtectHome = true;
          ProtectSystem = "strict";
          NoNewPrivileges = true;
        };
      };

      systemd.timers.homepage-beszel-export = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnUnitActiveSec = "30s";
          AccuracySec = "5s";
        };
      };

      users.users.homepage-beszel = {
        isSystemUser = true;
        group = "homepage-beszel";
      };
      users.groups.homepage-beszel = { };
    };
}
