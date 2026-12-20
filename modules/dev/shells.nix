{ config, self, ... }:
{
  perSystem =
    {
      inputs',
      lib,
      pkgs,
      self',
      ...
    }:
    let
      # select-cache-lock: fix racy select cache in parallel `clan machines update`, https://git.clan.lol/clan/clan-core/pulls/8103
      # handle-io-drain: drain pipes after process.poll() sees exit following select() timeout
      # iets-plugin-files: keep iets classic from falling back to nix on nix-grpc-store clients
      # iets-builder: CLAN_IETS_BUILDER makes `clan machines update` build via `iets build --builder`
      # copy-substitute: let targets fetch closures from their binary caches before uploading over ssh
      # vars-view: `clan vars view` execs secret-bunker-tui
      # dumbpipe-path: prefer PATH dumbpipe (overlaid >= 0.40.4) over unpatched runtime_deps_flake
      clan-cli-patched = inputs'.clan-core.packages.clan-cli.overridePythonAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ./_clan-cli-select-cache-lock.patch
          ./_clan-cli-handle-io-drain.patch
          ./_clan-cli-iets-plugin-files.patch
          ./_clan-cli-iets-builder.patch
          ./_clan-cli-copy-substitute.patch
          ./_clan-cli-vars-view.patch
          ./_clan-cli-dumbpipe-path.patch
        ];
        # Put iets on PATH for nix_eval/CLAN_IETS_BUILDER without shadowing nix.
        makeWrapperArgs = (old.makeWrapperArgs or [ ]) ++ [
          "--prefix"
          "PYTHONPATH"
          ":"
          "${self'.packages.clan-bunker-vars}/lib/clan-bunker-vars"
          "--prefix"
          "PATH"
          ":"
          (lib.makeBinPath [
            inputs'.iets.packages.default
            inputs'.secret-bunker-iroh.packages.secret-bunker-iroh
            bunkerTui
            pkgs.dumbpipe
          ])
        ];
      });

      # nf: read-only queries against `nixfiles.inspect` (lib/inspect.nix)
      nf = pkgs.writeShellApplication {
        name = "nf";
        runtimeInputs = [
          inputs'.iets.packages.default
          pkgs.jq
          pkgs.coreutils
        ];
        text = ''
          usage() {
            cat <<'EOF'
          nf: query nixfiles.inspect without evaluating NixOS systems

          usage: nf [--json] [--nix] <command> [args]

          commands:
            hosts                  host summary
            host <host>            addresses, profile chain, features, users, exports
            where <feature>        hosts, profiles, users, and parents enabling a feature
            why <host> <feature>   why a feature is active on a host
            mermaid [host]         mermaid graph of the fleet or one host
            help                   this text

          aliases: feature = where, diagram = mermaid

          flags:
            --json   print JSON instead of a table
            --nix    evaluate with nix instead of iets
          EOF
          }

          die() {
            printf 'nf: %s\n' "$*" >&2
            exit 1
          }

          json=0
          use_nix=0
          args=()
          while (($#)); do
            case $1 in
            --json) json=1 ;;
            --nix) use_nix=1 ;;
            -h | --help)
              usage
              exit 0
              ;;
            --)
              shift
              args+=("$@")
              break
              ;;
            -*) die "unknown flag: $1 (see nf --help)" ;;
            *) args+=("$1") ;;
            esac
            shift
          done
          set -- "''${args[@]}"

          FLAKE_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)

          # usage: inspect json|raw <attr path below nixfiles.inspect>
          inspect() {
            local ref="path:$FLAKE_ROOT#nixfiles.inspect.$2"
            if ((use_nix == 0)) && command -v iets >/dev/null; then
              iets eval "--$1" "$ref"
            else
              nix eval "--$1" "$ref"
            fi
          }

          # shared jq helpers: aligned tables, wrapped name lists, "-" for empty values
          # shellcheck disable=SC2016
          jq_lib='
            def dash: if . == null or . == "" or . == [] then "-" else . end;
            def names: if type == "object" then keys elif type == "array" then . else [] end;
            def list: names | if . == [] then "-" else join(", ") end;
            def table:
              map(map(tostring)) as $rows
              | [range(0; $rows[0] | length) as $i | $rows | map(.[$i] | length) | max] as $w
              | $rows[]
              | [range(0; length) as $i
                  | if $i == (length - 1) then .[$i] else .[$i] + (" " * ($w[$i] - (.[$i] | length) + 2)) end]
              | join("");
            def wrap($indent; $width):
              names
              | if . == [] then $indent + "-" else
                  reduce .[] as $x ([];
                    if . == [] or ((.[-1] | length) + 1 + ($x | length)) > $width then . + [$x]
                    else .[:-1] + [.[-1] + " " + $x] end)
                  | map($indent + .) | join("\n")
                end;
          '

          # usage: need_key <json object> <key> <kind>
          need_key() {
            if ! jq -e --arg k "$2" 'has($k)' <<<"$1" >/dev/null; then
              die "unknown $3 '$2'; $(jq -r --arg k "$2" '
                keys as $all | $all | map(select(contains($k)))
                | if . != [] then "close: " + join(" ")
                  elif ($all | length) <= 40 then "known: " + ($all | join(" "))
                  else "\($all | length) known" end' <<<"$1")"
            fi
          }

          cmd_hosts() {
            local data
            data=$(inspect json hosts)
            if ((json)); then
              jq . <<<"$data"
            else
              jq -r "$jq_lib"'
                [["HOST", "CLASS", "PROFILE", "ADDRESS", "FEATURES"]]
                + (to_entries | map(.value as $h | [
                    .key, ($h.class | dash), ($h.profile | dash), ($h.lan // $h.wan // $h.srv | dash),
                    ($h.features | names | length)
                  ]))
                | table' <<<"$data"
            fi
          }

          cmd_host() {
            (($# == 1)) || die "usage: nf host <host>"
            local data
            data=$(inspect json hosts)
            need_key "$data" "$1" host
            if ((json)); then
              jq --arg h "$1" '.[$h]' <<<"$data"
              return
            fi
            jq -r --arg h "$1" "$jq_lib"'
              .[$h] as $x
              | "\($h)",
                ([
                  ["class", "\($x.class | dash) (\($x.system | dash))" + (if $x.clan then ", clan" else "" end) + (if $x.roaming then ", roaming" else "" end)],
                  ["lan", "\($x.lan | dash)" + (if $x.lanInterface then " on \($x.lanInterface)" else "" end)],
                  ["srv", ($x.srv | dash)],
                  ["wan", ($x.wan | dash)],
                  ["wan6", ($x.wan6 | dash)],
                  ["profile", ($x.profileChain | names | if . == [] then "-" else join(" -> ") end)]
                ] | map(["  " + .[0], .[1]]) | table),
                "",
                "features (\($x.features | names | length))",
                ($x.features | wrap("  "; 78)),
                "",
                "users",
                (($x.users // {}) | if . == {} then "  -" else to_entries[] | .value as $u
                  | "  \(.key): profile \($u.profile | dash), classes \($u.classes | list)"
                    + (if $u.receiveHostFeatures then ", receives host features" else "" end),
                    "    features (\($u.features | names | length))", ($u.features | wrap("      "; 76))
                end),
                "",
                "exports",
                ($x.exportChannels | wrap("  "; 78))
            ' <<<"$data"
          }

          cmd_where() {
            (($# == 1)) || die "usage: nf where <feature>"
            local data
            data=$(inspect json features)
            need_key "$data" "$1" feature
            if ((json)); then
              jq --arg f "$1" '.[$f]' <<<"$data"
              return
            fi
            jq -r --arg f "$1" "$jq_lib"'
              .[$f] as $x
              | $f + (if $x.hasConfigure then " (takes arguments)" else "" end),
                ([
                  ["hosts", ($x.hosts | list)],
                  ["profiles", ($x.profiles | list)],
                  ["users", ($x.users | list)],
                  ["included by", ($x.includedBy | list)],
                  ["includes", ($x.includes | list)]
                ] | map(["  " + .[0], .[1]]) | table)
            ' <<<"$data"
          }

          cmd_why() {
            (($# == 2)) || die "usage: nf why <host> <feature>"
            local hosts data
            hosts=$(inspect json hosts)
            need_key "$hosts" "$1" host
            data=$(inspect json "why.\"$1\"")
            need_key "$data" "$2" feature
            if ((json)); then
              jq --arg h "$1" --arg f "$2" '{host: $h, feature: $f, reason: .[$f]}' <<<"$data"
            else
              jq -r --arg h "$1" --arg f "$2" '"\($h) / \($f): \(.[$f])"' <<<"$data"
            fi
          }

          cmd_mermaid() {
            case $# in
            0) inspect raw mermaid.fleet ;;
            1) inspect raw "mermaid.hosts.\"$1\"" ;;
            *) die "usage: nf mermaid [host]" ;;
            esac
            printf '\n'
          }

          (($# > 0)) || {
            usage
            exit 1
          }
          cmd=$1
          shift
          case $cmd in
          help) usage ;;
          hosts) cmd_hosts "$@" ;;
          host) cmd_host "$@" ;;
          where | feature) cmd_where "$@" ;;
          why) cmd_why "$@" ;;
          mermaid | diagram) cmd_mermaid "$@" ;;
          *) die "unknown command: $cmd (see nf --help)" ;;
          esac
        '';
      };

      defaultShellName = "nixfiles";

      varsSettings = config.flake.clan.clanInternals.vars.settings;
      bunkerHost = varsSettings.secret-bunker.host or null;
      bunkerPort = toString (varsSettings.secret-bunker.port or 4433);
      bunkerMetaPath = self + "/vars/secret-bunker.json";
      bunkerId =
        if builtins.pathExists bunkerMetaPath then (lib.importJSON bunkerMetaPath).id or "" else "";
      bunkerTui =
        let
          pkg = inputs'.secret-bunker-iroh.packages.secret-bunker-tui;
        in
        if bunkerId == "" then
          pkg
        else
          pkgs.writeShellScriptBin "secret-bunker-tui" ''
            has_server=0
            has_addr=0
            for arg in "$@"; do
              case "$arg" in
                --server|--server=*) has_server=1 ;;
                --server-addr|--server-addr=*) has_addr=1 ;;
                -h|--help|-V|--version) exec ${lib.getExe pkg} "$@" ;;
              esac
            done
            extra=()
            [ "$has_server" -eq 0 ] && extra+=(--server ${lib.escapeShellArg bunkerId})
            if [ "$has_addr" -eq 0 ] && [ -n "''${CLAN_BUNKER_ADDR:-}" ]; then
              IFS=, read -ra addrs <<< "$CLAN_BUNKER_ADDR"
              for a in "''${addrs[@]}"; do
                [ -n "$a" ] && extra+=(--server-addr "$a")
              done
            fi
            exec ${lib.getExe pkg} "''${extra[@]}" "$@"
          '';
      bunkerAddrCases =
        if (varsSettings.secretStore or "") != "secret-bunker" || bunkerHost == null then
          ""
        else
          lib.concatLines (
            lib.filter (s: s != "") (
              lib.mapAttrsToList (
                h: _:
                let
                  ip = if h == bunkerHost then "127.0.0.1" else config.nixfiles.lanAddress h bunkerHost;
                in
                lib.optionalString (ip != null)
                  "  ${lib.escapeShellArg h}) export CLAN_BUNKER_ADDR=${lib.escapeShellArg "${ip}:${bunkerPort}"} ;;"
              ) (lib.filterAttrs (_: h: h.clan) config.nixfiles.hosts)
            )
          );
    in
    {
      devShells = {
        default = pkgs.mkShellNoCC {
          name = defaultShellName;
          NIXBOT_URL = "https://nixbot.${config.nixfiles.domains.public}";
          # Auto-enable CLAN_IETS_BUILDER when configured (and client certs are readable for grpc://).
          shellHook = ''
            export name="${defaultShellName}"
            if [ -z "''${CLAN_IETS_BUILDER-}" ] && [ -r /etc/nix-grpc-store/iets-builder ]; then
              iets_builder=$(cat /etc/nix-grpc-store/iets-builder)
              case $iets_builder in
                grpc://*)
                  if [ -r /run/nix-grpc-store/ca.crt ] && [ -r /run/nix-grpc-store/client.crt ] && [ -r /run/nix-grpc-store/client.key ]; then
                    export CLAN_IETS_BUILDER=$iets_builder
                  fi
                  ;;
                *) export CLAN_IETS_BUILDER=$iets_builder ;;
              esac
              unset iets_builder
            fi
          ''
          + lib.optionalString (bunkerAddrCases != "") ''
            if [ -z "''${CLAN_BUNKER_ADDR:-}" ]; then
              case "$(hostname 2>/dev/null || true)" in
            ${bunkerAddrCases}  esac
            fi
          '';
          packages = [
            clan-cli-patched
            inputs'.iets.packages.default
            inputs'.nixbot.packages.nixbot-cli
            bunkerTui
            nf
            pkgs.nix-fast-build
          ];
        };

        terraform = pkgs.mkShellNoCC {
          name = "nixinfra-terraform";
          packages = [
            (pkgs.opentofu.withPlugins (p: [
              p.hashicorp_external
              p.telmate_proxmox
              p.hetznercloud_hcloud
              p.hashicorp_local
            ]))
          ];
        };
      };
    };
}
