{ config, ... }:
let
  dnsPort = 5335;
  webPort = 5380;
  netbirdHost = "gateway.nb.${config.flake.domains.public}";
in
{
  nixfiles.features.technitium = {
    exports.homepage = [
      {
        "admin" = [
          {
            "Technitium DNS" = {
              href = "http://${netbirdHost}:${toString webPort}";
              icon = "sh-technitium";
              description = "dns, ad blocking";
              siteMonitor = "http://${netbirdHost}:${toString webPort}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "Technitium DNS";
        url = "tcp://${netbirdHost}:${toString dnsPort}";
        conditions = [ "[CONNECTED] == true" ];
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
      }
    ];

    nixos =
      # technitium reads DNS_SERVER_* only on first start, so settings are pushed via http api
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        api = "http://127.0.0.1:${toString webPort}/api";
        settings = {
          dnsServerDomain = netbirdHost;
          # own port to avoid netbird (wt0:53) and resolved (127.0.0.53)
          dnsServerLocalEndPoints = "0.0.0.0:${toString dnsPort},[::]:${toString dnsPort}";
          webServiceLocalAddresses = "0.0.0.0,[::]";
          webServiceHttpPort = toString webPort;
          dnsServerEnableCheckForUpdate = "false";
          recursion = "UseSpecifiedNetworkACL";
          recursionNetworkACL = "100.116.0.0/16,127.0.0.0/8,::1";
          forwarders = "false";
          dnssecValidation = "true";
          enableBlocking = "true";
          blockingType = "NxDomain";
          blockListUpdateIntervalHours = "24";
          # mirrors openwrt/devices/router/files/adguardhome.yaml; leading ! is allow list
          blockListUrls = lib.concatStringsSep "," [
            "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/tif.medium.txt"
            "https://adguardteam.github.io/HostlistsRegistry/assets/filter_51.txt"
            "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/doh.txt"
            "!https://adguardteam.github.io/HostlistsRegistry/assets/filter_45.txt"
          ];
          logQueries = "false";
          maxStatFileDays = "365";
        };
        settingsArgs = lib.concatMapStringsSep " " (
          name: "--data-urlencode ${lib.escapeShellArg "${name}=${settings.${name}}"}"
        ) (lib.attrNames settings);
      in
      {
        config = {
          services.technitium-dns-server.enable = true;

          clan.core.vars.generators.technitium = {
            files."admin-password" = { };
            runtimeInputs = [ pkgs.pwgen ];
            script = ''
              pwgen -s 48 1 | tr -d '\n' > "$out/admin-password"
            '';
          };

          systemd.services.technitium-dns-server = {
            environment.DNS_SERVER_ADMIN_PASSWORD_FILE = "%d/admin-password";
            serviceConfig.LoadCredential = [
              "admin-password:${config.clan.core.vars.generators.technitium.files."admin-password".path}"
            ];
          };

          systemd.services.technitium-configure = {
            description = "apply declared technitium settings through its api";
            after = [ "technitium-dns-server.service" ];
            requires = [ "technitium-dns-server.service" ];
            wantedBy = [ "multi-user.target" ];
            path = [
              pkgs.curl
              pkgs.jq
            ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              DynamicUser = true;
              LoadCredential = [
                "admin-password:${config.clan.core.vars.generators.technitium.files."admin-password".path}"
              ];
            };
            script = ''
              set -euo pipefail
              # pass secrets via files, not argv (/proc/<pid>/cmdline)
              umask 077
              password_file="$CREDENTIALS_DIRECTORY/admin-password"

              ready=0
              for _ in $(seq 1 60); do
                if curl -sf -o /dev/null "http://127.0.0.1:${toString webPort}/"; then
                  ready=1
                  break
                fi
                sleep 1
              done
              if [ "$ready" -ne 1 ]; then
                echo "technitium did not become ready within 60s" >&2
                exit 1
              fi

              login() {
                curl -sf --data-urlencode user=admin --data-urlencode "$1" "${api}/user/login" \
                  | jq -r 'select(.status == "ok") | "Authorization: Bearer \(.token)"'
              }

              login "pass@$password_file" > /tmp/auth.header
              if [ ! -s /tmp/auth.header ]; then
                login pass=admin > /tmp/auth.header
                if [ ! -s /tmp/auth.header ]; then
                  echo "cannot log in with the declared or the default admin password" >&2
                  exit 1
                fi
                curl -sf -H @/tmp/auth.header \
                  --data-urlencode pass=admin --data-urlencode "newPass@$password_file" \
                  "${api}/user/changePassword" | jq -e '.status == "ok"' >/dev/null
                echo "admin password set from clan vars"
              fi

              curl -sf -H @/tmp/auth.header ${settingsArgs} "${api}/settings/set" \
                | jq -e '.status == "ok"' >/dev/null
              curl -sf -o /dev/null -H @/tmp/auth.header "${api}/user/logout"
            '';
          };
        };
      };
  };
}
