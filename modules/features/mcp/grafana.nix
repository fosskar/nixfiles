_: {
  nixfiles.features.mcpGrafana.nixos =
    {
      config,
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      vars = config.clan.core.vars.generators.mcp-grafana;
      # omit cloud-only tools and image renderer; loki tools drive victorialogs
      enabledTools = [
        "search"
        "datasource"
        "prometheus"
        "loki"
        "alerting"
        "dashboard"
        "folder"
        "navigation"
        "annotations"
      ];
    in
    {
      clan.core.vars.generators.mcp-grafana = {
        prompts.token = {
          description = "Grafana service account token for the MCP gateway";
          type = "hidden";
          persist = true;
        };
        files.token.secret = true;
        script = ''
          cp "$prompts/token" "$out/token"
        '';
      };

      fencr.mcpGateway.servers.grafana = {
        command = [
          "${pkgs.writeShellScript "grafana-mcp-start" ''
            export GRAFANA_SERVICE_ACCOUNT_TOKEN_FILE="$CREDENTIALS_DIRECTORY/token"
            exec ${lib.getExe pkgs.mcp-grafana} \
              -t stdio \
              -enabled-tools ${lib.concatStringsSep "," enabledTools}
          ''}"
        ];
        # dashboards and datasources are provisioned from this repo
        hiddenTools = [
          "update_dashboard"
          "create_datasource"
          "update_datasource"
        ];
        outbound = [ "${flake-self.hosts.nixbox.lan}/32" ];
      };

      systemd.services."fencr-mcp-backend-grafana@" = {
        environment.GRAFANA_URL = "https://grafana.${flake-self.domains.local}";
        serviceConfig.LoadCredential = [ "token:${vars.files.token.path}" ];
      };
    };
}
