# Zyxel NWA50AX Pro AP, dumb AP mode
# static ip: 192.168.10.2, gateway: 192.168.10.1 (main router)
{ flake-self, ... }:
{
  imports = [
    ../../profiles/common.nix
    ../../profiles/roaming.nix
  ];

  host = "192.168.10.2";
  hostname = "openwrt-ap";
  beszelTokenSecret = "beszel_token_ap";

  roaming.radios = {
    main_2g = "radio0";
    main_5g = "radio1";
  };

  disableServices = [
    "dnsmasq"
    "firewall"
    "odhcpd"
    "radius"
  ];

  uci.settings = {
    network = {
      globals = {
        _type = "globals";
        packet_steering = "1";
      };
      device = [
        {
          _type = "device";
          name = "br-lan";
          type = "bridge";
          ports = [ "eth0" ];
        }
      ];
      lan = {
        _type = "interface";
        device = "br-lan";
        proto = "static";
        ipaddr = "192.168.10.2/24";
        gateway = flake-self.router.lan;
        dns = flake-self.router.lan;
      };
    };

    # disable DHCP because its a dumb AP, the main router will handle DHCP and routing
    dhcp.lan = {
      _type = "dhcp";
      interface = "lan";
      ignore = "1";
    };

    wireless = {
      radio0 = {
        _type = "wifi-device";
        type = "mac80211";
        path = "platform/soc/18000000.wifi";
        band = "2g";
        channel = "1";
        htmode = "HE20";
        cell_density = "1";
        country = "DE";
      };

      radio1 = {
        _type = "wifi-device";
        type = "mac80211";
        path = "platform/soc/18000000.wifi+1";
        band = "5g";
        # non-overlapping 80 MHz channel with router (ch 36)
        channel = "100";
        htmode = "HE80";
        cell_density = "1";
        country = "DE";
      };
    };
  };
}
