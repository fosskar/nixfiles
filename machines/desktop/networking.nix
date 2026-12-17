{ nixfiles, ... }:
{
  networking = {
    networkmanager.ensureProfiles.profiles."lan" = {
      connection = {
        id = "lan";
        type = "ethernet";
        autoconnect = true;
      };
      ipv4 = {
        method = "manual";
        address1 = "${nixfiles.hosts.desktop.lan}/24,${nixfiles.hosts.router.lan}";
        dns = "${nixfiles.hosts.router.lan};";
      };
      ipv6.method = "auto";
    };
  };
}
