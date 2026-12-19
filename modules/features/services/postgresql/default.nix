{ lib, ... }:
{
  nixfiles.features.postgresql = {
    nixos =
      { lib, pkgs, ... }:
      {
        services.postgresql = {
          package = pkgs.postgresql_18;

          # sized for SSD postgres hosts (<1 GB DBs, ZFS ARC / page cache handles the rest)
          settings = {
            shared_buffers = lib.mkDefault "2GB";
            effective_cache_size = lib.mkDefault "16GB";
            maintenance_work_mem = lib.mkDefault "512MB";
            work_mem = lib.mkDefault "16MB";
            random_page_cost = lib.mkDefault 1.1;
          };
        };
      };

    exports.grafana = [
      {
        dashboards = [
          {
            name = "postgresql";
            folder = "Database";
            options.path = ./postgresql.dashboard.json;
          }
        ];
        alerts = lib.importJSON ./postgresql.alerts.json;
      }
    ];
  };
}
