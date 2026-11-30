#!/usr/bin/env python3
"""Update packages/ sources and open one forge PR per group."""

from __future__ import annotations

import argparse
import subprocess
import sys
from functools import partial
from pathlib import Path

import changelog
import pipeline
from pipeline import run

from packages import Package, UpdateResult, discover, update


def group_packages(packages: list[Package]) -> dict[str, list[Package]]:
    # Packages sharing a name prefix (netbird-*, nextcloud-*) go in one
    # branch/PR to keep the PR count down.
    # Singletons keep their full name.
    by_prefix: dict[str, list[Package]] = {}
    for pkg in packages:
        by_prefix.setdefault(pkg.name.split("-", 1)[0], []).append(pkg)
    groups: dict[str, list[Package]] = {}
    for prefix, members in by_prefix.items():
        key = prefix if len(members) > 1 else members[0].name
        groups[key] = members
    return dict(sorted(groups.items()))


def select_package(
    groups: dict[str, list[Package]], name: str
) -> dict[str, list[Package]]:
    """Filter to a single package while preserving its group key and branch."""
    return {
        group: [pkg for pkg in members if pkg.name == name]
        for group, members in groups.items()
        if any(pkg.name == name for pkg in members)
    }


def commit_message(group: str, messages: list[str]) -> str:
    if len(messages) == 1:
        return messages[0]
    return f"update {group}\n\n" + "\n\n".join(messages)


def process_group(
    repo: Path,
    group: str,
    pkgs: list[Package],
    forge: pipeline.Forge | None,
    prs: list[dict],
) -> int | None:
    branch = f"update-package-{group}"
    pipeline.checkout(repo, branch, prs, forge=forge)

    updated: list[tuple[str, UpdateResult]] = []
    failed: list[str] = []
    for pkg in pkgs:
        rel = str(pkg.path.relative_to(repo))
        try:
            result = update(repo, pkg)
        except subprocess.CalledProcessError:
            print(f":: {pkg.name} - update failed (see error above), skipping")
            # restore only this package: earlier group members are updated
            run(repo=repo, cmd=["git", "checkout", "HEAD", "--", rel])
            run(repo=repo, cmd=["git", "clean", "-fd", "--", rel])
            failed.append(pkg.name)
            continue
        if not result.changed:
            print(f":: {pkg.name} - no update")
            continue
        updated.append((rel, result))

    pr_index: int | None = None
    if not updated:
        pr_index = pipeline.push_rebase(repo, branch, forge, prs)
    else:
        rels = [rel for rel, _ in updated]
        run(repo=repo, cmd=["nix", "fmt", "--", *rels])
        run(repo=repo, cmd=["git", "add", *rels])
        messages: list[str] = []
        for rel, result in updated:
            # nix fmt can normalize an update.sh rewrite back to the committed
            # content, leaving nothing staged.
            staged = run(
                repo=repo,
                cmd=["git", "diff", "--cached", "--quiet", "--", rel],
                check=False,
            )
            if staged.returncode == 0:
                print(f":: {result.name} - no update")
                continue
            messages.append(
                changelog.fix_stale_urls(result.message)
                if result.message
                else f"update {result.name}"
            )

        if not messages:
            pr_index = pipeline.push_rebase(repo, branch, forge, prs)
        else:
            message = commit_message(group, messages)
            run(repo=repo, cmd=["git", "commit", "-m", message])
            pr_index = pipeline.publish(repo, branch, message, forge, prs)

    if failed:
        raise pipeline.UnitFailure(failed, pr_index)
    return pr_index


def main() -> int:
    parser = argparse.ArgumentParser(description="update packages and open PRs")
    parser.add_argument(
        "--repo", type=Path, default=Path.cwd(), help="checkout to operate on"
    )
    parser.add_argument("--package", "-p", help="only this package")
    parser.add_argument(
        "--list", "-l", action="store_true", help="list discovered packages"
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="update and commit but do not push/PR"
    )
    args = parser.parse_args()
    repo = args.repo.resolve()

    groups = group_packages(discover(repo))
    if args.package:
        groups = select_package(groups, args.package)
        if not groups:
            sys.exit(f"package {args.package!r} not found")
    if args.list:
        for members in groups.values():
            for pkg in members:
                print(f"{pkg.name}\t{pkg.method}")
        return 0

    forge, prs = pipeline.connect(repo, dry_run=args.dry_run)

    return pipeline.run_units(
        {
            group: partial(process_group, repo, group, pkgs, forge, prs)
            for group, pkgs in groups.items()
        },
        forge,
        "group",
    )


if __name__ == "__main__":
    sys.exit(main())
