"""Shared branch/PR/automerge pipeline for both updater entrypoints."""

from __future__ import annotations

import os
import subprocess
import sys
from collections.abc import Callable
from pathlib import Path

import changelog
from forge import Forge, ForgeError, Github

BASE = "main"


class UnitFailure(Exception):
    """A unit failed partially or wholly; preserves any PR number to sweep."""

    def __init__(self, failed: list[str], pr_index: int | None = None) -> None:
        super().__init__(", ".join(failed))
        self.failed = failed
        self.pr_index = pr_index


def run(
    cmd: list[str], repo: Path, check: bool = True
) -> subprocess.CompletedProcess[str]:
    # Stream stdout/stderr straight to the effect log so command output
    # (nix-update errors, git progress) is visible live.
    return subprocess.run(cmd, cwd=repo, text=True, check=check)


def capture(
    cmd: list[str], repo: Path, check: bool = True
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=repo, capture_output=True, text=True, check=check)


def read_token() -> str:
    token = os.environ.get("FORGE_TOKEN")
    if not token:
        sys.exit("no token: set FORGE_TOKEN")
    return token


def parse_origin(url: str) -> tuple[str, str, str]:
    """(host, owner, repo) from an https or ssh git remote URL."""
    url = url.removesuffix(".git")
    if url.startswith(("http://", "https://")):
        _, _, rest = url.partition("://")
        host, _, path = rest.partition("/")
        host = host.rpartition("@")[2]  # strip oauth2:token@ credentials
    elif "@" in url and ":" in url:  # git@host:owner/repo
        host, _, path = url.rpartition("@")[2].partition(":")
    else:
        sys.exit(f"cannot parse origin remote URL: {url!r}")
    parts = path.strip("/").split("/")
    if len(parts) != 2 or not all(parts):
        sys.exit(f"origin remote is not an owner/repo URL: {url!r}")
    return host, parts[0], parts[1]


def default_branch(repo: Path) -> str:
    # HEAD of the origin remote = the repo's default branch; works in
    # shallow/single-branch clones without any API call.
    out = capture(
        repo=repo, cmd=["git", "ls-remote", "--symref", "origin", "HEAD"], check=False
    ).stdout
    for line in out.splitlines():
        if line.startswith("ref: refs/heads/"):
            return line.split()[1].removeprefix("refs/heads/")
    return "main"


def connect(repo: Path, *, dry_run: bool) -> tuple[Forge | None, list[dict]]:
    global BASE
    # Callers hard-reset the tree per unit; refuse to eat local work.
    if capture(repo=repo, cmd=["git", "status", "--porcelain"]).stdout.strip():
        sys.exit("working tree is dirty; commit or stash first")
    BASE = default_branch(repo)
    run(repo=repo, cmd=["git", "fetch", "origin", BASE])
    if dry_run:
        return None, []
    origin = capture(repo=repo, cmd=["git", "remote", "get-url", "origin"])
    host, owner, name = parse_origin(origin.stdout.strip())
    if host != "github.com":
        sys.exit(f"unsupported forge host: {host!r}; only github.com")
    forge = Github(owner, name, read_token())
    return forge, forge.open_pulls()


def _only_bot_commits(repo: Path, base_ref: str, head_ref: str) -> bool:
    authors = capture(
        repo=repo,
        cmd=["git", "log", "--format=%an <%ae>", f"{base_ref}..{head_ref}"],
        check=False,
    ).stdout.splitlines()
    return bool(authors) and all("[bot]" in author for author in authors)


