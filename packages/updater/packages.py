"""Discover and update package directories: updateScript attr -> nix-update,
executable update.sh -> run it, neither -> skipped."""

from __future__ import annotations

import json
import subprocess
import tempfile
from dataclasses import dataclass
from pathlib import Path

from pipeline import capture, run

PACKAGE_ROOTS = (Path("packages"), Path("nix/packages"))


@dataclass
class Package:
    name: str
    method: str  # "nix-update" or "script"
    path: Path
    update_args: list[str] | None = None


@dataclass
class UpdateResult:
    name: str
    changed: bool
    message: str | None = None


def _is_nix_update(arg: str) -> bool:
    return arg == "nix-update" or arg.rsplit("/", 1)[-1] == "nix-update"


def parse_update_script(value: object) -> list[str] | None:
    # Only the nix-update-script list form is usable here; a path form
    # (updateScript = ./update.sh) or a foreign list script (e.g. gitUpdater)
    # falls through to the update.sh fallback instead of running nix-update.
    if (
        isinstance(value, list)
        and value
        and all(isinstance(arg, str) for arg in value)
        and _is_nix_update(value[0])
    ):
        return value
    return None


def classify(update_script: list[str] | None, has_update_sh: bool) -> str | None:
    # An explicit executable update.sh in the package directory overrides any
    # passthru.updateScript (which may be inherited from an overridden nixpkgs
    # package such as pkgs.caddy.withPlugins).
    if has_update_sh:
        return "script"
    if update_script is not None:
        return "nix-update"
    return None


def script_cmd(script: Path, *extra: str) -> list[str]:
    # update.sh commonly uses `#!/usr/bin/env nix`, and /usr/bin/env is absent
    # in the effect sandbox; invoke nix directly for those, else run directly.
    try:
        first_line = script.read_text(errors="replace").splitlines()[0]
    except (OSError, IndexError):
        first_line = ""
    if first_line.startswith("#!") and first_line.rstrip().endswith("nix"):
        return ["nix", str(script), *extra]
    return [str(script), *extra]


def _update_scripts(repo: Path) -> dict[str, object]:
    # Probe the flake attrs instead of grepping package.nix: updateScript
    # may be defined in another file the package imports. One eval for all
    # packages; tryEval prevents one broken or non-JSON updateScript from
    # aborting discovery for the rest.
    system = capture(repo=repo, cmd=["nix", "config", "show", "system"]).stdout
    expr = (
        "builtins.mapAttrs (_: p: "
        "let r = builtins.tryEval ("
        "let u = p.updateScript or null; "
        "in if builtins.isList u then builtins.map toString u else null"
        "); "
        "in if r.success && r.value != null "
        "then let forced = builtins.tryEval (builtins.deepSeq r.value r.value); "
        "in if forced.success then forced.value else null "
        "else null)"
    )
    result = subprocess.run(
        [
            "nix",
            "eval",
            "--json",
            f".#packages.{system.strip()}",
            "--apply",
            expr,
        ],
        cwd=repo,
        stdout=subprocess.PIPE,
        text=True,
        check=True,
    )
    return json.loads(result.stdout)


def discover(repo: Path) -> list[Package]:
    scripts = _update_scripts(repo)
    packages: list[Package] = []
    for rel_root in PACKAGE_ROOTS:
        root = repo / rel_root
        if not root.is_dir():
            continue
        for pkg_dir in sorted(root.iterdir()):
            if not pkg_dir.is_dir():
                continue
            update_sh = pkg_dir / "update.sh"
            has_update_sh = update_sh.exists() and bool(
                update_sh.stat().st_mode & 0o111
            )
            args = parse_update_script(scripts.get(pkg_dir.name))
            method = classify(args, has_update_sh)
            if method is None:
                print(
                    f":: {pkg_dir.name} - no usable updateScript or update.sh, skipping"
                )
            else:
                packages.append(Package(pkg_dir.name, method, pkg_dir, args))
    return packages


def _read_version(repo: Path, name: str) -> str | None:
    result = capture(
        repo=repo, cmd=["nix", "eval", "--raw", f".#{name}.version"], check=False
    )
    return result.stdout.strip() if result.returncode == 0 else None


def _git_touched(repo: Path, rel: str) -> bool:
    return bool(
        capture(repo=repo, cmd=["git", "status", "--porcelain", rel]).stdout.strip()
    )


def nix_update_cmd(name: str, script: list[str], msg_file: str) -> list[str]:
    # updateScript is `[<nix-update>, <args...>]`; call nix-update with
    # those args. --use-update-script re-runs it in a nix develop shell
    # and fails.
    extra = script[1:] if script and _is_nix_update(script[0]) else []
    return ["nix-update", *extra, "--flake", "--write-commit-message", msg_file, name]


def update(repo: Path, pkg: Package) -> UpdateResult:
    rel = str(pkg.path.relative_to(repo))
    if pkg.method == "nix-update":
        with tempfile.NamedTemporaryFile("r", suffix=".msg") as msg:
            run(
                repo=repo,
                cmd=nix_update_cmd(pkg.name, pkg.update_args or [], msg.name),
            )
            message = Path(msg.name).read_text().strip() or None
        changed = _git_touched(repo, rel)
        return UpdateResult(pkg.name, changed, message if changed else None)

    old = _read_version(repo, pkg.name)
    run(repo=repo, cmd=script_cmd(pkg.path / "update.sh"))
    changed = _git_touched(repo, rel)
    if not changed:
        return UpdateResult(pkg.name, False, None)
    new = _read_version(repo, pkg.name)
    if old == new:
        message = f"{pkg.name}: update"
    else:
        message = f"{pkg.name}: {old or 'unknown'} -> {new or 'unknown'}"
    return UpdateResult(pkg.name, True, message)
