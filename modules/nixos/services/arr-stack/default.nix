{
  flake.modules.nixos.arrStack =
    {
      flake-self,
      config,
      lib,
      ...
    }:
    let
      mediaRoot = "/tank/media";
      arrApps = lib.filter (app: config.services.${app}.enable) [
        "sonarr"
        "radarr"
        "prowlarr"
        "sabnzbd"
        "bazarr"
        "lidarr"
      ];

      # shared usenet provider credentials (kept under generator name "sabnzbd"
      # to reuse existing persisted clan vars across sabnzbd and weaver)
      usenetServers = [
        "primary"
        "secondary"
      ];
      usenetServerFields = {
        host = "hostname, e.g. news.example.com";
        username = "login username";
        password = "login password";
      };
      usenetSecretNames = lib.concatMap (
        server: map (field: "${server}-${field}") (lib.attrNames usenetServerFields)
      ) usenetServers;
    in
    {
      config = {
        clan.core.vars.generators.sabnzbd = {
          files = lib.genAttrs usenetSecretNames (_: {
            owner = lib.mkIf config.services.sabnzbd.enable "sabnzbd";
            restartUnits = [
              "weaver.service"
            ]
            ++ lib.optional config.services.sabnzbd.enable "sabnzbd.service";
          });
          prompts = lib.listToAttrs (
            lib.concatMap (
              server:
              lib.mapAttrsToList (
                field: hint:
                lib.nameValuePair "${server}-${field}" {
                  persist = true;
                  type = if field == "password" then "hidden" else "line";
                  description = "${server} usenet provider ${hint}";
                }
              ) usenetServerFields
            ) usenetServers
          );
        };

        users.groups.media = { };

        # setgid: subdirs the apps create inherit group media, so UMask 0002
        # alone does not have to carry group ownership
        systemd.tmpfiles.rules = map (dir: "d ${mediaRoot}/${dir} 2775 root media -") [
          "books"
          "books/audiobooks"
          "books/ebooks"
          "movies"
          "music"
          "podcasts"
          "tv"
          "downloads"
          "downloads/incomplete"
          "downloads/complete"
        ];

        services.tinyauth.settings = lib.mkIf (config.services.tinyauth.enable && arrApps != [ ]) (
          lib.mkMerge (
            map (
              app:
              let
                key = lib.toUpper app;
              in
              {
                "APPS_${key}_CONFIG_DOMAIN" = "${app}.${flake-self.domains.local}";
                "APPS_${key}_OAUTH_GROUPS" = "admin";
                "APPS_${key}_PATH_ALLOW" = "^/(api|feed).*";
              }
            ) arrApps
          )
        );
      };
    };
}
