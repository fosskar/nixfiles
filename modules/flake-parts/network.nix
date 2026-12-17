{ config, lib, ... }:
let
  inherit (config.nixfiles) hosts;
  subnet = ip: lib.concatStringsSep "." (lib.init (lib.splitString "." ip));
  isStationaryLan =
    name:
    let
      host = hosts.${name} or null;
    in
    host != null && host.lan != null && !host.roaming;
in
{
  options.nixfiles = {
    domains = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
    };

    lanAddress = lib.mkOption {
      type = lib.types.raw;
    };

    netbirdHost = lib.mkOption {
      type = lib.types.raw;
    };
  };

  config.nixfiles = {
    domains = {
      local = "nx3.eu";
      public = "fosskar.eu";
      acmeEmail = "letsencrypt.unpleased904@passmail.net";
    };

    # Direct LAN IP when both hosts are stationary on the home LAN and target is in srv (router blocks srv -> lan).
    lanAddress =
      from: to:
      if
        isStationaryLan from && isStationaryLan to && subnet hosts.${to}.lan == subnet hosts.router.srv
      then
        hosts.${to}.lan
      else
        null;

    netbirdHost =
      clanLib: exports: machine:
      let
        nbExports = lib.attrValues (
          clanLib.selectExports (
            scope: scope.serviceName == "netbird" && scope.machineName == machine
          ) exports
        );
        nbHosts = lib.concatMap (
          e: map (h: h.plain) (lib.filter (h: h ? plain) (e.peer.hosts or [ ]))
        ) nbExports;
      in
      if nbHosts != [ ] then lib.head nbHosts else null;

    # unmanaged hardware appliances; hosts entries only carry addresses and dashboard tiles
    hosts = {
      jetkvm-ha = {
        class = "device";
        clan = false;

        exports.homepage = [
          {
            "admin" = [
              {
                # no siteMonitor: srv -> lan traffic from nixbox is blocked by router firewall
                "JetKVM HA" = {
                  href = "http://jetkvm-ha.lan";
                  icon = "sh-jetkvm";
                  description = "kvm, remote console";
                };
              }
            ];
          }
        ];
      };

      jetkvm-nixworker = {
        class = "device";
        clan = false;
        lan = "192.168.20.211";

        exports.homepage = host: [
          {
            "admin" = [
              {
                "JetKVM nixworker" = {
                  href = "http://${host.lan}";
                  icon = "sh-jetkvm";
                  description = "kvm, remote console";
                  siteMonitor = "http://${host.lan}";
                };
              }
            ];
          }
        ];
      };

      nixbox-bmc = {
        class = "device";
        clan = false;
        lan = "192.168.20.205";

        exports.homepage = host: [
          {
            "admin" = [
              {
                # no siteMonitor: nixbox cannot reach its own BMC on the shared NIC
                "Nixbox BMC" = {
                  href = "https://${host.lan}";
                  icon = "mdi-server-network";
                  description = "ipmi, remote console";
                };
              }
            ];
          }
        ];
      };

      printer = {
        class = "device";
        clan = false;
        lan = "192.168.10.153";

        exports.homepage = host: [
          {
            "tools" = [
              {
                "HP Printer" = {
                  href = "http://${host.lan}";
                  icon = "hp.svg";
                  description = "print, scan";
                };
              }
            ];
          }
        ];
      };
    };
  };
}
