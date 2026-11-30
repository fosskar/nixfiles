#!/usr/bin/env python3
"""Update flake inputs across all flake.nix files, one forge PR per input."""

from __future__ import annotations

import argparse
import fnmatch
import json
import os
import sys
from dataclasses import dataclass
from functools import partial
from pathlib import Path

import pipeline
from pipeline import capture, run

from packages import PACKAGE_ROOTS, script_cmd

_IGNORED_DIRS = {".git", "node_modules", "__pycache__"}


@dataclass
class FlakeInput:
    flake_dir: str  # relative to repo root, "." for the root flake
    name: str

    @property
    def unit(self) -> str:
        return self.name if self.flake_dir == "." else f"{self.flake_dir}#{self.name}"

    @property
    def branch(self) -> str:
        slug = self.unit.replace("/", "-").replace("#", "-")
        return f"update-flake-input-{slug}"


def _root_inputs(lock_path: Path) -> list[str]:
    lock = json.loads(lock_path.read_text())
    root = lock["nodes"][lock["root"]]
    # follows-indirection values are path lists, not node keys: nothing to update
    return sorted(k for k, v in root.get("inputs", {}).items() if isinstance(v, str))


def _excluded(unit: str, patterns: list[str]) -> bool:
    return any(fnmatch.fnmatch(unit, p) for p in patterns)


def discover_inputs(repo: Path, exclude: list[str]) -> list[FlakeInput]:
    """Every root input of every flake.nix with a lock file, exclusions applied.

    Exclude patterns match the unit name: `<name>` for the root flake,
    `<dir>#<name>` for nested flakes; `<dir>#*` excludes a whole flake.
    """
    found: list[FlakeInput] = []
    for flake_nix in sorted(repo.rglob("flake.nix")):
        if _IGNORED_DIRS.intersection(flake_nix.parts):
            continue
        lock_path = flake_nix.parent / "flake.lock"
        if not lock_path.exists():
            print(f":: {flake_nix.relative_to(repo)} - no lock file, skipping")
            continue
        flake_dir = str(flake_nix.parent.relative_to(repo))
        found.extend(
            inp
            for name in _root_inputs(lock_path)
            if not _excluded((inp := FlakeInput(flake_dir, name)).unit, exclude)
        )
    return found


def _locked_rev(repo: Path, inp: FlakeInput) -> dict | None:
    lock = json.loads((repo / inp.flake_dir / "flake.lock").read_text())
    node_key = lock["nodes"][lock["root"]]["inputs"][inp.name]
    if not isinstance(node_key, str):
        return None
    return lock["nodes"][node_key].get("locked")


def commit_message(inp: FlakeInput, old: dict | None, new: dict | None) -> str:
    msg = f"flake: update {inp.unit}"
    if not (old and new):
        return msg
    old_rev, new_rev = old.get("rev"), new.get("rev")
    if old_rev and new_rev and old_rev != new_rev and old.get("type") == "github":
        compare = (
            f"https://github.com/{old['owner']}/{old['repo']}"
            f"/compare/{old_rev}...{new_rev}"
        )
        msg += f"\n\nDiff: {compare}"
    return msg


def _supports_hash_only(script: Path) -> bool:
    try:
        return "--hash-only" in script.read_text(errors="replace")
    except OSError:
        return False


def _touched_paths(repo: Path, roots: list[str]) -> list[str]:
    if not roots:
        return []
    raw = capture(
        repo=repo,
        cmd=["git", "status", "--porcelain", "-z", "--", *roots],
    ).stdout
    entries = raw.split("\0")
    paths: list[str] = []
    idx = 0
    while idx < len(entries):
        entry = entries[idx]
        idx += 1
        if not entry:
            continue
        status = entry[:2]
        path = entry[3:]
        paths.append(path)
        if status[0] in ("R", "C") or status[1] in ("R", "C"):
            # -z emits the original path as an extra NUL-terminated entry.
            idx += 1
    return paths


def refresh_package_hashes(repo: Path, inp: FlakeInput) -> list[str]:
    """Run executable update.sh --hash-only scripts when a root nixpkgs input
    moves; return touched files.

    Fixed-output hashes such as caddy.withPlugins depend on nixpkgs, so the
    input bump must carry them or its own build fails.
    """
    if inp.flake_dir != "." or not (
        inp.name == "nixpkgs" or inp.name.startswith("nixpkgs-")
    ):
        return []
    existing_roots: list[str] = []
    for rel_root in PACKAGE_ROOTS:
        root = repo / rel_root
        if not root.is_dir():
            continue
        existing_roots.append(str(rel_root))
        for script in sorted(root.glob("*/update.sh")):
            if os.access(script, os.X_OK) and _supports_hash_only(script):
                run(repo=repo, cmd=script_cmd(script, "--hash-only"))
    return _touched_paths(repo, existing_roots)


def process_input(
    repo: Path, inp: FlakeInput, forge: pipeline.Forge | None, prs: list[dict]
) -> int | None:
    pipeline.checkout(repo, inp.branch, prs, forge=forge)

    lock_rel = f"{inp.flake_dir}/flake.lock" if inp.flake_dir != "." else "flake.lock"
    old = _locked_rev(repo, inp)
    run(repo=repo / inp.flake_dir, cmd=["nix", "flake", "update", inp.name])
    if (
        run(
            repo=repo, cmd=["git", "diff", "--quiet", "--", lock_rel], check=False
        ).returncode
        == 0
    ):
        print(f":: {inp.unit} - no update")
        return pipeline.push_rebase(repo, inp.branch, forge, prs)
    new = _locked_rev(repo, inp)
    refreshed = refresh_package_hashes(repo, inp)

    message = commit_message(inp, old, new)
    paths = [lock_rel, *refreshed]
    run(repo=repo, cmd=["git", "add", "--", *paths])
    run(repo=repo, cmd=["git", "commit", "-m", message, "--", *paths])
    return pipeline.publish(repo, inp.branch, message, forge, prs)


def main() -> int:
    parser = argparse.ArgumentParser(description="update flake inputs and open PRs")
    parser.add_argument(
        "--repo", type=Path, default=Path.cwd(), help="checkout to operate on"
    )
    parser.add_argument("--input", "-i", help="only this input (unit name)")
    parser.add_argument(
        "--exclude",
        action="append",
        default=[],
        help="glob on unit name; repeatable (e.g. 'templates/*#*')",
    )
    parser.add_argument("--list", "-l", action="store_true", help="list flake inputs")
    parser.add_argument(
        "--dry-run", action="store_true", help="update and commit but do not push/PR"
    )
    args = parser.parse_args()
    repo = args.repo.resolve()

    inputs = discover_inputs(repo, args.exclude)
    if args.input:
        inputs = [i for i in inputs if i.unit == args.input]
        if not inputs:
            sys.exit(f"input {args.input!r} not found")
    if args.list:
        print("\n".join(i.unit for i in inputs))
        return 0

    forge, prs = pipeline.connect(repo, dry_run=args.dry_run)

    return pipeline.run_units(
        {inp.unit: partial(process_input, repo, inp, forge, prs) for inp in inputs},
        forge,
        "input",
    )


if __name__ == "__main__":
    sys.exit(main())
