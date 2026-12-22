#!/usr/bin/env python3
"""Serialize auto-merge PRs onto base one at a time (mini merge queue for personal repos)."""

from __future__ import annotations

import argparse
import sys
import time
from collections.abc import Sequence
from pathlib import Path
from typing import Any

import pipeline
from forge import Forge, ForgeError, Github

_UNKNOWN_RETRY_DELAYS = (2.0, 3.0, 5.0, 5.0, 10.0)


def _is_nixpkgs_branch(branch: str) -> bool:
    return branch == "update-flake-input-nixpkgs" or branch.startswith(
        "update-flake-input-nixpkgs-"
    )


def _single_check_state(contexts: list[dict[str, Any]], required_check: str) -> str:
    check_runs = [
        node
        for node in contexts
        if node.get("__typename") == "CheckRun" and node.get("name") == required_check
    ]
    if check_runs:
        latest = max(check_runs, key=lambda node: node.get("databaseId") or 0)
        if (latest.get("status") or "").upper() != "COMPLETED":
            return "pending"
        return (
            "green"
            if (latest.get("conclusion") or "").upper() == "SUCCESS"
            else "failed"
        )

    statuses = [
        node
        for node in contexts
        if node.get("__typename") == "StatusContext"
        and node.get("context") == required_check
    ]
    if statuses:
        latest = max(statuses, key=lambda node: node.get("createdAt") or "")
        state = (latest.get("state") or "").upper()
        if state == "SUCCESS":
            return "green"
        if state in ("PENDING", "EXPECTED"):
            return "pending"
        return "failed"

    return "pending"


def check_state(
    pr: dict[str, Any],
    required_checks: Sequence[str] = (Github.REQUIRED_CHECK,),
) -> str:
    """Return 'green', 'failed', or 'pending' across the latest required checks on the PR head."""
    commits = (pr.get("commits") or {}).get("nodes") or []
    if not commits:
        return "pending"
    rollup = (commits[-1].get("commit") or {}).get("statusCheckRollup") or {}
    contexts = (rollup.get("contexts") or {}).get("nodes") or []
    states = [_single_check_state(contexts, req) for req in required_checks]
    if "failed" in states:
        return "failed"
    if "pending" in states:
        return "pending"
    return "green"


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
    required_checks: Sequence[str] = (Github.REQUIRED_CHECK,),
    retry_delay: float | None = None,
) -> list[dict[str, Any]]:
    delays = (
        _UNKNOWN_RETRY_DELAYS
        if retry_delay is None
        else (retry_delay,) * len(_UNKNOWN_RETRY_DELAYS)
    )
    pulls: list[dict[str, Any]] = []
    for attempt in range(len(delays) + 1):
        pulls = [
            pr
            for pr in forge.open_queue_pulls(base)
            if _same_repo_automerge(pr, full_name)
        ]
        if not any(
            pr.get("mergeStateStatus") == "UNKNOWN"
            and check_state(pr, required_checks) != "failed"
            for pr in pulls
        ):
            return pulls
        if attempt < len(delays):
            time.sleep(delays[attempt])
    return pulls


def select_next(
    pulls: list[dict[str, Any]],
    *,
    required_checks: Sequence[str] = (Github.REQUIRED_CHECK,),
) -> tuple[str, list[dict[str, Any]]]:
    """Decide whether the queue is busy, idle, or has BEHIND green candidates in priority order."""
    # Any non-BEHIND/DIRTY auto-merge PR that is still building or already clean (or UNKNOWN) owns the queue head.
    for pr in pulls:
        merge_state = pr.get("mergeStateStatus") or "UNKNOWN"
        if merge_state in ("BEHIND", "DIRTY"):
            continue
        state = check_state(pr, required_checks)
        if state in ("pending", "green"):
            return (
                f"busy:#{pr['number']} ({pr['headRefName']}, {merge_state}/{state})",
                [],
            )

    candidates = [
        pr
        for pr in pulls
        if pr.get("mergeStateStatus") == "BEHIND"
        and check_state(pr, required_checks) == "green"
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


def _idle_summary(pulls: list[dict[str, Any]], required_checks: Sequence[str]) -> str:
    if not pulls:
        return "0 open auto-merge PRs"
    counts: dict[str, int] = {}
    for pr in pulls:
        merge_state = pr.get("mergeStateStatus") or "UNKNOWN"
        state = check_state(pr, required_checks)
        if merge_state == "DIRTY":
            key = "dirty"
        elif state == "failed":
            key = "failed"
        elif state == "pending":
            key = "pending"
        elif merge_state == "UNKNOWN":
            key = "unknown"
        else:
            key = "other"
        counts[key] = counts.get(key, 0) + 1
    return ", ".join(
        f"{counts[k]} {k}"
        for k in ("dirty", "failed", "pending", "unknown", "other")
        if counts.get(k)
    )


def advance_queue(
    forge: Forge,
    *,
    full_name: str,
    base: str,
    dry_run: bool = False,
    required_checks: Sequence[str] = (Github.REQUIRED_CHECK,),
    retry_delay: float | None = None,
) -> int | None:
    """Update at most one BEHIND green auto-merge PR onto base; returns PR number or None."""
    pulls = _fetch_queue_pulls(
        forge,
        base,
        full_name,
        required_checks=required_checks,
        retry_delay=retry_delay,
    )
    action, candidates = select_next(pulls, required_checks=required_checks)
    if action != "advance":
        if action == "idle":
            print(f":: merge-queue idle ({_idle_summary(pulls, required_checks)})")
        else:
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
        "--check",
        action="append",
        dest="checks",
        default=[],
        help=f"required check name; repeatable (default: {Github.REQUIRED_CHECK})",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print which PR would be updated without calling update-branch",
    )
    args = parser.parse_args()

    owner, name, base = _resolve_repo(args.repo, args.base)
    required_checks = tuple(args.checks) if args.checks else (Github.REQUIRED_CHECK,)
    forge = Github(owner, name, pipeline.read_token())
    try:
        advance_queue(
            forge,
            full_name=f"{owner}/{name}",
            base=base,
            dry_run=args.dry_run,
            required_checks=required_checks,
        )
    except ForgeError as e:
        if e.rate_limited:
            print(f":: merge-queue deferred (rate limited): {e}")
            return 0
        raise
    return 0


if __name__ == "__main__":
    sys.exit(main())
