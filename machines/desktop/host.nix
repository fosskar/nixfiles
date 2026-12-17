{ nixfiles, ... }:
{
  nixfiles.hosts.desktop = {
    lan = "192.168.10.100";
    features = [
      nixfiles.features.workstationProfile
      nixfiles.features.gaming
    ];
    users.simon.features = [
      nixfiles.features.workspaceClient
    ];
  };
}
