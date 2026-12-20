#!/usr/bin/env python3
"""Serialize auto-merge PRs onto base one at a time (mini merge queue for personal repos)."""

from __future__ import annotations

import argparse
import sys
import time
from pathlib import Path
from typing import Any

import pipeline
from forge import Forge, ForgeError, Github

_UNKNOWN_RETRIES = 3
_UNKNOWN_RETRY_DELAY = 3.0


def _is_nixpkgs_branch(branch: str) -> bool:
    return branch == "update-flake-input-nixpkgs" or branch.startswith(
        "update-flake-input-nixpkgs-"
    )


def check_state(pr: dict[str, Any], required_check: str = Github.REQUIRED_CHECK) -> str:
    """Return 'green', 'failed', or 'pending' for the latest required check run on the PR head."""
    commits = (pr.get("commits") or {}).get("nodes") or []
    if not commits:
        return "pending"
    rollup = (commits[-1].get("commit") or {}).get("statusCheckRollup") or {}
    contexts = (rollup.get("contexts") or {}).get("nodes") or []
    matching = [
        node
        for node in contexts
        if node.get("__typename") == "CheckRun" and node.get("name") == required_check
    ]
    if not matching:
        return "pending"
    latest = max(matching, key=lambda node: node.get("databaseId") or 0)
    if (latest.get("status") or "").upper() != "COMPLETED":
        return "pending"
    if (latest.get("conclusion") or "").upper() == "SUCCESS":
        return "green"
    return "failed"


def _same_repo_automerge(pr: dict[str, Any], full_name: str) -> bool:
    if pr.get("isDraft"):
        return False
    if pr.get("autoMergeRequest") is None:
        return False
    head_repo = pr.get("headRepository") or {}
    return head_repo.get("nameWithOwner") == full_name


def _fetch_queue_pulls(
    forge: Forge,
    base: str,
    full_name: str,
    *,
    retry_delay: float = _UNKNOWN_RETRY_DELAY,
) -> list[dict[str, Any]]:
    pulls: list[dict[str, Any]] = []
    for attempt in range(_UNKNOWN_RETRIES):
        pulls = [
            pr
            for pr in forge.open_queue_pulls(base)
            if _same_repo_automerge(pr, full_name)
        ]
        if not any(pr.get("mergeStateStatus") == "UNKNOWN" for pr in pulls):
            return pulls
        if attempt + 1 < _UNKNOWN_RETRIES:
            time.sleep(retry_delay)
    return pulls


def select_next(pulls: list[dict[str, Any]]) -> tuple[str, list[dict[str, Any]]]:
    """Decide whether the queue is busy, idle, or has BEHIND green candidates in priority order."""
    # Any up-to-date auto-merge PR that is still building or already clean owns the queue head.
    for pr in pulls:
        merge_state = pr.get("mergeStateStatus") or "UNKNOWN"
        if merge_state in ("BEHIND", "DIRTY", "UNKNOWN"):
            continue
        state = check_state(pr)
        if state in ("pending", "green"):
            return (
                f"busy:#{pr['number']} ({pr['headRefName']}, {merge_state}/{state})",
                [],
            )

    candidates = [
        pr
        for pr in pulls
        if pr.get("mergeStateStatus") == "BEHIND" and check_state(pr) == "green"
    ]
    if not candidates:
        return "idle", []

    # Merge smaller updates first so nixpkgs builds once on top of all of them.
    candidates.sort(
        key=lambda pr: (
            1 if _is_nixpkgs_branch(pr.get("headRefName") or "") else 0,
            pr["number"],
        )
    )
    return "advance", candidates


def advance_queue(
    forge: Forge,
    *,
    full_name: str,
    base: str,
    dry_run: bool = False,
    retry_delay: float = _UNKNOWN_RETRY_DELAY,
) -> int | None:
    """Update at most one BEHIND green auto-merge PR onto base; returns PR number or None."""
    pulls = _fetch_queue_pulls(forge, base, full_name, retry_delay=retry_delay)
    action, candidates = select_next(pulls)
    if action != "advance":
        print(f":: merge-queue {action}")
        return None

    for pr in candidates:
        number = pr["number"]
        branch = pr["headRefName"]
        if dry_run:
            print(
                f":: merge-queue dry-run: would update PR #{number} ({branch}) onto {base}"
            )
            return number
        if forge.update_branch(number, expected_head_sha=pr["headRefOid"]):
            print(f":: merge-queue: updated PR #{number} ({branch}) onto {base}")
            return number
    print(":: merge-queue: no eligible PR could be updated")
    return None


def _resolve_repo(repo_arg: str | None, base_arg: str | None) -> tuple[str, str, str]:
    if repo_arg:
        parts = repo_arg.strip("/").split("/")
        if len(parts) != 2 or not all(parts):
            sys.exit(f"expected OWNER/REPO for --repo, got {repo_arg!r}")
        owner, name = parts
        base = base_arg or "main"
        return owner, name, base

    cwd = Path.cwd()
    origin = pipeline.capture(
        repo=cwd, cmd=["git", "remote", "get-url", "origin"]
    ).stdout.strip()
    host, owner, name = pipeline.parse_origin(origin)
    if host != "github.com":
        sys.exit(f"unsupported forge host: {host!r}; only github.com")
    base = base_arg or pipeline.default_branch(cwd)
    return owner, name, base


def main() -> int:
    parser = argparse.ArgumentParser(
        description="advance one BEHIND green auto-merge PR onto the base branch"
    )
    parser.add_argument(
        "--repo", help="GitHub repository as OWNER/NAME (default: git origin)"
    )
    parser.add_argument(
        "--base", help="base branch name (default: origin HEAD or main)"
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print which PR would be updated without calling update-branch",
    )
    args = parser.parse_args()

    owner, name, base = _resolve_repo(args.repo, args.base)
    forge = Github(owner, name, pipeline.read_token())
    try:
        advance_queue(
            forge, full_name=f"{owner}/{name}", base=base, dry_run=args.dry_run
        )
    except ForgeError as e:
        if e.rate_limited:
            print(f":: merge-queue deferred (rate limited): {e}")
            return 0
        raise
    return 0


if __name__ == "__main__":
    sys.exit(main())
