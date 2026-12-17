{ nixfiles, ... }:
{
  # static lan nic below; facter would run dhcp on every other nic
  hardware.facter.detected.dhcp.enable = false;

  networking = {
    hostId = "25e85037"; # zfs requires unique hostId

    useDHCP = false;
    defaultGateway = {
      address = nixfiles.hosts.router.srv;
      interface = "enp36s0f0np0";
    };
    nameservers = [ nixfiles.hosts.router.srv ];

    interfaces.enp36s0f0np0 = {
      useDHCP = false;
      ipv4.addresses = [
        {
          address = nixfiles.hosts.nixbox.lan;
          prefixLength = 24;
        }
      ];
    };
  };
}
