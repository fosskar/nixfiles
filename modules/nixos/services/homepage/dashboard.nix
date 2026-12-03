{
  flake.modules.nixos.homepage =
    { flake-self, lib, ... }:
    let
      sansFont = flake-self.themes.${flake-self.theme}.fonts.sans;
    in
    {
      services.homepage-dashboard = {
        settings.quicklaunch = {
          searchDescriptions = true;
          provider = "custom";
          url = "https://search.${flake-self.domains.local}/search?q=";
          # phones have no keyboard to start quicklaunch by typing
          mobileButtonPosition = "bottom-right";
        };

        # sections come from the apply in homepage.nix; bookmark groups take
        # a tab the same way
        settings.layout = [
          # two groups per row: apps | tools, management | monitoring
          { apps.tab = "Apps"; }
          { tools.tab = "Apps"; }
          { management.tab = "Apps"; }
          { monitoring.tab = "Apps"; }
          { admin.tab = "Admin"; }
          { "arr-stack".tab = "Admin"; }
          # the beszel module's machine tiles; machines.nix renders the tab over them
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

        # tiles the cross-host collector can't provide: external non-NixOS devices and local-only endpoints
        services = [
          {
            "admin" = [
              {
                "OpenWrt Router" = {
                  href = "https://${flake-self.router.lan}";
                  icon = "sh-openwrt";
                  description = "router, network";
                };
              }
              {
                "OpenWrt AP" = {
                  href = "https://${flake-self.ap.lan}";
                  icon = "sh-openwrt";
                  description = "wifi, access point";
                };
              }
              {
                "AdGuard Home" = {
                  href = "http://${flake-self.router.lan}:8080";
                  icon = "sh-adguard-home";
                  description = "dns, ad blocking";
                };
              }
              {
                # no siteMonitor: JetKVM HA sits in lan (192.168.10.30) and the
                # router firewall rejects srv -> lan traffic from nixbox
                "JetKVM HA" = {
                  href = "http://jetkvm-ha.lan";
                  icon = "sh-jetkvm";
                  description = "kvm, remote console";
                };
              }
              {
                "JetKVM nixworker" = {
                  href = "http://${flake-self.devices.jetkvmNixworker}";
                  icon = "sh-jetkvm";
                  description = "kvm, remote console";
                  siteMonitor = "http://${flake-self.devices.jetkvmNixworker}";
                };
              }
              {
                # no siteMonitor: this is nixbox's own BMC on the shared NIC, and
                # the host cannot reach it (no ping, no tcp) although the LAN can
                "Nixbox BMC" = {
                  href = "https://${flake-self.devices.nixboxBmc}";
                  icon = "mdi-server-network";
                  description = "ipmi, remote console";
                };
              }
            ];
          }
          {
            "tools" = [
              {
                "HP Printer" = {
                  href = "http://${flake-self.devices.printer}";
                  icon = "hp.svg";
                  description = "print, scan";
                };
              }
            ];
          }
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
              url = "https://search.${flake-self.domains.local}/search?q=";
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

        # mkBefore keeps base glass tokens/styles and the accent switcher ahead
        # of machines.{css,js}
        customJS = lib.mkBefore (builtins.readFile ./dashboard.js);
        customCSS = lib.mkBefore ''
          :root { --font-sans: "${sansFont}"; }
          ${builtins.readFile ./dashboard.css}
        '';
      };
    };
}
