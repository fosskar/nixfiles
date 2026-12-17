{ config, ... }:
let
  nbDomain = "nb.${config.flake.domains.public}";
in
{
  nixfiles.features.netbirdServerStack = {
    exports.homepage = [
      {
        "management" = [
          {
            "NetBird" = {
              href = "https://${nbDomain}";
              icon = "sh-netbird";
              description = "vpn, mesh";
              siteMonitor = "https://${nbDomain}";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "NetBird";
        url = "https://${nbDomain}";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    # netbird 0.78 sends /oauth2/callback without the connector id suffix
    exports.authelia = _host: [
      (
        {
          config,
          pkgs,
          ...
        }:
        {
          clan.core.vars.generators.netbird-oidc = {
            files = {
              "client-secret" = { };
              "client-secret-hash" = {
                owner = "authelia-main";
                group = "authelia-main";
                restartUnits = [ "authelia-main.service" ];
              };
            };
            runtimeInputs = [
              pkgs.pwgen
              pkgs.authelia
            ];
            script = ''
              SECRET=$(pwgen -s 64 1)
              echo -n "$SECRET" > "$out/client-secret"
              authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/client-secret-hash"
            '';
          };

          # dex reads name/email/groups from id_token for jwt group sync
          services.authelia.instances.main.settings.identity_providers.oidc.claims_policies.netbird.id_token =
            [
              "name"
              "email"
              "preferred_username"
              "groups"
            ];

          services.authelia.instances.main.settings.identity_providers.oidc.clients = [
            {
              client_id = "netbird";
              client_name = "NetBird";
              client_secret = "{{ secret \"${
                config.clan.core.vars.generators.netbird-oidc.files."client-secret-hash".path
              }\" }}";
              consent_mode = "implicit";
              authorization_policy = "users";
              require_pkce = true;
              pkce_challenge_method = "S256";
              redirect_uris = [
                "https://${nbDomain}/oauth2/callback"
                "https://${nbDomain}/oauth2/logout/callback"
              ];
              scopes = [
                "openid"
                "profile"
                "email"
                "groups"
              ];
              claims_policy = "netbird";
            }
          ];
        }
      )
    ];

    nixos.disabledModules = [
      "services/networking/netbird/server.nix"
      "services/networking/netbird/management.nix"
      "services/networking/netbird/signal.nix"
    ];
  };
}
