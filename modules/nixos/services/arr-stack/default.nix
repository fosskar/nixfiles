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
      # authelia matches a "*" only as the leftmost label, so "sonarr.*" never matched
      arrHosts = map (app: "${app}.${flake-self.domains.local}") (
        [
          "sonarr"
          "radarr"
          "prowlarr"
          "sabnzbd"
        ]
        ++ lib.optional config.services.bazarr.enable "bazarr"
        ++ lib.optional config.services.lidarr.enable "lidarr"
      );
      autheliaEnabled = config.services.authelia.instances.main.enable or false;
    in
    {
      config = {
        users.groups.media = { };

        systemd.tmpfiles.rules = [
          # setgid: subdirs the apps create inherit group media, so UMask 0002
          # alone does not have to carry group ownership
          "d ${mediaRoot}/books 2775 root media -"
          "d ${mediaRoot}/books/audiobooks 2775 root media -"
          "d ${mediaRoot}/books/ebooks 2775 root media -"
          "d ${mediaRoot}/movies 2775 root media -"
          "d ${mediaRoot}/music 2775 root media -"
          "d ${mediaRoot}/podcasts 2775 root media -"
          "d ${mediaRoot}/tv 2775 root media -"
          "d ${mediaRoot}/downloads 2775 root media -"
          "d ${mediaRoot}/downloads/incomplete 2775 root media -"
          "d ${mediaRoot}/downloads/complete 2775 root media -"
        ];

        # media consumers must not start (and write into the empty mountpoint
        # dir on the ephemeral root) unless the media mount is up. prowlarr,
        # recyclarr, and seerr only talk to APIs and stay out of this list.
        systemd.services =
          lib.genAttrs
            (
              [
                "sonarr"
                "radarr"
                "sabnzbd"
                "audiobookshelf"
                "droppedneedle"
              ]
              ++ lib.optional config.services.bazarr.enable "bazarr"
              ++ lib.optional config.services.jellyfin.enable "jellyfin"
              ++ lib.optional config.services.lidarr.enable "lidarr"
              ++ lib.optional config.services.navidrome.enable "navidrome"
            )
            (_: {
              unitConfig.RequiresMountsFor = [ mediaRoot ];
            });

        services.authelia.instances.main.settings.access_control.rules = lib.mkIf autheliaEnabled (
          lib.mkBefore [
            {
              domain = arrHosts;
              policy = "bypass";
              resources = [
                "^/api.*"
                "^/feed.*"
              ];
            }
            {
              domain = arrHosts;
              subject = [ "group:admin" ];
              policy = "one_factor";
            }
            {
              domain = arrHosts;
              policy = "deny";
            }
          ]
        );
      };
    };
}
