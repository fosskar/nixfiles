{
  nixfiles.features.mcp = {
    includes.fencr = true;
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
