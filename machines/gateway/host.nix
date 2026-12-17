{ nixfiles, ... }:
{
  nixfiles.hosts.gateway = {
    wan = "138.201.155.21";
    wan6 = "2a01:4f8:c17:b207::1";
    features = [
      nixfiles.features.serverProfile
    ];
  };
}
