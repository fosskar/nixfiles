{
  nixfiles.features.tern.client = {
    configure =
      {
        hosts ? [ ],
      }:
      {
        homeManager =
          {
            config,
            lib,
            pkgs,
            ...
          }:
          let
            normalizeHost =
              h:
              if builtins.isString h then
                {
                  spec = h;
                  name = null;
                }
              else
                {
                  inherit (h) spec;
                  name = h.name or null;
                };
            hostEntries = map normalizeHost hosts;
            renderHostLine = h: if h.name != null then "${h.spec} ${h.name}" else h.spec;
            ensureHosts = pkgs.writeShellScript "tern-hosts" ''
              set -eu
              hosts_file="${config.xdg.configHome}/tern/hosts"
              mkdir -p "$(dirname "$hosts_file")"
              [ -e "$hosts_file" ] || touch "$hosts_file"
              ${lib.concatMapStringsSep "\n" (h: ''
                if ! ${lib.getExe pkgs.gawk} -v spec=${lib.escapeShellArg h.spec} '$1 == spec { found = 1 } END { exit !found }' "$hosts_file"; then
                  printf '%s\n' ${lib.escapeShellArg (renderHostLine h)} >> "$hosts_file"
                fi
              '') hostEntries}
            '';
          in
          lib.mkIf (hostEntries != [ ]) {
            home.activation.ternHosts = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run ${ensureHosts}
            '';
          };
      };

    homeManager =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        forceSettings = pkgs.writeShellScript "tern-settings" ''
          set -eu
          settings="${config.xdg.configHome}/tern/settings.json"
          mkdir -p "$(dirname "$settings")"
          [ -e "$settings" ] || echo '{}' > "$settings"
          ${lib.getExe pkgs.jq} '.auto_update = false | .update_tools = false | .crash_reports = false' \
            "$settings" > "$settings.tmp"
          mv "$settings.tmp" "$settings"
        '';
      in
      {
        home.packages = [ pkgs.local.tern ];

        home.activation.ternSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${forceSettings}
        '';
      };
  };
}
