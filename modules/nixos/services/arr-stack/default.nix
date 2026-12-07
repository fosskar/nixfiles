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
    in
    {
      config = {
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
                "APPS_${key}_OAUTH_GROUPS" = "arr,admin";
                "APPS_${key}_PATH_ALLOW" = "^/(api|feed).*";
              }
            ) arrApps
          )
        );
      };
    };
}
