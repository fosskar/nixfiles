let
  # artcraft crafting apps share one static wasm site layout; the attr name is the repo and module name
  apps = {
    photocraft = {
      name = "PhotoCraft";
      description = "photo editor";
    };
    vectorcraft = {
      name = "VectorCraft";
      description = "vector graphics";
    };
    pdfcraft = {
      name = "PdfCraft";
      description = "pdf editor";
    };
  };

  mkCraftApp =
    serviceName:
    {
      name,
      description,
    }:
    {
      flake-self,
      pkgs,
      ...
    }:
    let
      localHost = "${serviceName}.${flake-self.domains.local}";
      site = pkgs.local."${serviceName}-web";
    in
    {
      services.homepage-dashboard.services = [
        {
          "tools" = [
            {
              ${name} = {
                href = "https://${localHost}";
                icon = "https://raw.githubusercontent.com/storytold/${serviceName}/${site.src.tag}/assets/app-icon/hicolor/128x128/apps/ai.storyteller.${serviceName}.png";
                inherit description;
                siteMonitor = "https://${localHost}";
              };
            }
          ];
        }
      ];

      services.gatus.settings.endpoints = [
        {
          inherit name;
          url = "https://${localHost}";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];

      services.caddy.virtualHosts.${localHost}.extraConfig = ''
        root * ${site}
        encode zstd gzip
        @hashed path *.wasm *.js
        header @hashed Cache-Control "public, max-age=31536000, immutable"
        header /index.html Cache-Control "no-cache"
        file_server
      '';
    };
in
{
  flake.modules.nixos = builtins.mapAttrs mkCraftApp apps;
}
