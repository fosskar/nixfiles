{ nixfiles, ... }:
{
  nixfiles.features.arr-stack.includes.arr-stack = {
    audiobookshelf = true;
    bookorbit = true;
    droppedneedle = true;
    readmeabook = true;
    scryer = true;
    shelfmark = true;
    weaver = true;
  };

  nixfiles.features.arr-stack.nixos =
    {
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

      # kept under "sabnzbd" generator to reuse persisted clan vars for sabnzbd and weaver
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

        # setgid so app-created subdirs inherit group media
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
                "APPS_${key}_CONFIG_DOMAIN" = "${app}.${nixfiles.domains.local}";
                "APPS_${key}_OAUTH_GROUPS" = "admin";
                "APPS_${key}_PATH_ALLOW" = "^/(api|feed).*";
              }
            ) arrApps
          )
        );
      };
    };
}
