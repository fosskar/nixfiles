{ nixfiles, ... }:
{
  nixfiles.features.mcp = {
    includes = [ nixfiles.features.fencr ];
    nixos.fencr.mcpGateway.enable = true;
  };
}
