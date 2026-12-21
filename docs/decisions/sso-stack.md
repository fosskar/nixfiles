# authelia + lldap + tinyauth over pocket-id, kanidm, and the enterprise idps

this repo runs [authelia](https://www.authelia.com) (oidc provider on `auth.fosskar.eu`) backed by [lldap](https://github.com/lldap/lldap) (user directory) and [tinyauth](https://tinyauth.app) (oidc-backed forward-auth shim on `auth.nx3.eu`) on nixbox.

scope: the whole identity stack (oidc provider, proxy forward-auth, and user store) decided as one composition. reverse proxy choice is separate (see [reverse-proxy.md](reverse-proxy.md)).

## why tinyauth sits beside authelia

originally authelia handled both oidc (`auth.fosskar.eu`) and caddy `forward_auth` (`auth.nx3.eu`) in one daemon. that worked, but browsers bind webauthn passkeys to the domain (rp id) and cannot share cookies across root domains (`nx3.eu` vs `fosskar.eu`). running two authelia portal domains meant enrolling passkeys twice per device and maintaining two separate login sessions.

moving `*.nx3.eu` forward-auth to tinyauth as an oidc client of `auth.fosskar.eu` removes `auth.nx3.eu` from authelia:

- every app (internal forward-auth and oidc alike) authenticates through one url (`auth.fosskar.eu`) and one passkey rp id.
- forward-auth checks stay local on nixbox using tinyauth's `nx3.eu` session cookie; it only redirects to `auth.fosskar.eu` when the 30-day session expires.
- forward-auth is now decoupled from the idp, so swapping authelia for another oidc provider later requires changing only tinyauth's upstream urls and secret.

## the core claim

with forward-auth decoupled into tinyauth, the idp choice comes down to declarative client provisioning, household user management, and compatibility with the existing ~21 oidc clients:

1. **config-file driven, so nix-declarative.** client registrations, secret hashes, authorization policies, claims policies, and custom token lifespans are rendered from nix. the `{{ secret }}` template + pbkdf2-hash design pairs with `clan vars`: a generator produces the client secret, hashes it for authelia, and hands the plaintext to the consuming service. plaintext never enters the nix store, and a machine rebuilds from zero with `clan vars generate` and no admin ui clicking.
2. **single issuer url + flexible per-client quirks.** opencloud registers four public clients (`OpenCloudWeb`, `OpenCloudDesktop`, `OpenCloudAndroid`, `OpenCloudIOS`) behind one shared `OC_OIDC_ISSUER` and needs a `1y` refresh-token lifespan. immich maps admin vs user roles via a custom claim expression. older clients (`nixbot`, `garage-ui`) omit pkce. authelia handles all of these in one flat config without workarounds.
3. **web ui for household user admin.** lldap gives a simple browser ui for creating/editing family accounts and groups, while keeping personal identity state out of git.

## where declarative ends (on purpose)

"fully declarative" would be an overclaim. the boundary:

- **declarative (nix, in repo):** oidc clients (~21 across the service modules), secret hashes, authorization policies, claims policies, tinyauth per-app group acls, session/2fa config.
- **runtime state (deliberately):** users, groups, passwords, passkeys, totp secrets. lldap holds the directory, authelia's sqlite holds credentials and opaque subs. this keeps family members' personal data out of the nix store and git, and lets the household be managed through lldap's web ui instead of commits.

machine config is code; human identity is state. that split is a design choice, not a gap.

## alternatives

| criterion           | authelia + lldap + tinyauth             | kanidm + tinyauth                                     | pocket-id + tinyauth                             | authentik                          | keycloak             | zitadel              |
| ------------------- | --------------------------------------- | ----------------------------------------------------- | ------------------------------------------------ | ---------------------------------- | -------------------- | -------------------- |
| oidc provider       | yes                                     | yes                                                   | yes                                              | yes                                | yes                  | yes                  |
| forward-auth        | tinyauth (1 oidc client)                | tinyauth (1 oidc client)                              | tinyauth (1 oidc client)                         | built-in (embedded outpost)        | via middleware       | via middleware       |
| declarative clients | yes (nix -> yaml, pbkdf2 hash)          | yes (`services.kanidm.provision` + `basicSecretFile`) | yes (`local.pocket-id` -> v3.2.0 api reconciler) | partial (blueprints applied to db) | no (db, ui/api)      | no (db, ui/api)      |
| user management     | lldap web ui                            | self-service web ui; admin crud is cli-heavy          | built-in web ui                                  | built-in ui                        | built-in ui          | built-in ui          |
| passkeys            | yes, plus password+totp fallback        | yes, passkey-first with password+totp fallback        | passkey-only (email otp fallback only)           | yes                                | yes                  | yes                  |
| policy / claims     | claims policies, expressions, lifespans | `scopeMaps`, `claimMaps`, account session policies    | group access, manual custom claims               | full, via db objects               | full, via db objects | full, via db objects |
| weight              | 4 units (authelia, lldap, redis, tiny)  | 2 units (kanidm, tinyauth)                            | 2 units (pocket-id, tinyauth)                    | django + postgres + redis + worker | jvm + postgres       | go + postgres        |

why each loses (for now):

- **kanidm + tinyauth**: now the closest rival and strictly lighter (2 units instead of 4, no redis, no lldap, and `kanidmWithSecretProvisioning` supports `basicSecretFile` without pbkdf2 hashing and `overwriteMembers = false` so persons stay runtime state). evaluated side-by-side on nixbox until pocket-id replaced that instance in 2026-12. what holds back a cutover today:
  - per-client issuer urls (`/oauth2/openid/<client_id>`) and lowercase client ids clash with opencloud's single `OC_OIDC_ISSUER` across four clients and need verification with desktop/mobile sync + long-lived refresh tokens.
  - admin user and group management is cli-driven rather than a web ui like lldap.
  - cutting over 21 live clients means relinking stored oidc `sub` uuids (nixbot, immich, continuwuity, opencloud, vaultwarden) and re-enrolling household passkeys/totp on `idm.fosskar.eu`.
- **pocket-id + tinyauth**: cleanest household web ui. pocket-id v3.2.0 accepts caller-supplied client secrets via `POST /api/admin/clients/:id/secrets`, so `local.pocket-id` + `pocket-id-provision.service` now reconciles all oidc clients side-by-side on `idm.fosskar.eu` from the existing `clan vars` plaintext secrets. passkey-only still removes the password+totp fallback (email otp fallback only).
- **authentik / keycloak / zitadel**: enterprise-shaped. multi-tenancy, scim, admin delegation: problems this network does not have, paid for with heavy runtimes and db-managed client state.

## in-use features that a replacement must cover

- forward-auth over the arr stack, sabnzbd, victoriametrics, vaultwarden `/admin`, llama.cpp web ui, and lldap via caddy `(tinyauth)` + tinyauth per-app group acls
- `groups` claim in `id_token` (grafana, garage-ui, shelfmark, opencloud, home assistant, netbird)
- custom `immich_role` claim (`admin` vs `user`)
- long-lived refresh tokens for opencloud desktop/mobile (`1y`) and hermes (`1w`), plus `1M`/`3M` browser sessions
- confidential clients without pkce (`nixbot`, `garage-ui`)

## accepted tradeoffs

- **sso is a single point of failure on nixbox.** authelia, lldap, redis, and tinyauth run on one host with no ha story. nixbox down means login is down for every service on every machine, including everything behind forward-auth. accepted: the same host already carries most of the services being protected.
- **4 units instead of 2.** keeping authelia + lldap + redis alongside tinyauth trades two extra lightweight daemons for avoiding a 21-client migration and opencloud single-issuer friction.

## re-evaluate when

- opencloud desktop/mobile works cleanly against the side-by-side kanidm instance (single client or multi-issuer support + acceptable refresh-token lifetime) and the cli admin workflow feels worth dropping lldap + redis + authelia, or
- a clean migration window justifies relinking `sub` uuids and re-enrolling household credentials on kanidm.

## repo wiring

- `modules/features/services/authelia.nix`: authelia oidc provider (`auth.fosskar.eu`), secrets generator, shared `groups_in_id_token` policy, `users`/`admins` authorization policies, session, regulation, 2fa
- `modules/features/services/lldap.nix`: directory, `LoadCredential` secrets, backup state, homepage tile
- `modules/features/services/tinyauth.nix`: `*.nx3.eu` forward-auth shim (`auth.nx3.eu` -> `auth.fosskar.eu` via oidc)
- `modules/features/services/caddy/caddy.nix`: `(tinyauth)` forward-auth snippet imported per vhost
- `modules/features/services/pocket-id.nix`: side-by-side pocket-id feature (`nixfiles.features.pocket-id`, enabled on `nixbox` at `idm.fosskar.eu`) with `local.pocket-id` options, `exports.pocket-id` collector, and `pocket-id-provision.service` reconciling groups and oidc clients against `STATIC_API_KEY`; it replaced the kanidm evaluation module in 2026-12
- per-service oidc clients and tinyauth acls: each feature module registers its own client + secret generator or `services.tinyauth.settings.APPS_*` entry (feature-owned integration)
