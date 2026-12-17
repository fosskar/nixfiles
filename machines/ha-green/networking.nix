{ nixfiles, ... }:
{
  # static lan nic below; facter would run dhcp on every other nic
  hardware.facter.detected.dhcp.enable = false;

  networking = {
    useDHCP = false;
    nameservers = [ nixfiles.hosts.router.lan ];
    defaultGateway = {
      address = nixfiles.hosts.router.lan;
      interface = "end0";
    };

    interfaces.end0 = {
      useDHCP = false;
      ipv4.addresses = [
        {
          address = nixfiles.hosts.ha-green.lan;
          prefixLength = 24;
        }
      ];
    };
  };
}
