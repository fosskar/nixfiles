{ nixfiles, ... }:
{
  nixfiles.hosts.desktop = {
    lan = "192.168.10.100";
    features = [
      nixfiles.features.workstationProfile
      nixfiles.features.gaming
      nixfiles.features.noctalia
      nixfiles.features.noctalia-greeter
      nixfiles.features.yubikeyGpgSsh
      nixfiles.features.yubikeyU2f
    ];
    users.simon.features = [
      nixfiles.features.workspaceClient
      nixfiles.features.llm
      nixfiles.features.hex
      nixfiles.features.voiceAssistant
    ];
  };
}
