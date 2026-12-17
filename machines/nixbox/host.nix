{ nixfiles, ... }:
{
  nixfiles.hosts.nixbox = {
    lan = "192.168.20.200";
    features = [
      nixfiles.features.serverProfile
      nixfiles.features.convertx
    ];
  };
}
