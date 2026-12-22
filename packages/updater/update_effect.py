#!/usr/bin/env python3
"""Prepare a nixbot effect checkout, then run one of the updaters in it."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

import update_flake_inputs
import update_packages
import update_queue
from pipeline import run

UPDATERS = {
    "packages": update_packages.main,
    "flake-inputs": update_flake_inputs.main,
    "queue": update_queue.main,
}

NEEDS_CHECKOUT = frozenset({"packages", "flake-inputs"})

BOT_NAME = "fosskar[bot]"
BOT_EMAIL = "300917551+fosskar[bot]@users.noreply.github.com"


def setup_env() -> str:
    secrets = json.loads(Path(os.environ["HERCULES_CI_SECRETS_JSON"]).read_text())
    token = secrets["git"]["data"]["token"]
    os.environ["FORGE_TOKEN"] = token
    os.environ["GITHUB_TOKEN"] = token
    return token


def setup_checkout(repo: Path, token: str) -> None:
    extra_nix_config = f"experimental-features = nix-command flakes\naccess-tokens = github.com={token}"
    existing_nix_config = os.environ.get("NIX_CONFIG", "").strip()
    os.environ["NIX_CONFIG"] = (
        f"{existing_nix_config}\n{extra_nix_config}"
        if existing_nix_config
        else extra_nix_config
    )

    run(repo=repo, cmd=["git", "config", "--global", "user.name", BOT_NAME])
    run(repo=repo, cmd=["git", "config", "--global", "user.email", BOT_EMAIL])
    run(repo=repo, cmd=["git", "config", "remote.origin.promisor", "true"])
    run(
        repo=repo,
        cmd=["git", "config", "remote.origin.partialclonefilter", "blob:none"],
    )


def main() -> int:
    if len(sys.argv) < 2 or sys.argv[1] not in UPDATERS:
        sys.exit(f"usage: updater-effect {'|'.join(UPDATERS)} [updater args...]")
    name = sys.argv[1]
    if name == "queue" and os.environ.get("NIXBOT_EVENT_KIND") == "pull_request_closed":
        event_path = os.environ.get("NIXBOT_EVENT_JSON")
        if event_path and Path(event_path).is_file():
            event = json.loads(Path(event_path).read_text())
            if (event.get("pullRequest") or {}).get("merged"):
                print(":: merge-queue skipped (merged PR handled by push)")
                return 0
    token = setup_env()
    if name in NEEDS_CHECKOUT:
        setup_checkout(Path.cwd(), token)
    sys.argv = [f"updater-{name}", *sys.argv[2:]]
    return UPDATERS[name]()


if __name__ == "__main__":
    sys.exit(main())
