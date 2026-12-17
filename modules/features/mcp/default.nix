{ nixfiles, ... }:
{
  nixfiles.features.mcp = {
    includes = [ nixfiles.features.fencr ];
    nixos.fencr.mcpGateway.enable = true;
    configure =
      {
        opencloudAccounts ? { },
      }:
      {
        nixos.nixfiles.mcpOpencloud.accounts = opencloudAccounts;
      };
  };
}
