{
  # unmanaged hardware appliances; clan-core ignores regular .nix files in machines/
  nixfiles.hosts = {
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
}