def checkout(
    repo: Path,
    branch: str,
    prs: list[dict],
    forge: Forge | None = None,
) -> None:
    """Check out `branch` on a clean tree: merge an already-green open PR
    first; else rebase the open PR's branch onto base so human commits
    survive; else start fresh from base."""
    run(repo=repo, cmd=["git", "reset", "--hard"])
    run(repo=repo, cmd=["git", "clean", "-fd"])
    pr = _find_pr(prs, branch)
    if pr is not None and forge is not None and forge.merge_if_green(pr["number"]):
        prs.remove(pr)
        run(repo=repo, cmd=["git", "fetch", "origin", BASE])
        pr = None
    if pr is None:
        run(repo=repo, cmd=["git", "switch", "-C", branch, f"origin/{BASE}"])
        return
    # the effect clone is --depth 1; rebase needs base history for the merge-base
    if (
        capture(
            repo=repo, cmd=["git", "rev-parse", "--is-shallow-repository"]
        ).stdout.strip()
        == "true"
    ):
        run(repo=repo, cmd=["git", "fetch", "--unshallow", "origin", BASE])
    run(
        repo=repo,
        cmd=[
            "git",
            "fetch",
            "origin",
            f"+refs/heads/{branch}:refs/remotes/origin/{branch}",
        ],
    )
    run(repo=repo, cmd=["git", "switch", "-C", branch, f"origin/{branch}"])
    if run(repo=repo, cmd=["git", "rebase", f"origin/{BASE}"], check=False).returncode:
        run(repo=repo, cmd=["git", "rebase", "--abort"])
        if _only_bot_commits(repo, f"origin/{BASE}", f"origin/{branch}"):
            print(f":: {branch} - bot-only rebase conflict, resetting to {BASE}")
            run(repo=repo, cmd=["git", "switch", "-C", branch, f"origin/{BASE}"])
            return
        msg = f"{branch}: rebase onto {BASE} conflicts; resolve it on the PR by hand"
        raise RuntimeError(msg)


def push_rebase(
    repo: Path, branch: str, forge: Forge | None, prs: list[dict]
) -> int | None:
    """Push an open PR's branch after `checkout` rebased it onto a newer base,
    so fixes on the base reach the PR without a new update; the PR number."""
    pr = _find_pr(prs, branch)
    if forge is None or pr is None:
        return None
    if (
        run(
            repo=repo,
            cmd=[
                "git",
                "merge-base",
                "--is-ancestor",
                f"origin/{BASE}",
                f"origin/{branch}",
            ],
            check=False,
        ).returncode
        == 0
    ):
        return None
    lease = capture(repo=repo, cmd=["git", "rev-parse", f"origin/{branch}"]).stdout
    run(
        repo=repo,
        cmd=[
            "git",
            "push",
            f"--force-with-lease=refs/heads/{branch}:{lease.strip()}",
            "origin",
            branch,
        ],
    )
    print(f":: {branch} - rebased onto {BASE}, pushed")
    return pr["number"]


def _same_repo(pr: dict) -> bool:
    head_repo = pr["head"].get("repo")
    base_repo = pr["base"].get("repo")
    if head_repo and base_repo:
        return head_repo.get("full_name") == base_repo.get("full_name")
    return True


def _find_pr(prs: list[dict], branch: str) -> dict | None:
    return next(
        (
            p
            for p in prs
            if p["head"]["ref"] == branch and p["base"]["ref"] == BASE and _same_repo(p)
        ),
        None,
    )


