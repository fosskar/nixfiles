{ flake-self, ... }:
{
  # facter would force DHCP=yes; hetzner only serves ipv4 over dhcp
  hardware.facter.detected.dhcp.enable = false;

  # hetzner requires static ipv6 (no dhcpv6/slaac)
  systemd.network.networks."40-enp1s0" = {
    matchConfig.Name = "enp1s0";
    networkConfig.DHCP = "ipv4";
    address = [ "${flake-self.hosts.gateway.wan6}/64" ];
    routes = [ { Gateway = "fe80::1"; } ];
  };
}
