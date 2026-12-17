{ nixfiles, ... }:
{
  nixfiles.hosts.laptop = {
    lan = "192.168.10.150";
    features = [
      nixfiles.features.laptopProfile
    ];
    users.simon.features = [
      nixfiles.features.workspaceClient
    ];
  };
}
