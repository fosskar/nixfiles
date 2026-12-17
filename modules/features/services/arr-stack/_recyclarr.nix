{
  nixfiles.features.arr-stack.nixos =
    { config, lib, ... }:
    let
      enabledApps = lib.filter (app: config.services.${app}.enable) [
        "sonarr"
        "radarr"
      ];
      apiUnits = map (app: "${app}-api.service") enabledApps;
    in
    {
      config = {
        services.recyclarr = {
          enable = true;
          schedule = "weekly";
          configuration =
            lib.optionalAttrs config.services.sonarr.enable {
              sonarr.series = {
                base_url = "http://127.0.0.1:${toString config.services.sonarr.settings.server.port}";
                api_key._secret = "/run/arr-api-keys/sonarr/api-key";
                delete_old_custom_formats = true;
                quality_definition.type = "series";
                # silo and jellyfin match a series by the id in its folder name
                media_naming.series = "jellyfin-tvdb";
                quality_profiles = [
                  {
                    trash_id = "72dae194fc92bf828f32cde7744e51a1"; # WEB-1080p
                    reset_unmatched_scores.enabled = true;
                  }
                  {
                    trash_id = "c4cadd6b35b95f62c3d47a408e53e2f7"; # WEB-2160p (Combined)
                    reset_unmatched_scores.enabled = true;
                  }
                ];
                # block DV-only (green/purple on non-DV clients); keep SDR WEB
                custom_formats = [
                  {
                    trash_ids = [
                      "9b27ab6498ec0f31a3353992e19434ca" # DV (w/o HDR fallback)
                    ];
                    assign_scores_to = [ { name = "WEB-2160p (Combined)"; } ];
                  }
                ];
              };
            }
            // lib.optionalAttrs config.services.radarr.enable {
              radarr.movies = {
                base_url = "http://127.0.0.1:${toString config.services.radarr.settings.server.port}";
                api_key._secret = "/run/arr-api-keys/radarr/api-key";
                delete_old_custom_formats = true;
                quality_definition.type = "movie";
                quality_profiles = [
                  {
                    trash_id = "9ca12ea80aa55ef916e3751f4b874151"; # Remux + WEB 1080p
                    reset_unmatched_scores.enabled = true;
                  }
                  {
                    trash_id = "d1d310673359205736b4b84acd5ea8c8"; # Remux 2160p (Combined)
                    reset_unmatched_scores.enabled = true;
                  }
                ];
                # block DV-only and SDR remux/bluray; keep SDR WEB
                custom_formats = [
                  {
                    trash_ids = [
                      "923b6abef9b17f937fab56cfcf89e1f1" # DV (w/o HDR fallback)
                      "25c12f78430a3a23413652cbd1d48d77" # SDR (no WEBDL)
                    ];
                    assign_scores_to = [ { name = "Remux 2160p (Combined)"; } ];
                  }
                ];
              };
            };
        };

        # wait for api keyfiles (used by LoadCredential) and keep rendered config.yml 0600/0700
        systemd.services.recyclarr = {
          after = apiUnits;
          wants = apiUnits;
          serviceConfig = {
            UMask = "0077";
            StateDirectoryMode = "0700";
          };
        };
      };
    };
}
