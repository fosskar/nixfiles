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
        lib.filter (app: config.services.${app}.enable) [
          "sonarr"
          "radarr"
          "prowlarr"
          "sabnzbd"
          "bazarr"
          "lidarr"
        ]
      );
      autheliaEnabled = config.services.authelia.instances.main.enable or false;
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

        services.authelia.instances.main.settings.access_control.rules =
          lib.mkIf (autheliaEnabled && arrHosts != [ ])
            (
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
