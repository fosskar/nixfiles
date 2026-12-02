# GL.iNet GL-MT6000 (flint 2), main router
{
  lib,
  flake-self,
  ...
}:
let
  inherit (flake-self) hosts router;
  apIp = "192.168.10.2";

  mkGuestWifi = device: {
    _type = "wifi-iface";
    inherit device;
    network = "gst";
    mode = "ap";
    ssid = "@wifi_ssid_guest@";
    encryption = "sae-mixed";
    key = "@wifi_password_guest@";
    isolate = "1";
  };

  mkDnsRedirect =
    {
      name,
      src,
      dest,
      dest_ip,
      family,
    }:
    {
      _type = "redirect";
      target = "DNAT";
      inherit
        name
        src
        dest
        dest_ip
        family
        ;
      proto = [
        "tcp"
        "udp"
      ];
      src_dip = "!${dest_ip}";
      src_dport = "53";
      dest_port = "53";
    };

  # allow DHCP and DNS on isolated VLANs whose zone input policy is REJECT
  vlanBaseRules =
    lib.concatMapAttrs
      (zone: label: {
        "${zone}_dhcp" = {
          _type = "rule";
          name = "Allow-${label}-DHCP";
          src = zone;
          proto = "udp";
          dest_port = "67-68";
          target = "ACCEPT";
        };
        "${zone}_dns" = {
          _type = "rule";
          name = "Allow-${label}-DNS";
          src = zone;
          proto = [
            "udp"
            "tcp"
          ];
          dest_port = "53";
          target = "ACCEPT";
        };
      })
      {
        iot = "IoT";
        gst = "Gst";
        srv = "Srv";
      };

  # A records for statically addressed machines (flake.hosts). They take no
  # DHCPv4 lease, so <name>.lan would otherwise only resolve to odhcpd's AAAA.
  staticDomains = lib.listToAttrs (
    map
      (
        name:
        lib.nameValuePair (lib.replaceStrings [ "-" ] [ "_" ] name) {
          _type = "domain";
          inherit name;
          ip = hosts.${name}.lan;
        }
      )
      [
        "nixbox"
        "nixworker"
        "desktop"
        "laptop"
        "ha-green"
      ]
  );
