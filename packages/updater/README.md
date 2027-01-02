# updater

Updates third-party sources in this repository and opens one PR per unit,
with automerge on GitHub; an origin remote on any other host is refused.
`updater-packages` and `updater-flake-inputs` share one pipeline
(branch, push dedupe, PR create/refresh, automerge, green-race unstick);
`updater-queue` advances behind auto-merge PRs serially:

| binary                 | unit                | branch                      | commit message         |
| ---------------------- | ------------------- | --------------------------- | ---------------------- |
| `updater-packages`     | package directory   | `update-package-<group>`    | nix-update generated   |
| `updater-flake-inputs` | `flake.lock` inputs | `update-flake-input-<name>` | `flake: update <name>` |
| `updater-queue`        | open auto-merge PRs | existing PR branch          | GitHub `update-branch` |

## Usage

```bash
nix run .#updater -- --list                     # list updatable packages
nix run .#updater -- --dry-run -p garage-ui      # update one package, no push
nix shell .#updater -c updater-flake-inputs --list
nix shell .#updater -c updater-flake-inputs --dry-run -i nixpkgs
nix shell .#updater -c updater-queue --dry-run --check nixbot/nix-eval --check nixbot/nix-build
```

Without `--dry-run` a GitHub token is required in `FORGE_TOKEN`.
`GITHUB_TOKEN` is optional but avoids GitHub API rate limits (nix-update
version lookups, release-note enrichment). In production both are set from
the same nixbot secret.

Both tools refuse to run on a dirty working tree: they hard-reset and clean
the checkout per unit. Use a scratch clone, or commit first.

In production both run as nixbot scheduled effects
(`modules/dev/effects.nix`), in the pushable checkout nixbot mounts for
effects declaring `__nixbot_effect_checkout`, with the forge token injected
from nixbot's secrets. `updater-effect packages|flake-inputs|queue` does the effect
setup (tokens, `NIX_CONFIG`, bot git identity, partial-clone config) and
then runs the updater.
Other repos use it without a flake input:

```nix
mkEffect {
  name = "effect-update-flake-inputs";
  checkout = true;
  inputs = [ pkgs.nix ];
  secretsMap.git.type = "GitToken";
  effectScript = ''
    nix --extra-experimental-features 'nix-command flakes' \
      run github:fosskar/nixfiles#updater-effect -- flake-inputs
  '';
}
```

## How packages are discovered

- `packages/<name>/package.nix` or `nix/packages/<name>/package.nix` with
  `passthru.updateScript = nix-update-script { ... }` -> updated via nix-update
  with those args (probed via `nix eval`, so the attr may live in any file).
- executable `update.sh` in either package directory -> run directly (nix shebang).
- neither -> skipped, printed loudly.
- opt out explicitly with `passthru.updateScript = null`.

Packages sharing a name prefix (`opencloud-*`, `silo-*`) are grouped into one branch/PR
to keep the PR count down.

## Flake inputs

Discovers every `flake.nix` in the repo (skips those without a lock file)
and opens one PR per root input. Units are named `<input>` for the root
flake and `<dir>#<input>` for nested flakes; `--exclude` takes fnmatch
globs on unit names (repeatable, e.g. `--exclude 'templates/*#*'`).
`follows`-indirections are skipped (nothing to update). GitHub inputs get
a `Diff:` compare URL in the commit message. It compares commit shas, so
the changelog enrichment skips it; release notes are inlined only for
package updates whose `Diff:` URL names a tag.

## PR lifecycle

- with an open PR the branch is rebased onto `origin/main` each run, so
  commits pushed to the PR survive. on a rebase conflict, a PR with only
  bot commits is reset to `origin/main`; a PR with human commits fails the
  run and is left untouched. without an open PR the branch is recreated
  from `origin/main`
- with an open PR and no new update, the rebased branch is still pushed when
  it was behind `origin/main`, so fixes landed on main reach the PR's CI
- tree + commit-message comparison against the remote branch skips no-op force-pushes (and CI
  reruns)
- existing PR gets title/body refreshed instead of a duplicate
- automerge (squash) is scheduled via the GitHub GraphQL
  `enablePullRequestAutoMerge` (needs the repo settings "allow auto-merge"
  and "automatically delete head branches"); if checks went green _before_
  automerge was scheduled GitHub refuses it - the next run detects the stuck
  PR and merges it directly (`merge_if_green`)
- `merge_if_green` verifies CI itself - branch protection is unavailable on private free-plan repos, so
  it merges (pinned to the verified head sha) only when the
  `nixbot/nix-build` check run on the PR head concluded successfully; a
  missing run fails closed
- rate-limited (429) forge calls are retried with backoff; a unit that is
  still throttled is deferred, not failed - the next run pushes nothing
  (tree unchanged) and creates the missing PR

## Files

| file                     | role                                          |
| ------------------------ | --------------------------------------------- |
| `update_packages.py`     | entrypoint: packages/                         |
| `update_flake_inputs.py` | entrypoint: flake.lock inputs                 |
| `update_queue.py`        | entrypoint: serial merge queue for behind PRs |
| `update_effect.py`       | entrypoint: nixbot effect setup, then updater |
| `pipeline.py`            | shared: token, dirty guard, push/PR/automerge |
| `packages.py`            | package discovery + nix-update/update.sh runs |
| `forge.py`               | GitHub REST client                            |
| `changelog.py`           | release-note enrichment, stale-URL fix        |
| `test_updater.py`        | pure-logic tests, run in checkPhase           |

## Tests

```bash
cd packages/updater && python3 -m unittest test_updater -v
```

Also run automatically at build time (`checkPhase`).