def publish(
    repo: Path,
    branch: str,
    message: str,
    forge: Forge | None,
    prs: list[dict],
    *,
    pr_message: str | None = None,
) -> int | None:
    """Push HEAD as `branch`, open/refresh its PR; returns the PR number."""
    if forge is None:
        print(f":: {branch} - dry-run, not pushing\n{message}\n")
        return None

    # The effect clone is `--depth 1` of main only, so the remote-tracking
    # ref for a leftover update branch (unmerged PR) is absent: the
    # up-to-date check below would be skipped and --force-with-lease would
    # reject with "stale info" for lack of a lease. Fetch it explicitly;
    # missing branch (first push) is fine.
    run(
        repo=repo,
        cmd=[
            "git",
            "fetch",
            "origin",
            f"+refs/heads/{branch}:refs/remotes/origin/{branch}",
        ],
        check=False,
    )

    # The branch is recreated or rebased each run, so the commit hash differs;
    # compare tree + commit message against the remote branch to avoid a
    # nightly force-push (and CI rerun) when nothing changed. Message is
    # part of the identity so convention changes still refresh the PR;
    # parents are ignored so main moving underneath does not force a re-push.
    remote = capture(
        repo=repo,
        cmd=["git", "rev-parse", "--verify", "--quiet", f"origin/{branch}"],
        check=False,
    )
    if (
        remote.returncode == 0
        and run(
            repo=repo,
            cmd=["git", "diff", "--quiet", f"origin/{branch}", "HEAD"],
            check=False,
        ).returncode
        == 0
        and capture(
            repo=repo, cmd=["git", "log", "-1", "--format=%B", f"origin/{branch}"]
        ).stdout.strip()
        == message.strip()
    ):
        print(f":: {branch} - remote branch up to date, skipping push")
        existing = _find_pr(prs, branch)
        if existing is not None:
            # existing PR whose checks finished before automerge was scheduled
            # (green race) is stuck forever; one targeted attempt unsticks it.
            forge.merge_if_green(existing["number"])
            return None
        # branch was pushed but PR creation failed (e.g. rate limited);
        # fall through to create it now.
    else:
        # Explicit lease value: the effect clone is single-branch, so git has
        # no fetch refspec for this branch and a bare --force-with-lease
        # assumes "must not exist on the remote" - rejecting the push with
        # "stale info" whenever a leftover branch exists (e.g. from an
        # unmerged or manually merged PR), even when the tracking ref matches
        # the remote exactly.
        lease = remote.stdout.strip() if remote.returncode == 0 else ""
        run(
            repo=repo,
            cmd=[
                "git",
                "push",
                f"--force-with-lease=refs/heads/{branch}:{lease}",
                "origin",
                branch,
            ],
        )

    display = pr_message or message
    title, _, rest = display.partition("\n\n")
    # rest is empty for single-unit branches; keep the full message
    # so the PR body is not blank.
    body = changelog.enrich(rest or display)

    existing = _find_pr(prs, branch)
    if existing is None:
        pr = forge.create_pull(title=title, head=branch, base=BASE, body=body)
        prs.append(pr)
        index = pr["number"]
        node_id = pr.get("node_id")
    else:
        index = existing["number"]
        node_id = existing.get("node_id")
        forge.update_pull(index, title=title, body=body)
    if node_id:
        forge.enable_automerge(index, node_id=node_id)
    else:
        forge.enable_automerge(index)
    return index


def sweep(forge: Forge | None, indexes: list[int]) -> None:
    # GitHub refuses automerge on a PR whose checks already passed, so a
    # PR that went green before enable_automerge stays open. By the end of the run CI is finished; one
    # merge attempt per touched PR either merges it now or no-ops.
    if forge is None:
        return
    for index in indexes:
        forge.merge_if_green(index)


def run_units(
    units: dict[str, Callable[[], int | None]], forge: Forge | None, kind: str
) -> int:
    """Process each unit in isolation, then sweep touched PRs; exit code."""
    # One failing unit must not abort the rest of the run. All units are
    # attempted; a failure still fails the run (red) so it is visible.
    failures: list[str] = []
    touched: list[int] = []
    rate_limited = False
    for unit, process in units.items():
        try:
            index = process()
            if index is not None:
                touched.append(index)
        except UnitFailure as e:
            if e.pr_index is not None:
                touched.append(e.pr_index)
            failures.extend(e.failed)
        except ForgeError as e:
            if e.rate_limited:
                # branch state is already reconciled next run (push dedupe +
                # missing-PR creation); a throttled forge is not a failure.
                print(
                    f":: {unit} - rate limited, deferring remaining {kind}s to next run: {e}"
                )
                rate_limited = True
                break
            print(f":: {unit} - FAILED, skipping: {e}")
            failures.append(unit)
        except Exception as e:  # noqa: BLE001
            print(f":: {unit} - FAILED, skipping: {e}")
            failures.append(unit)

    # PRs that went green before enable_automerge got no automerge. CI is
    # done by now: merge whatever is green.
    if not rate_limited:
        sweep(forge, touched)

    if failures:
        print(f":: {len(failures)} {kind}(s) failed: {', '.join(failures)}")
        return 1
    return 0
