# forward-auth shim for *.nx3.eu delegating to authelia so all apps share one passkey rp id
{ nixfiles, ... }:
let
  serviceName = "auth";
  localHost = "${serviceName}.${nixfiles.domains.local}";
in
{
  nixfiles.features.tinyauth = {
    exports.gatus = [
      {
        name = "Tinyauth";
        url = "https://${localHost}/api/healthz";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        pkgs,
        ...
      }:
      let
        publicAuthHost = "auth.${nixfiles.domains.public}";
        listenAddress = "127.0.0.1";
        listenPort = 9092;
        listenUrl = "http://${listenAddress}:${toString listenPort}";
        vars = config.clan.core.vars.generators.tinyauth;
      in
      {
        clan.core.vars.generators.tinyauth = {
          files = {
            "oauth-client-secret".restartUnits = [
              "tinyauth.service"
              "pocket-id-provision.service"
            ];
            "oauth-client-secret-hash" = {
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
            authelia crypto hash generate pbkdf2 --password "$SECRET" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
            echo -n "$SECRET" > "$out/oauth-client-secret"
          '';
        };

        services.authelia.instances.main.settings.identity_providers.oidc.clients = [
          {
            client_id = "tinyauth";
            client_name = "Tinyauth";
            client_secret = "{{ secret \"${vars.files."oauth-client-secret-hash".path}\" }}";
            consent_mode = "implicit";
            authorization_policy = "users";
            require_pkce = true;
            pkce_challenge_method = "S256";
            redirect_uris = [ "https://${localHost}/api/oauth/callback/authelia" ];
            scopes = [
              "openid"
              "profile"
              "email"
              "groups"
            ];
          }
        ];

        local.pocket-id.clients.tinyauth = {
          name = "Tinyauth";
          launchURL = "https://${localHost}";
          logoUrl = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/png/tinyauth.png";
          allowedGroups = [
            "user"
            "admin"
          ];
          callbackURLs = [ "https://${localHost}/api/oauth/callback/authelia" ];
          secretFile = vars.files."oauth-client-secret".path;
        };

        services.tinyauth = {
          enable = true;
          settings = {
            APPURL = "https://${localHost}";
            LABELPROVIDER = "none";
            SERVER_ADDRESS = listenAddress;
            SERVER_PORT = listenPort;
            ANALYTICS_ENABLED = false;

            AUTH_SECURECOOKIE = true;
            # 30 days, matching authelia's session expiration
            AUTH_SESSIONEXPIRY = 2592000;
            AUTH_TRUSTEDPROXIES = "127.0.0.1/32,::1/128";

            OAUTH_AUTOREDIRECT = "authelia";
            OAUTH_PROVIDERS_AUTHELIA_CLIENTID = "tinyauth";
            OAUTH_PROVIDERS_AUTHELIA_CLIENTSECRETFILE = "/run/credentials/tinyauth.service/oauth-client-secret";
            OAUTH_PROVIDERS_AUTHELIA_AUTHURL = "https://${publicAuthHost}/api/oidc/authorization";
            OAUTH_PROVIDERS_AUTHELIA_TOKENURL = "https://${publicAuthHost}/api/oidc/token";
            OAUTH_PROVIDERS_AUTHELIA_USERINFOURL = "https://${publicAuthHost}/api/oidc/userinfo";
            OAUTH_PROVIDERS_AUTHELIA_REDIRECTURL = "https://${localHost}/api/oauth/callback/authelia";
            OAUTH_PROVIDERS_AUTHELIA_SCOPES = "openid,profile,email,groups";
            OAUTH_PROVIDERS_AUTHELIA_NAME = "Authelia";
            OAUTH_PROVIDERS_AUTHELIA_CLAIMS_USERNAME = "preferred_username";
            OAUTH_PROVIDERS_AUTHELIA_CLAIMS_EMAIL = "email";
            OAUTH_PROVIDERS_AUTHELIA_CLAIMS_NAME = "name";
            OAUTH_PROVIDERS_AUTHELIA_CLAIMS_GROUPS = "groups";
          };
        };

        systemd.services.tinyauth.serviceConfig.LoadCredential = [
          "oauth-client-secret:${vars.files."oauth-client-secret".path}"
        ];

        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          header {
            Strict-Transport-Security "max-age=31536000; includeSubDomains"
            X-Content-Type-Options "nosniff"
            X-Frame-Options "SAMEORIGIN"
            X-Robots-Tag "noindex, nofollow, nosnippet, noarchive"
            X-Download-Options "noopen"
            X-Permitted-Cross-Domain-Policies "none"
          }
          reverse_proxy ${listenUrl}
        '';
      };
  };
}
