{
  nixfiles.features.homepage.nixos =
    {
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "home";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 8082;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      icons = pkgs.runCommand "homepage-icons" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
        mkdir $out
        cp ${../../../../docs/logo/logo.svg} $out/favicon.svg
        rsvg-convert -w 192 -h 192 $out/favicon.svg -o $out/icon-192.png
        rsvg-convert -w 512 -h 512 $out/favicon.svg -o $out/icon-512.png
      '';
    in
    {
      # dedup same-named sections across modules (gethomepage yaml does not) and sort tiles
      options.services.homepage-dashboard.services = lib.mkOption {
        apply =
          groups:
          let
            entries = lib.concatMap (
              g: lib.concatMap (section: map (tile: { inherit section tile; }) g.${section}) (lib.attrNames g)
            ) groups;
            tileName = tile: lib.toLower (lib.head (lib.attrNames tile));
            sorted = tiles: lib.sort (a: b: tileName a < tileName b) tiles;
          in
          lib.mapAttrsToList (section: items: {
            ${section} = sorted (map (i: i.tile) items);
          }) (lib.groupBy (e: e.section) entries);
      };

      config.services.homepage-dashboard = {
        enable = true;
        inherit listenPort;
        openFirewall = false;
        allowedHosts = localHost;

        settings = {
          title = "home-lab dashboard";
          favicon = "/favicon.svg";
          startUrl = "https://${localHost}";
          hideErrors = true;
          pwa = {
            icons = [
              {
                src = "/icon-192.png";
                type = "image/png";
                sizes = "192x192";
              }
              {
                src = "/icon-512.png";
                type = "image/png";
                sizes = "512x512";
              }
            ];
            shortcuts = [
              {
                name = "Apps";
                url = "/#apps";
              }
              {
                name = "Admin";
                url = "/#admin";
              }
              {
                name = "Machines";
                url = "/#machines";
              }
              {
                name = "Bookmarks";
                url = "/#bookmarks";
              }
            ];
          };
          # dashboard.css is dark-only glass; pin theme so the switcher can't break it
          theme = "dark";
          color = "slate";
          headerStyle = "clean";
          iconStyle = "theme";
          hideVersion = true;
          disableUpdateCheck = true;
          disableIndexing = true;
          statusStyle = "dot";
        };
      };

      # the next.js standalone server binds HOSTNAME, else 0.0.0.0
      config.systemd.services.homepage-dashboard.environment.HOSTNAME = listenAddress;

      config.services.caddy.virtualHosts.${localHost}.extraConfig = ''
        @icons path /favicon.svg /icon-192.png /icon-512.png
        handle @icons {
          root * ${icons}
          file_server
        }
        handle {
          reverse_proxy ${listenUrl}
        }
      '';
    };
}
