{ nixfiles, ... }:
{
  nixfiles.hosts.nixworker = {
    lan = "192.168.20.210";
    features = [
      nixfiles.features.serverProfile
    ];
    users.simon.features = [
      nixfiles.features.workspaceHost
      nixfiles.features.llm
      nixfiles.features.sand
    ];
  };
}
