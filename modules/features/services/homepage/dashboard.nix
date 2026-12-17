{ nixfiles, ... }:
{
  nixfiles.features.homepage.nixos =
    { lib, ... }:
    let
      sansFont = nixfiles.features.theme.meta.active.fonts.sans;
    in
    {
      services.homepage-dashboard = {
        settings.quicklaunch = {
          searchDescriptions = true;
          provider = "custom";
          url = "https://search.${nixfiles.domains.local}/search?q=";
          mobileButtonPosition = "bottom-right";
        };

        settings.layout = [
          { apps.tab = "Apps"; }
          { tools.tab = "Apps"; }
          { management.tab = "Apps"; }
          { monitoring.tab = "Apps"; }
          { admin.tab = "Admin"; }
          { "arr-stack".tab = "Admin"; }
          {
            machines = {
              tab = "Machines";
              style = "row";
              header = false;
            };
          }
          { "NixOS".tab = "Bookmarks"; }
          { "Home Manager".tab = "Bookmarks"; }
          { "Clan".tab = "Bookmarks"; }
          { "Code".tab = "Bookmarks"; }
          { "Community".tab = "Bookmarks"; }
          { "DNS Management".tab = "Bookmarks"; }
          { "Hosting".tab = "Bookmarks"; }
        ];

        bookmarks = [
          {
            "NixOS" = [
              {
                "NixOS Search" = [
                  {
                    icon = "sh-nixos";
                    href = "https://search.nixos.org";
                  }
                ];
              }
              {
                "Nixpkgs Repo" = [
                  {
                    icon = "sh-github-light";
                    href = "https://github.com/NixOS/nixpkgs";
                  }
                ];
              }
            ];
          }
          {
            "Home Manager" = [
              {
                "Home Manager Search" = [
                  {
                    icon = "sh-nixos";
                    href = "https://home-manager-options.extranix.com";
                  }
                ];
              }
              {
                "Home Manager Repo" = [
                  {
                    icon = "sh-github-light";
                    href = "https://github.com/nix-community/home-manager";
                  }
                ];
              }
            ];
          }
          {
            "Clan" = [
              {
                "Clan Docs" = [
                  {
                    icon = "mdi-book-open-variant";
                    href = "https://docs.clan.lol/";
                  }
                ];
              }
              {
                "Clan Search" = [
                  {
                    icon = "mdi-magnify";
                    href = "https://docs.clan.lol/option-search/";
                  }
                ];
              }
              {
                "Clan Repo" = [
                  {
                    icon = "sh-gitea";
                    href = "https://git.clan.lol/clan/clan-core/";
                  }
                ];
              }
              {
                "Clan Forge" = [
                  {
                    icon = "sh-gitea";
                    href = "https://git.clan.lol";
                  }
                ];
              }
            ];
          }
          {
            "Code" = [
              {
                "GitHub" = [
                  {
                    icon = "sh-github-light";
                    href = "https://github.com";
                  }
                ];
              }
              {
                "Tangled" = [
                  {
                    icon = "mdi-source-branch";
                    href = "https://tangled.org";
                  }
                ];
              }
              {
                "geninf" = [
                  {
                    icon = "sh-gitea";
                    href = "https://git.geninf.io";
                  }
                ];
              }
            ];
          }
          {
            "Community" = [
              {
                "personal.computer" = [
                  {
                    icon = "sh-discourse";
                    href = "https://personal.computer/";
                  }
                ];
              }
              {
                "Radicle Zulip" = [
                  {
                    icon = "sh-zulip";
                    href = "https://radicle.zulipchat.com/";
                  }
                ];
              }
            ];
          }
          {
            "DNS Management" = [
              {
                "deSEC" = [
                  {
                    icon = "mdi-dns";
                    href = "https://desec.io/domains";
                  }
                ];
              }
              {
                "inwx" = [
                  {
                    icon = "mdi-domain";
                    href = "https://www.inwx.de/en/";
                  }
                ];
              }
            ];
          }
          {
            "Hosting" = [
              {
                "Hetzner" = [
                  {
                    icon = "sh-hetzner";
                    href = "https://accounts.hetzner.com";
                  }
                ];
              }
            ];
          }
        ];

        widgets = [
          {
            search = {
              provider = "custom";
              url = "https://search.${nixfiles.domains.local}/search?q=";
              target = "_blank";
            };
          }
          {
            datetime = {
              locale = "de";
              format = {
                dateStyle = "short";
                timeStyle = "short";
                hour12 = false;
              };
            };
          }
        ];

        # mkBefore keeps base styles/scripts ahead of machines.{css,js}
        customJS = lib.mkBefore (builtins.readFile ./dashboard.js);
        customCSS = lib.mkBefore ''
          :root { --font-sans: "${sansFont}"; }
          ${builtins.readFile ./dashboard.css}
        '';
      };
    };
}
