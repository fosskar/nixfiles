{
  nixfiles.features.arr-stack.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      keyDir = "/run/arr-api-keys";

      arrPattern = "<ApiKey>\\K[^<]+";
      arrConfig = user: configFile: {
        inherit user configFile;
        pattern = arrPattern;
      };

      sources = lib.filterAttrs (name: _: config.services.${name}.enable) {
        sonarr = arrConfig config.services.sonarr.user "${config.services.sonarr.dataDir}/config.xml";
        radarr = arrConfig config.services.radarr.user "${config.services.radarr.dataDir}/config.xml";
        lidarr = arrConfig config.services.lidarr.user "${config.services.lidarr.dataDir}/config.xml";
        sabnzbd = {
          user = config.services.sabnzbd.user;
          configFile = "/var/lib/${config.services.sabnzbd.stateDir}/sabnzbd.ini";
          pattern = "^api_key\\s*=\\s*\\K\\S+";
        };
        # matching DynamicUser + StateDirectory shares prowlarr's uid to read its private dir
        prowlarr = arrConfig "prowlarr" "/var/lib/prowlarr/config.xml" // {
          serviceConfig = {
            DynamicUser = true;
            StateDirectory = "prowlarr";
          };
        };
      };

      extractScript =
        serviceName: source:
        pkgs.writeShellScript "${serviceName}-api-key" ''
          set -eu
          umask 027
          export PATH=${
            lib.makeBinPath [
              pkgs.coreutils
              pkgs.gnugrep
            ]
          }

          key=""
          for _ in $(seq 60); do
            key=$(grep -oP '${source.pattern}' ${source.configFile} 2>/dev/null || true)
            [ -n "$key" ] && break
            sleep 1
          done

          if [ -z "$key" ]; then
            echo "no api key in ${source.configFile}" >&2
            exit 1
          fi

          printf '%s' "$key" > ${keyDir}/${serviceName}/api-key.new
          mv ${keyDir}/${serviceName}/api-key.new ${keyDir}/${serviceName}/api-key
        '';

      mkUnit = serviceName: source: {
        description = "extract ${serviceName} api key";
        after = [ "${serviceName}.service" ];
        requires = [ "${serviceName}.service" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = source.user;
          SupplementaryGroups = [ "${serviceName}-api" ];
          CapabilityBoundingSet = "";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ReadWritePaths = [ "${keyDir}/${serviceName}" ];
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          PrivateNetwork = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectKernelLogs = true;
          ProtectControlGroups = true;
          ProtectClock = true;
          ProtectHostname = true;
          ProtectProc = "invisible";
          RestrictAddressFamilies = "none";
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [
            "@system-service"
            "~@privileged"
            "~@resources"
          ];
          ExecStart = extractScript serviceName source;
        }
        // source.serviceConfig or { };
      };
    in
    {
      config = {
        users.groups = lib.genAttrs (map (serviceName: "${serviceName}-api") (lib.attrNames sources)) (
          _: { }
        );

        # keep long-running apps out of <app>-api group so they can't plant symlinks for LoadCredential
        systemd.tmpfiles.rules = [
          "d ${keyDir} 0755 root root -"
        ]
        ++ map (serviceName: "d ${keyDir}/${serviceName} 2770 root ${serviceName}-api -") (
          lib.attrNames sources
        );

        systemd.services = lib.mapAttrs' (
          serviceName: source: lib.nameValuePair "${serviceName}-api" (mkUnit serviceName source)
        ) sources;
      };
    };
}
