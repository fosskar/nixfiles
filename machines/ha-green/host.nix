{ nixfiles, ... }:
{
  nixfiles.hosts.ha-green = {
    system = "aarch64-linux";
    lan = "192.168.10.50";
    features = [
      nixfiles.features.serverProfile
    ];
  };
}
