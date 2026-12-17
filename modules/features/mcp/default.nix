{ nixfiles, ... }:
{
  nixfiles.features.mcp = {
    includes = [
      nixfiles.features.fencr
      nixfiles.features.mcpOpencloud
      nixfiles.features.mcpGrafana
    ];
    nixos.fencr.mcpGateway.enable = true;
  };
}
