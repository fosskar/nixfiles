{ nixfiles, ... }:
{
  networking.networkmanager.ensureProfiles.profiles."home" = {
    # beat the dhcp profile nm generates from iwd's known network for the same ssid
    connection.autoconnect-priority = 10;
    ipv4 = {
      method = "manual";
      address1 = "${nixfiles.hosts.laptop.lan}/24,${nixfiles.hosts.router.lan}";
      dns = "${nixfiles.hosts.router.lan};";
    };
    ipv6.method = "auto";
  };
}
