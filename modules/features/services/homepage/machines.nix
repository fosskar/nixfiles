{ nixfiles, ... }:
{
  nixfiles.features.homepage.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      hub = config.services.beszel.hub;
      api = "http://${hub.host}:${toString hub.port}/api";

      toAddresses =
        h:
        lib.mapAttrsToList (label: address: { inherit label address; }) (
          lib.filterAttrs (_: v: v != null) {
            inherit (h)
              lan
              srv
              wan
              wan6
              ;
          }
        );
      addresses = lib.mapAttrs' (
        name: h:
        lib.nameValuePair (
          if name == "router" then
            "openwrt"
          else if name == "ap" then
            "openwrt-ap"
          else
            name
        ) (toAddresses h)
      ) (lib.filterAttrs (_: h: h.class != "device") nixfiles.hosts);

      exportScript = pkgs.writeShellScript "homepage-beszel-export" ''
        set -euo pipefail
        export PATH=${
          lib.makeBinPath [
            pkgs.curl
            pkgs.jq
            pkgs.coreutils
          ]
        }

        # keep cached token 0600; machines.json is chmod 0644 below for caddy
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

        # cache jwt 12h; pocketbase returns 200+empty on invalid token, so retry once if empty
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
    lib.mkIf hub.enable {
      services.homepage-dashboard.customCSS = builtins.readFile ./machines.css;
      services.homepage-dashboard.customJS = ''
        window.homepageMachineAddresses = ${builtins.toJSON addresses};
        ${builtins.readFile ./machines.js}
      '';

      services.caddy.virtualHosts."home.${nixfiles.domains.local}".extraConfig = lib.mkBefore ''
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
          # static user so preserved RuntimeDirectory stays /run/homepage-beszel (not /run/private 0700)
          User = "homepage-beszel";
          Group = "homepage-beszel";
          EnvironmentFile = config.clan.core.vars.generators.beszel-reader.files.env.path;
          ExecStart = exportScript;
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
