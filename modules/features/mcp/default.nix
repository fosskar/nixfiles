{ nixfiles, ... }:
{
  nixfiles.features.mcp = {
    includes = [
      nixfiles.features.fencr
      nixfiles.features.mcp-opencloud
      nixfiles.features.mcp-grafana
    ];
    nixos.fencr.mcpGateway.enable = true;
  };
}
