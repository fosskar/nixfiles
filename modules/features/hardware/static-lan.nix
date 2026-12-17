{
  nixfiles.features.static-lan.configure =
    {
      interface ? null,
      networkmanager ? null,
      wifi ? false,
    }:
    {
      nixos =
        {
          config,
          lib,
          nixfiles,
          ...
        }:
        let
          hostName = config.networking.hostName;
          host = nixfiles.hosts.${hostName};
          lan =
            if host.lan == null then
              throw "nixfiles.features.static-lan: nixfiles.hosts.${hostName}.lan is not set"
            else
              host.lan;
          gatewayIp =
            if lib.hasPrefix "192.168.20." lan then nixfiles.hosts.router.srv else nixfiles.hosts.router.lan;
        in
        if (interface == null) == (networkmanager == null) then
          throw "nixfiles.features.static-lan (${hostName}): set exactly one of `interface` or `networkmanager`"
        else if interface != null then
          {
            # static lan nic below; facter would run dhcp on every other nic
            hardware.facter.detected.dhcp.enable = false;

            networking = {
              useDHCP = false;
              nameservers = [ gatewayIp ];
              defaultGateway = {
                address = gatewayIp;
                inherit interface;
              };

              interfaces.${interface} = {
                useDHCP = false;
                ipv4.addresses = [
                  {
                    address = lan;
                    prefixLength = 24;
                  }
                ];
              };
            };
          }
        else
          {
            networking.networkmanager.ensureProfiles.profiles.${networkmanager} = {
              connection =
                if wifi then
                  {
                    # beat the dhcp profile nm generates from iwd's known network for the same ssid
                    autoconnect-priority = 10;
                  }
                else
                  {
                    id = networkmanager;
                    type = "ethernet";
                    autoconnect = true;
                  };
              ipv4 = {
                method = "manual";
                address1 = "${lan}/24,${gatewayIp}";
                dns = "${gatewayIp};";
              };
              ipv6.method = "auto";
            };
          };
    };
}
