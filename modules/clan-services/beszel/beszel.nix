{ nixfiles, ... }:
{
  flake.clan.modules.beszel =
    { clanLib, ... }:
    {
      manifest.name = "beszel";
      manifest.description = "beszel hub + agents with declarative systems config";
      manifest.readme = builtins.readFile ./README.md;
      manifest.exports.inputs = [ "peer" ];
      manifest.constraints.roles.server = {
        minMachines = 1;
        maxMachines = 1;
      };

      roles.server = {
        description = "beszel hub server";

        interface =
          { lib, ... }:
          {
            options.monitors = lib.mkOption {
              type = lib.types.listOf (
                lib.types.submodule {
                  options = {
                    system = lib.mkOption {
                      type = lib.types.str;
                      description = "system whose agent runs the probe";
                    };
                    target = lib.mkOption {
                      type = lib.types.str;
                      description = "host or address to probe; a full url for http";
                    };
                    protocol = lib.mkOption {
                      type = lib.types.enum [
                        "icmp"
                        "tcp"
                        "http"
                        "dns"
                      ];
                      description = "probe type";
                    };
                    port = lib.mkOption {
                      type = lib.types.nullOr lib.types.port;
                      default = null;
                      description = "target port; tcp only";
                    };
                    interval = lib.mkOption {
                      type = lib.types.ints.between 1 3600;
                      default = 60;
                      description = "seconds between probes";
                    };
                  };
                }
              );
              default = [ ];
              description = "network monitors; monitors missing from this list are deleted when the hub starts";
            };

            options.extraSystems = lib.mkOption {
              type = lib.types.listOf (
                lib.types.submodule {
                  options = {
                    name = lib.mkOption {
                      type = lib.types.str;
                      description = "system name shown in beszel";
                    };
                    host = lib.mkOption {
                      type = lib.types.str;
                      description = "agent host or address";
                    };
                    port = lib.mkOption {
                      type = lib.types.port;
                      default = 45876;
                      description = "agent listen port";
                    };
                    icon = lib.mkOption {
                      type = lib.types.str;
                      default = "mdi-server-network";
                      description = "homepage icon for the machines tab";
                    };
                  };
                }
              );
              default = [ ];
              description = "agents outside clan; systems missing from config.yml are deleted on hub restart";
            };
          };

        perInstance =
          {
            exports,
            roles,
            settings,
            ...
          }:
          {
            nixosModule =
              {
                config,
                lib,
                pkgs,
                ...
              }:
              let
                clientMachines = lib.attrNames (roles.client.machines or { });
                beszelPort = 8090;
                beszelDomain = "beszel.${nixfiles.domains.local}";

                beszelClientSystems = map (
                  machine:
                  let
                    clientSettings = roles.client.machines.${machine}.settings;
                  in
                  {
                    name = machine;
                    host =
                      if clientSettings.host != null then
                        clientSettings.host
                      else if machine == config.networking.hostName then
                        "127.0.0.1"
                      else
                        "${machine}.${config.clan.core.settings.domain}";
                    inherit (clientSettings) port;
                  }
                ) (lib.sort builtins.lessThan clientMachines);

                beszelSystems = beszelClientSystems ++ settings.extraSystems;

                beszelConfigYml = (pkgs.formats.yaml { }).generate "beszel-config.yml" {
                  systems = map (system: removeAttrs system [ "icon" ]) beszelSystems;
                };

                # use <machine>.<domain> for yggdrasil; skip var hosts and netbird (.nb dns usually off)
                exportedHosts =
                  machine:
                  lib.concatLists (
                    lib.mapAttrsToList (
                      key: export:
                      let
                        inherit (clanLib.parseScope key) serviceName;
                      in
                      if serviceName == "clan-core/yggdrasil" then
                        [ "${machine}.${config.clan.core.settings.domain}" ]
                      else if serviceName == "netbird" then
                        [ ]
                      else
                        map (host: host.plain) (lib.filter (host: host ? plain) (export.peer.hosts or [ ]))
                    ) (clanLib.selectExports (scope: scope.machineName == machine) exports)
                  );

                isPrivateIPv4 = host: builtins.match "(10|192\\.168|172\\.(1[6-9]|2[0-9]|3[01]))\\..*" host != null;

                # filter private lan ipv4s to routes the router forwards (lan -> srv only)
                reachableHosts =
                  agent: machine:
                  let
                    allowedLan = nixfiles.lanAddress agent machine;
                  in
                  lib.filter (host: !isPrivateIPv4 host || host == allowedLan) (exportedHosts machine);

                meshMonitors = lib.concatMap (
                  agent:
                  lib.concatMap (
                    machine:
                    map (host: {
                      system = agent;
                      target = host;
                      protocol = "icmp";
                      port = null;
                      interval = 60;
                    }) (reachableHosts agent machine)
                  ) (lib.remove agent clientMachines)
                ) clientMachines;

                beszelMonitors = lib.unique (
                  map (monitor: {
                    inherit (monitor)
                      system
                      target
                      protocol
                      interval
                      ;
                    # the hub stores 0 for non-tcp monitors
                    port = if monitor.protocol == "tcp" then monitor.port else 0;
                  }) (meshMonitors ++ settings.monitors)
                );

                beszelSuperuserEmail = "hub@${beszelDomain}";
                # readonly api user (e.g. homepage machines tab); granted per-system read access by beszel-reconcile
                beszelReaderEmail = "reader@${beszelDomain}";

                beszelDefaultAlerts = [
                  {
                    name = "Status";
                    value = 0;
                    min = 2;
                  }
                  {
                    name = "CPU";
                    value = 90;
                    min = 10;
                  }
                  {
                    name = "Memory";
                    value = 90;
                    min = 10;
                  }
                  {
                    name = "Disk";
                    value = 90;
                    min = 10;
                  }
                  {
                    name = "SystemdFailed";
                    value = 0;
                    min = 0;
                  }
                ];

                beszelApi = "http://127.0.0.1:${toString beszelPort}/api";

                # upsert takes password via argv (visible in /proc); stamp-guard it and load via LoadCredential
                beszelSuperuserUpsert = pkgs.writeShellScript "beszel-superuser-upsert" ''
                  set -eu
                  BESZEL_SUPERUSER_PASSWORD=$(${pkgs.gnused}/bin/sed -n 's/^BESZEL_SUPERUSER_PASSWORD=//p' "$CREDENTIALS_DIRECTORY/superuser-env")
                  stamp=${config.services.beszel.hub.dataDir}/beszel_data/.superuser-password.sha256
                  want=$(printf '%s' "$BESZEL_SUPERUSER_PASSWORD" | ${pkgs.coreutils}/bin/sha256sum)
                  if [ -f "$stamp" ] && [ "$(${pkgs.coreutils}/bin/cat "$stamp")" = "$want" ]; then
                    exit 0
                  fi
                  ${config.services.beszel.hub.package}/bin/beszel-hub superuser upsert \
                    ${beszelSuperuserEmail} "$BESZEL_SUPERUSER_PASSWORD"
                  printf '%s\n' "$want" > "$stamp"
                '';

                beszelReconcileConfig = pkgs.writeText "beszel-reconcile.json" (
                  builtins.toJSON {
                    api = beszelApi;
                    superuserEmail = beszelSuperuserEmail;
                    readerEmail = beszelReaderEmail;
                    defaultAlerts = beszelDefaultAlerts;
                    monitors = beszelMonitors;
                    oidc = {
                      clientId = "beszel";
                      displayName = "Pocket ID";
                      authURL = "https://auth.${nixfiles.domains.public}/authorize";
                      tokenURL = "https://auth.${nixfiles.domains.public}/api/oidc/token";
                      userInfoURL = "https://auth.${nixfiles.domains.public}/api/oidc/userinfo";
                    };
                  }
                );

                # single login avoids PocketBase's 2/3s auth rate limit
                beszelReconcileScript = pkgs.writeScript "beszel-reconcile" ''
                  #!${pkgs.python3}/bin/python3
                  import json
                  import os
                  import sys
                  import time
                  import urllib.error
                  import urllib.parse
                  import urllib.request

                  with open("${beszelReconcileConfig}", encoding="utf-8") as f:
                      cfg = json.load(f)

                  api = cfg["api"]

                  def request(method, path, body=None, token=None):
                      headers = {}
                      data = None
                      if body is not None:
                          data = json.dumps(body).encode("utf-8")
                          headers["content-type"] = "application/json"
                      if token is not None:
                          headers["Authorization"] = token
                      req = urllib.request.Request(f"{api}{path}", data=data, headers=headers, method=method)
                      with urllib.request.urlopen(req, timeout=15) as resp:
                          raw = resp.read()
                          return json.loads(raw) if raw else None

                  for _ in range(60):
                      try:
                          request("GET", "/health")
                          break
                      except (urllib.error.URLError, TimeoutError):
                          time.sleep(1)
                  else:
                      sys.exit("beszel hub did not become healthy within 60s")

                  auth_body = {
                      "identity": cfg["superuserEmail"],
                      "password": os.environ["BESZEL_SUPERUSER_PASSWORD"],
                  }
                  token = None
                  for attempt in range(5):
                      try:
                          token = request("POST", "/collections/_superusers/auth-with-password", auth_body)["token"]
                          break
                      except urllib.error.HTTPError as e:
                          if e.code in (429, 500, 502, 503, 504) and attempt < 4:
                              time.sleep(3)
                              continue
                          raise

                  # create/update reader before alerts so readonly filtering sees it
                  reader_filter = urllib.parse.quote(f"email='{cfg['readerEmail']}'", safe="")
                  reader_items = request("GET", f"/collections/users/records?perPage=1&fields=id&filter={reader_filter}", token=token)["items"]
                  reader_body = {
                      "email": cfg["readerEmail"],
                      "password": os.environ["BESZEL_READER_PASSWORD"],
                      "passwordConfirm": os.environ["BESZEL_READER_PASSWORD"],
                      "role": "readonly",
                      "verified": True,
                  }
                  if not reader_items:
                      reader_id = request("POST", "/collections/users/records", reader_body, token=token)["id"]
                  else:
                      reader_id = reader_items[0]["id"]
                      request("PATCH", f"/collections/users/records/{reader_id}", reader_body, token=token)

                  systems = request("GET", "/collections/systems/records?perPage=500&fields=id,name,users", token=token)["items"]
                  for system in systems:
                      if reader_id not in (system.get("users") or []):
                          request("PATCH", f"/collections/systems/records/{system['id']}", {"users+": reader_id}, token=token)

                  alerts = request("GET", "/collections/alerts/records?perPage=500&fields=system,user,name", token=token)["items"]
                  readonly_filter = urllib.parse.quote("role='readonly'", safe="")
                  readonly_users = {
                      u["id"]
                      for u in request("GET", f"/collections/users/records?perPage=500&fields=id&filter={readonly_filter}", token=token)["items"]
                  }
                  have_alerts = {(a["user"], a["system"], a["name"]) for a in alerts}
                  for system in systems:
                      for user_id in system.get("users") or []:
                          if user_id in readonly_users:
                              continue
                          for alert in cfg["defaultAlerts"]:
                              if (user_id, system["id"], alert["name"]) not in have_alerts:
                                  request(
                                      "POST",
                                      "/collections/alerts/records",
                                      {
                                          "user": user_id,
                                          "system": system["id"],
                                          "name": alert["name"],
                                          "value": alert["value"],
                                          "min": alert["min"],
                                      },
                                      token=token,
                                  )

                  monitors = request(
                      "GET",
                      "/collections/network_monitors/records?perPage=500&fields=id,system,target,protocol,port,interval,enabled",
                      token=token,
                  )["items"]
                  system_ids = {s["name"]: s["id"] for s in systems}
                  def mkey(m):
                      return (m["system"], m["target"], m["protocol"], m["port"] if m["protocol"] == "tcp" else 0)

                  wanted_by_key = {}
                  for w in cfg["monitors"]:
                      if w["system"] not in system_ids:
                          sys.exit(f"unknown beszel system: {w['system']}")
                      resolved = dict(w, system=system_ids[w["system"]])
                      wanted_by_key[mkey(resolved)] = resolved

                  existing_by_key = {}
                  for m in monitors:
                      k = mkey(m)
                      if k not in wanted_by_key or k in existing_by_key:
                          request("DELETE", f"/collections/network_monitors/records/{m['id']}", token=token)
                      else:
                          existing_by_key[k] = m

                  for k, w in wanted_by_key.items():
                      have = existing_by_key.get(k)
                      if have is None:
                          request("POST", "/collections/network_monitors/records", {**w, "enabled": True}, token=token)
                      elif have.get("interval") != w["interval"] or have.get("enabled") is not True:
                          request(
                              "PATCH",
                              f"/collections/network_monitors/records/{have['id']}",
                              {"interval": w["interval"], "enabled": True},
                              token=token,
                          )

                  secret_path = os.path.join(os.environ["CREDENTIALS_DIRECTORY"], "oauth-client-secret")
                  with open(secret_path, encoding="utf-8") as f:
                      oidc_secret = f.read().strip()

                  users_col = request("GET", "/collections/users", token=token)
                  oauth2 = dict(users_col.get("oauth2") or {})
                  oauth2["enabled"] = True
                  oauth2["mappedFields"] = oauth2.get("mappedFields") or {
                      "id": "",
                      "name": "name",
                      "username": "",
                      "avatarURL": "avatar",
                  }
                  oidc_cfg = cfg["oidc"]
                  desired_provider = {
                      "name": "oidc",
                      "clientId": oidc_cfg["clientId"],
                      "clientSecret": oidc_secret,
                      "authURL": oidc_cfg["authURL"],
                      "tokenURL": oidc_cfg["tokenURL"],
                      "userInfoURL": oidc_cfg["userInfoURL"],
                      "displayName": oidc_cfg["displayName"],
                      "pkce": True,
                      "extra": {},
                  }
                  other_providers = [p for p in (oauth2.get("providers") or []) if p.get("name") != "oidc"]
                  oauth2["providers"] = other_providers + [desired_provider]
                  request("PATCH", "/collections/users", {"oauth2": oauth2}, token=token)
                '';

              in
              {
                clan.core.vars.generators.beszel-oidc = {
                  files."oauth-client-secret".restartUnits = [
                    "pocket-id-provision.service"
                    "beszel-reconcile.service"
                  ];
                  files."oauth-client-secret-hash" = {
                    owner = "authelia-main";
                    group = "authelia-main";
                    restartUnits = [ "authelia-main.service" ];
                  };
                  runtimeInputs = [
                    pkgs.pwgen
                    pkgs.authelia
                  ];
                  script = ''
                    secret=$(pwgen -s 64 1)
                    authelia crypto hash generate pbkdf2 --password "$secret" | tail -1 | cut -d' ' -f2 > "$out/oauth-client-secret-hash"
                    echo -n "$secret" > "$out/oauth-client-secret"
                  '';
                };

                clan.core.vars.generators.beszel-hub-superuser = {
                  files.env = { };
                  runtimeInputs = [ pkgs.pwgen ];
                  script = ''
                    printf 'BESZEL_SUPERUSER_PASSWORD=%s\n' "$(pwgen -s 64 1)" > "$out/env"
                  '';
                };

                clan.core.vars.generators.beszel-reader = {
                  files.env = { };
                  runtimeInputs = [ pkgs.pwgen ];
                  script = ''
                    printf 'BESZEL_READER_EMAIL=%s\nBESZEL_READER_PASSWORD=%s\n' \
                      ${beszelReaderEmail} "$(pwgen -s 64 1)" > "$out/env"
                  '';
                };

                clan.core.state.beszel-hub = {
                  folders = [ "/var/backup/beszel-hub" ];
                  preBackupScript = ''
                    export PATH=${
                      lib.makeBinPath [
                        pkgs.sqlite
                        pkgs.coreutils
                      ]
                    }
                    mkdir -p /var/backup/beszel-hub
                    sqlite3 -nofollow /var/lib/private/beszel-hub/beszel_data/data.db ".backup '/var/backup/beszel-hub/data.db'"
                    sqlite3 -nofollow /var/lib/private/beszel-hub/beszel_data/auxiliary.db ".backup '/var/backup/beszel-hub/auxiliary.db'"
                  '';
                };

                services.authelia.instances.main.settings.identity_providers.oidc.clients = [
                  {
                    client_id = "beszel";
                    client_name = "Beszel";
                    client_secret = "{{ secret \"${
                      config.clan.core.vars.generators.beszel-oidc.files."oauth-client-secret-hash".path
                    }\" }}";
                    consent_mode = "implicit";
                    authorization_policy = "admins";
                    require_pkce = true;
                    pkce_challenge_method = "S256";
                    redirect_uris = [ "https://${beszelDomain}/api/oauth2-redirect" ];
                    scopes = [
                      "openid"
                      "email"
                      "profile"
                    ];
                  }
                ];

                local.pocket-id.clients.beszel = {
                  name = "Beszel";
                  launchURL = "https://${beszelDomain}";
                  icon = "sh-beszel";
                  allowedGroups = [ "admin" ];
                  callbackURLs = [ "https://${beszelDomain}/api/oauth2-redirect" ];
                  secretFile = config.clan.core.vars.generators.beszel-oidc.files."oauth-client-secret".path;
                };

                services.beszel.hub = {
                  enable = true;
                  host = "127.0.0.1";
                  port = beszelPort;
                  environment.APP_URL = "https://${beszelDomain}";
                };

                assertions = lib.concatMap (monitor: [
                  {
                    assertion = lib.elem monitor.system (map (system: system.name) beszelSystems);
                    message = "beszel: monitor ${monitor.target} runs on unknown system ${monitor.system}";
                  }
                  {
                    assertion = (monitor.protocol == "tcp") == (monitor.port != null);
                    message = "beszel: monitor ${monitor.target} needs a port for tcp and takes none otherwise";
                  }
                ]) settings.monitors;

                systemd.services.beszel-reconcile = {
                  description = "Reconcile beszel reader, default alerts, and network monitors";
                  # rerun on hub restart (when config.yml loads) and on switch changes via RemainAfterExit
                  wantedBy = [
                    "multi-user.target"
                    "beszel-hub.service"
                  ];
                  partOf = [ "beszel-hub.service" ];
                  after = [ "beszel-hub.service" ];
                  requires = [ "beszel-hub.service" ];
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                    DynamicUser = true;
                    EnvironmentFile = [
                      config.clan.core.vars.generators.beszel-hub-superuser.files.env.path
                      config.clan.core.vars.generators.beszel-reader.files.env.path
                    ];
                    LoadCredential = [
                      "oauth-client-secret:${
                        config.clan.core.vars.generators.beszel-oidc.files."oauth-client-secret".path
                      }"
                    ];
                    ExecStart = beszelReconcileScript;
                    PrivateTmp = true;
                    ProtectHome = true;
                    ProtectSystem = "strict";
                    NoNewPrivileges = true;
                  };
                };

                services.homepage-dashboard.services = [
                  {
                    "monitoring" = [
                      {
                        "Beszel" = {
                          href = "https://${beszelDomain}";
                          icon = "sh-beszel";
                          description = "machine metrics, monitoring";
                          siteMonitor = "http://127.0.0.1:${toString beszelPort}";
                        };
                      }
                    ];
                  }
                  {
                    # machines.js reads icons from these tiles; links point to hub root since record ids are hub-assigned
                    "machines" = map (system: {
                      ${system.name} = {
                        id = "machine-${system.name}";
                        href = "https://${beszelDomain}";
                        icon = system.icon or "sh-nixos";
                      };
                    }) beszelSystems;
                  }
                ];

                services.gatus.settings.endpoints = [
                  {
                    name = "Beszel";
                    url = "https://${beszelDomain}/api/health";
                    enabled = true;
                    interval = "5m";
                    conditions = [ "[STATUS] == 200" ];
                    alerts = [ { type = "matrix"; } ];
                  }
                ];

                services.caddy.virtualHosts.${beszelDomain}.extraConfig = ''
                  reverse_proxy 127.0.0.1:${toString beszelPort}
                '';

                systemd.services.beszel-hub = {
                  restartTriggers = [ beszelConfigYml ];
                  serviceConfig = {
                    LoadCredential = [
                      "superuser-env:${config.clan.core.vars.generators.beszel-hub-superuser.files.env.path}"
                    ];
                    ExecStartPre = [
                      "${pkgs.coreutils}/bin/install -Dm0644 ${beszelConfigYml} ${config.services.beszel.hub.dataDir}/beszel_data/config.yml"
                      beszelSuperuserUpsert
                    ];
                  };
                };
              };
          };
      };

      roles.client = {
        description = "beszel agent";

        interface =
          { lib, ... }:
          {
            options = {
              host = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "override host used in hub config.yml";
              };

              port = lib.mkOption {
                type = lib.types.port;
                # below ephemeral port range (32768-65535) so outbound sockets don't steal default 45876
                default = 18876;
                description = "beszel agent listen port";
              };

              sensors = lib.mkOption {
                type = lib.types.str;
                default = "";
                description = "sensors to exclude (prefix with -)";
                example = "-nct6798_cputin,-nct6798_auxtin0";
              };

              filesystem = lib.mkOption {
                type = lib.types.str;
                default = "/";
                description = "primary filesystem to monitor";
              };

              extraFilesystems = lib.mkOption {
                type = lib.types.str;
                default = "";
                description = "extra filesystems (format: /path__Label,/path2__Label2)";
                example = "/nix__Nix,/tank__Tank";
              };

              smartDevices = lib.mkOption {
                type = lib.types.str;
                default = "";
                description = "smart devices to pass to beszel agent";
              };
            };
          };

        perInstance =
          {
            settings,
            roles,
            ...
          }:
          let
            serverMachines = builtins.attrNames (roles.server.machines or { });
          in
          {
            nixosModule =
              {
                config,
                lib,
                ...
              }:
              let
                isVM = lib.any (m: m == "xen-blkfront" || m == "virtio_console") config.boot.initrd.kernelModules;
              in
              {
                clan.core.vars.generators.beszel = {
                  share = true;
                  prompts."ssh-public-key" = {
                    description = "beszel agent ssh public key for hub auth";
                    persist = true;
                  };
                  files."ssh-public-key".secret = false;
                  script = ''
                    cat "$prompts/ssh-public-key" > "$out/ssh-public-key"
                  '';
                };

                networking.firewall.interfaces.ygg.allowedTCPPorts = lib.mkIf (
                  !(builtins.elem config.networking.hostName serverMachines)
                ) [ settings.port ];

                services.beszel.agent = {
                  enable = true;
                  smartmon.enable = lib.mkDefault (!isVM);
                  environment = {
                    LISTEN = toString settings.port;
                    FILESYSTEM = settings.filesystem;
                    KEY_FILE = config.clan.core.vars.generators.beszel.files."ssh-public-key".path;
                  }
                  // lib.optionalAttrs (settings.sensors != "") {
                    SENSORS = settings.sensors;
                  }
                  // lib.optionalAttrs (settings.extraFilesystems != "") {
                    EXTRA_FILESYSTEMS = settings.extraFilesystems;
                  }
                  // lib.optionalAttrs (settings.smartDevices != "") {
                    SMART_DEVICES = settings.smartDevices;
                  }
                  // lib.optionalAttrs config.virtualisation.podman.enable {
                    DOCKER_HOST = "unix:///run/podman/podman.sock";
                  };
                };

                systemd.services.beszel-agent.serviceConfig = {
                  SupplementaryGroups =
                    lib.optionals (!isVM) [
                      "video"
                      "render"
                    ]
                    ++ lib.optionals config.virtualisation.podman.enable [ "podman" ];
                  BindReadOnlyPaths = [ "/run/dbus/system_bus_socket" ];
                };
              };
          };
      };
    };
}
