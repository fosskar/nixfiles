{
  flake.modules.nixos.arrStack =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      keyFile = serviceName: "/run/arr-api-keys/${serviceName}/api-key";
      keyUnit = serviceName: "${serviceName}-api.service";
      jsonFormat = pkgs.formats.json { };

      portOf =
        serviceName:
        if serviceName == "sabnzbd" then
          config.services.sabnzbd.settings.misc.port
        else
          config.services.${serviceName}.settings.server.port;
      baseUrl = serviceName: "http://127.0.0.1:${toString (portOf serviceName)}";

      # upserts entries by name. an existing resource is used as the base so
      # anything set in the ui and not declared here survives; only declared
      # fields are forced. ?forceSave=true skips the live downstream test so
      # each sync unit only waits for its own host.
      syncScript = pkgs.writeText "arr-sync.py" ''
        import json
        import pathlib
        import sys
        import time
        import urllib.error
        import urllib.request


        def read_key(path):
            return pathlib.Path(path).read_text().strip()


        def request_json(url, method="GET", api_key=None, body=None):
            headers = {}
            if api_key is not None:
                headers["X-Api-Key"] = api_key
            data = None
            if body is not None:
                headers["Content-Type"] = "application/json"
                data = json.dumps(body).encode()
            req = urllib.request.Request(url, data=data, headers=headers, method=method)
            try:
                with urllib.request.urlopen(req, timeout=30) as resp:
                    raw = resp.read()
                    return json.loads(raw) if raw else None
            except urllib.error.HTTPError as err:
                detail = err.read().decode(errors="replace").strip()
                raise SystemExit(f"{method} {url} -> HTTP {err.code}: {detail}") from err


        def wait_ready(url, api_key):
            last_err = None
            req = urllib.request.Request(url, headers={"X-Api-Key": api_key})
            for _ in range(60):
                try:
                    with urllib.request.urlopen(req, timeout=10):
                        return
                except Exception as err:
                    last_err = err
                    time.sleep(2)
            raise SystemExit(f"not ready: {url} ({last_err})")


        def deep_merge(base, overlay):
            out = dict(base)
            for key, val in overlay.items():
                if isinstance(val, dict) and isinstance(out.get(key), dict):
                    out[key] = deep_merge(out[key], val)
                else:
                    out[key] = val
            return out


        def main():
            spec = json.loads(pathlib.Path(sys.argv[1]).read_text())
            own_key = read_key(spec["apiKeyFile"])
            api_base = f"{spec['baseUrl']}/api/{spec['apiVersion']}"
            endpoint = f"{api_base}/{spec['resource']}"

            wait_ready(f"{api_base}/system/status", own_key)

            existing_by_name = {}
            for item in request_json(endpoint, api_key=own_key):
                existing_by_name.setdefault(item["name"], item)

            schemas_by_impl = None

            for entry in spec["entries"]:
                overrides = dict(entry["fields"])
                for field_name, path in entry["secretFields"].items():
                    overrides[field_name] = read_key(path)

                existing = existing_by_name.get(entry["name"])
                if existing is not None:
                    base = existing
                else:
                    if schemas_by_impl is None:
                        schemas_by_impl = {}
                        for item in request_json(f"{endpoint}/schema", api_key=own_key):
                            schemas_by_impl.setdefault(item["implementation"], item)
                    impl = entry["implementation"]
                    if impl not in schemas_by_impl:
                        raise SystemExit(f"no schema for {impl}")
                    base = schemas_by_impl[impl]

                body = deep_merge(base, entry["top"])
                body["name"] = entry["name"]
                body["fields"] = [
                    {**field, "value": overrides[field["name"]]}
                    if field["name"] in overrides
                    else field
                    for field in body["fields"]
                ]

                if existing is not None:
                    entry_id = existing["id"]
                    request_json(
                        f"{endpoint}/{entry_id}?forceSave=true",
                        method="PUT",
                        api_key=own_key,
                        body=body,
                    )
                    print(f"updated {spec['resource']} {entry['name']} (id {entry_id})")
                else:
                    request_json(
                        f"{endpoint}?forceSave=true",
                        method="POST",
                        api_key=own_key,
                        body=body,
                    )
                    print(f"created {spec['resource']} {entry['name']}")


        if __name__ == "__main__":
            main()
      '';

      mkSyncUnit =
        {
          host,
          apiVersion,
          resource,
          entries,
          needsKeys,
        }:
        let
          specFile = jsonFormat.generate "sync-${host}-${resource}.json" {
            inherit apiVersion resource entries;
            baseUrl = baseUrl host;
            apiKeyFile = keyFile host;
          };
        in
        {
          description = "sync ${resource} into ${host}";
          after = [ "${host}.service" ] ++ map keyUnit needsKeys;
          requires = map keyUnit needsKeys;
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = 10;
            DynamicUser = true;
            SupplementaryGroups = map (serviceName: "${serviceName}-api") needsKeys;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateDevices = true;
            NoNewPrivileges = true;
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
            ];
            CapabilityBoundingSet = "";
            ExecStart = "${lib.getExe pkgs.python3} -B ${syncScript} ${specFile}";
          };
        };

      arrs = lib.filterAttrs (name: _: config.services.${name}.enable) {
        sonarr = {
          apiVersion = "v3";
          categories.tvCategory = "tv";
        };
        radarr = {
          apiVersion = "v3";
          categories.movieCategory = "movies";
        };
        lidarr = {
          apiVersion = "v1";
          categories.musicCategory = "music";
        };
      };
    in
    {
      config.systemd.services =
        lib.optionalAttrs (config.services.prowlarr.enable && arrs != { }) {
          prowlarr-app-sync = mkSyncUnit {
            host = "prowlarr";
            apiVersion = "v1";
            resource = "applications";
            needsKeys = [ "prowlarr" ] ++ lib.attrNames arrs;
            entries = lib.mapAttrsToList (
              serviceName: _:
              let
                appName = lib.toSentenceCase serviceName;
              in
              {
                name = appName;
                implementation = appName;
                top.syncLevel = "fullSync";
                fields = {
                  prowlarrUrl = baseUrl "prowlarr";
                  baseUrl = baseUrl serviceName;
                };
                secretFields.apiKey = keyFile serviceName;
              }
            ) arrs;
          };
        }
        // lib.optionalAttrs config.services.sabnzbd.enable (
          lib.mapAttrs' (
            serviceName: arr:
            lib.nameValuePair "${serviceName}-downloadclient-sync" (mkSyncUnit {
              host = serviceName;
              inherit (arr) apiVersion;
              resource = "downloadclient";
              needsKeys = [
                serviceName
                "sabnzbd"
              ];
              entries = [
                {
                  name = "SABnzbd";
                  implementation = "Sabnzbd";
                  top.enable = true;
                  # sabnzbd host_whitelist rejects unknown Host headers; localhost passes
                  fields = {
                    host = "localhost";
                    port = portOf "sabnzbd";
                  }
                  // arr.categories;
                  secretFields.apiKey = keyFile "sabnzbd";
                }
              ];
            })
          ) arrs
        );
    };
}
