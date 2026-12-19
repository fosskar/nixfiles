{
  nixfiles.features.mcp = {
    includes.fencr = true;
    nixos.fencr.mcpGateway.enable = true;
  };
}
