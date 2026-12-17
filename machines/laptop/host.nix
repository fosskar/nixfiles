{ nixfiles, ... }:
{
  nixfiles.hosts.laptop = {
    lan = "192.168.10.150";
    features = [
      nixfiles.features.laptopProfile
      nixfiles.features.noctalia
      nixfiles.features.noctalia-greeter
      nixfiles.features.yubikeyGpgSsh
      nixfiles.features.yubikeyU2f
    ];
    users.simon.features = [
      nixfiles.features.workspaceClient
      nixfiles.features.llm
      nixfiles.features.hex
    ];
  };
}