in
{
  imports = [
    ../../profiles/common.nix
    ../../profiles/roaming.nix
  ];

  host = router.lan;
  hostname = "openwrt";
  beszelTokenSecret = "beszel_token_router";
  beszelFingerprint = "32f86d38424a556cc5f03c92beed4f9691450e62ed6d9169";

  roaming.radios = {
    main_2g = "radio0";
    main_5g = "radio1";
  };

  packages = [
    "adguardhome"
    "irqbalance"
    "telegraf-full"

    "unbound-daemon"
    "unbound-control"
    "unbound-control-setup"
    "luci-app-unbound"

    "sqm-scripts"
    "luci-app-sqm"

    "zram-swap"
  ];

  files = {
    # 0600 matches the unbound package's own copies
    "/etc/unbound/unbound_srv.conf" = {
      source = ./files/unbound_srv.conf;
      mode = "0600";
      restart = [ "unbound" ];
    };
    "/etc/unbound/unbound_ext.conf" = {
      source = ./files/unbound_ext.conf;
      mode = "0600";
      restart = [ "unbound" ];
    };
    "/etc/crontabs/root" = {
      source = ./files/crontabs-root;
      restart = [ "cron" ];
    };
    "/etc/telegraf.conf" = {
      source = ./files/telegraf.conf;
      restart = [ "telegraf" ];
    };
    "/etc/sysctl.d/99-hardening.conf" = {
      source = ./files/sysctl-hardening.conf;
      restart = [ "sysctl" ];
    };
    "/usr/bin/netboot-update" = {
      source = ./files/netboot-update;
      mode = "0755";
    };
    "/etc/sysupgrade.conf" = ./files/sysupgrade.conf;
  };

  uci = {
    exclusive = [ "sqm" ];

    delete = [
      "firewall.iot_icmpv6"
      "firewall.iot_dhcpv6"
    ];

    settings = {
      irqbalance.irqbalance = {
        _type = "irqbalance";
        enabled = "1";
      };

      network = {
        globals = {
          _type = "globals";
          packet_steering = "2";
          ula_prefix = "fd8a:2e59:7bfd::/48";
        };
        device = [
          {
            _type = "device";
            name = "br-lan";
            type = "bridge";
            ports = [
              "lan2"
              "lan3"
              "lan4"
              "lan5"
            ];
          }
          {
            _type = "device";
            name = "br-srv";
            type = "bridge";
            ports = [ "lan1" ];
          }
          {
            _type = "device";
            name = "br-iot";
            type = "bridge";
          }
          {
            _type = "device";
            name = "br-gst";
            type = "bridge";
          }
        ];
        lan = {
          _type = "interface";
          device = "br-lan";
          proto = "static";
          ipaddr = "${router.lan}/24";
          ip6addr = "fd8a:2e59:7bfd::1/64";
          ip6assign = "64";
        };
        wan = {
          _type = "interface";
          device = "eth1";
          proto = "pppoe";
          username = "@pppoe_username@";
          password = "@pppoe_password@";
          ipv6 = "auto";
          peerdns = "0";
          dns = "127.0.0.1";
        };
        iot = {
          _type = "interface";
          device = "br-iot";
          proto = "static";
          ipaddr = "192.168.50.1/24";
        };
        gst = {
          _type = "interface";
          device = "br-gst";
          proto = "static";
          ipaddr = "192.168.30.1/24";
        };
        srv = {
          _type = "interface";
          device = "br-srv";
          proto = "static";
          ipaddr = "${router.srv}/24";
          ip6addr = "fd8a:2e59:7bfd:20::1/64";
          ip6assign = "64";
        };
      };

      wireless = {
        radio0 = {
          _type = "wifi-device";
          type = "mac80211";
          path = "platform/soc/18000000.wifi";
          band = "2g";
          channel = "11";
          htmode = "HE20";
          cell_density = "1";
          country = "DE";
        };
        # IoT wifi: hidden, 2.4GHz only, separate network
        iot = {
          _type = "wifi-iface";
          device = "radio0";
          network = "iot";
          mode = "ap";
          ssid = "@wifi_ssid_iot@";
          encryption = "psk2";
          key = "@wifi_password_iot@";
          hidden = "1";
          isolate = "1";
        };
        gst_2g = mkGuestWifi "radio0";

        radio1 = {
          _type = "wifi-device";
          type = "mac80211";
          path = "platform/soc/18000000.wifi+1";
          band = "5g";
          # non-DFS 40 MHz block (36+40); AP uses 44+48 so neither overlaps nor hits airport radar
          channel = "36";
          htmode = "HE40";
          cell_density = "1";
          country = "DE";
        };
        gst_5g = mkGuestWifi "radio1";
      };

      dhcp = staticDomains // {
        dnsmasq = [
          {
            _type = "dnsmasq";
            domainneeded = "1";
            localise_queries = "1";
            rebind_protection = "1";
            rebind_localhost = "1";
            local = "/lan/";
            domain = "lan";
            expandhosts = "1";
            cachesize = "0"; # unbound handles DNS caching
            readethers = "1";
            leasefile = "/tmp/dhcp.leases";
            localservice = "1";
            ednspacket_max = "1232";
            port = "54"; # adguard uses 53
            noresolv = "1";
            notinterface = [ "wan" ];
            # --- netboot.xyz PXE ---
            enable_tftp = "1";
            tftp_root = "/srv/tftp";
            dhcp_boot = "netboot.xyz.efi";
          }
        ];
        lan = {
          _type = "dhcp";
          interface = "lan";
          # starts at .160 so dynamic leases never collide with static hosts (.50, .100, .150)
          start = "160";
          limit = "90";
          leasetime = "12h";
          dhcpv4 = "server";
          dhcpv6 = "server";
          ra = "server";
          ra_flags = [
            "managed-config"
            "other-config"
          ];
          dhcp_option = [
            "3,${router.lan}"
            "6,${router.lan}"
            "15,lan"
          ];
          dns = "fd8a:2e59:7bfd::1";
        };
        iot = {
          _type = "dhcp";
          interface = "iot";
          start = "100";
          limit = "150";
          leasetime = "12h";
          dhcp_option = [ "6,192.168.50.1" ];
        };
        gst = {
          _type = "dhcp";
          interface = "gst";
          start = "100";
          limit = "150";
          leasetime = "2h";
          dhcp_option = [ "6,192.168.30.1" ];
        };
        srv = {
          _type = "dhcp";
          interface = "srv";
          start = "100";
          limit = "50";
          leasetime = "12h";
          dhcp_option = [ "6,${router.srv}" ];
          dhcpv4 = "server";
          dhcpv6 = "server";
          ra = "server";
          ra_flags = [
            "managed-config"
            "other-config"
          ];
          dns = "fd8a:2e59:7bfd:20::1";
        };

        nixbox_bmc = {
          _type = "host";
          name = "nixbox-bmc";
          ip = "192.168.20.205";
          mac = "9C:6B:00:A9:15:CC";
        };
        openwrt_ap = {
          _type = "host";
          name = "openwrt-ap";
          ip = apIp;
          mac = "64:DD:68:37:2A:32";
        };
        printer = {
          _type = "host";
          name = "HPF4DB54";
          ip = "192.168.10.153";
          mac = "E0:73:E7:F4:DB:55";
        };
        tl_sg108pe = {
          _type = "host";
          name = "tl-sg108pe";
          ip = "192.168.10.10";
          mac = "DC:62:79:90:0E:B2";
        };
        jetkvm_ha = {
          _type = "host";
          name = "jetkvm-ha";
          ip = "192.168.10.30";
          mac = "30:52:53:0A:4F:32";
        };
        lgtv = {
          _type = "host";
          name = "lgtv";
          ip = "192.168.10.154";
          mac = "04:09:86:54:2C:B0";
        };
        jetkvm_nixworker = {
          _type = "host";
          name = "jetkvm-nixworker";
          ip = "192.168.20.211";
          mac = "30:52:53:02:BF:49";
        };
      };

      # clients → AdGuard (:53, filtering) → unbound (:5335, recursive + cache) → authoritative servers
      #                                       └─ local names → dnsmasq (:54, DHCP + local DNS)
      unbound = {
        ub_main = {
          _type = "unbound";
          enabled = "1";
          dhcp_link = "dnsmasq";
          extended_stats = "1";
          listen_port = "5335";
          num_threads = "2"; # /usr/lib/unbound/unbound.sh caps any value above 1 to 2
          recursion = "aggressive";
          resource = "large";
          ttl_min = "60";
          unbound_control = "2";
          validator = "1";
          query_minimize = "1";
          iface_trig = "wan";
        };
      };

      # flow offloading is kept off in firewall.defaults so CAKE sees every packet accurately.
      # exclusive, so the package default sqm.eth1 is deleted too.
      sqm.queue = [
        {
          _type = "queue";
          enabled = "1";
          # on eth1 cake sees PPPoE frames, so nat, per-host fairness and ack-filter do nothing
          interface = "pppoe-wan";
          download = "260000";
          upload = "45000";
          qdisc = "cake";
          script = "piece_of_cake.qos";
          linklayer = "ethernet";
          # pppoe-wan packets lack the 8-byte PPPoE+PPP header that eth1 counted; 44 + 8 keeps the same accounting
          overhead = "52";
          linklayer_advanced = "1";
          tcMPU = "84";
          qdisc_advanced = "1";
          squash_dscp = "0";
          squash_ingress = "0";
          iqdisc_opts = "nat dual-dsthost ingress";
          eqdisc_opts = "nat dual-srchost ack-filter";
        }
      ];

      firewall = vlanBaseRules // {
        defaults = [
          {
            _type = "defaults";
            synflood_protect = "1";
            input = "REJECT";
            output = "ACCEPT";
            forward = "REJECT";
          }
        ];
        zone = [
          {
            _type = "zone";
            name = "wan";
            network = [ "wan" ];
            input = "REJECT";
            output = "ACCEPT";
            forward = "DROP";
            masq = "1";
            mtu_fix = "1";
          }
          {
            _type = "zone";
            name = "lan";
            network = [ "lan" ];
            input = "ACCEPT";
            output = "ACCEPT";
            forward = "ACCEPT";
          }
          {
            _type = "zone";
            name = "srv";
            network = [ "srv" ];
            input = "REJECT";
            output = "ACCEPT";
            forward = "REJECT";
          }
          {
            _type = "zone";
            name = "iot";
            network = [ "iot" ];
            input = "REJECT";
            output = "ACCEPT";
            forward = "REJECT";
            # hide LAN client IPs from IoT devices and keep subnet-picky IoT APIs working
            masq = "1";
          }
          {
            _type = "zone";
            name = "gst";
            network = [ "gst" ];
            input = "REJECT";
            output = "ACCEPT";
            forward = "REJECT";
          }
        ];
        forwarding = [
          {
            _type = "forwarding";
            src = "lan";
            dest = "wan";
          }
          {
            _type = "forwarding";
            src = "iot";
            dest = "wan";
          }
          {
            _type = "forwarding";
            src = "lan";
            dest = "iot";
          }
          {
            _type = "forwarding";
            src = "srv";
            dest = "wan";
          }
          {
            _type = "forwarding";
            src = "lan";
            dest = "srv";
          }
          {
            _type = "forwarding";
            src = "gst";
            dest = "wan";
          }
        ];
        # intercept all port-53 DNS traffic not already targeting AdGuard Home so
        # clients with hardcoded resolvers still go through AdGuard filtering
        redirect = map mkDnsRedirect [
          {
            name = "force dns interception";
            src = "lan";
            dest = "lan";
            dest_ip = router.lan;
            family = "ipv4";
          }
          {
            name = "force dns interception - iot";
            src = "iot";
            dest = "lan";
            dest_ip = router.lan;
            family = "ipv4";
          }
          {
            name = "force dns interception - srv";
            src = "srv";
            dest = "srv";
            dest_ip = router.srv;
            family = "ipv4";
          }
          {
            name = "force dns interception - gst";
            src = "gst";
            dest = "lan";
            dest_ip = router.lan;
            family = "ipv4";
          }
          {
            name = "force dns interception v6";
            src = "lan";
            dest = "lan";
            dest_ip = "fd8a:2e59:7bfd::1";
            family = "ipv6";
          }
          {
            name = "force dns interception - srv v6";
            src = "srv";
            dest = "srv";
            dest_ip = "fd8a:2e59:7bfd:20::1";
            family = "ipv6";
          }
        ];
        block_dot = {
          _type = "rule";
          name = "Block-DoT-Bypass";
          src = "*";
          dest = "wan";
          proto = [
            "tcp"
            "udp"
          ];
          dest_port = "853";
          target = "REJECT";
        };
        srv_ssh_router = {
          _type = "rule";
          name = "Allow-Srv-SSH-Router";
          src = "srv";
          proto = "tcp";
          dest_port = "22";
          target = "ACCEPT";
        };
        srv_ssh_ap = {
          _type = "rule";
          name = "Allow-Srv-SSH-AP";
          src = "srv";
          dest = "lan";
          dest_ip = apIp;
          proto = "tcp";
          dest_port = "22";
          target = "ACCEPT";
        };
        srv_telegraf = {
          _type = "rule";
          name = "Allow-Srv-Telegraf";
          src = "srv";
          proto = "tcp";
          dest_port = "9273";
          target = "ACCEPT";
        };
        srv_homeassistant = {
          _type = "rule";
          name = "Allow-Srv-HomeAssistant";
          src = "srv";
          dest = "lan";
          dest_ip = hosts.ha-green.lan;
          proto = "tcp";
          dest_port = "8123";
          target = "ACCEPT";
        };
        srv_icmpv6 = {
          _type = "rule";
          # NDP runs over ICMPv6; without this the router rejects neighbor
          # advertisements from srv hosts and all their IPv6 dies (IPv4
          # survives because ARP is not IP and bypasses the firewall).
          name = "Allow-Srv-ICMPv6";
          src = "srv";
          proto = "icmp";
          family = "ipv6";
          limit = "1000/sec";
          target = "ACCEPT";
        };
        srv_dhcpv6 = {
          _type = "rule";
          name = "Allow-Srv-DHCPv6";
          src = "srv";
          proto = "udp";
          dest_port = "547";
          family = "ipv6";
          target = "ACCEPT";
        };
        iot_mqtt = {
          _type = "rule";
          name = "Allow-IoT-MQTT-HomeAssistant";
          src = "iot";
          dest = "lan";
          dest_ip = hosts.ha-green.lan;
          proto = "tcp";
          dest_port = "1883";
          target = "ACCEPT";
        };
        block_lgtv = {
          _type = "rule";
          # LG telemetry uses hardcoded IPs/DoH; DNS filtering alone insufficient.
          # MAC-based so block survives IP changes; covers v4+v6.
          name = "Block-LG-TV-WAN";
          src = "lan";
          src_mac = "04:09:86:54:2C:B0";
          dest = "wan";
          proto = "all";
          target = "REJECT";
        };
      };
    };
  };
}
