"""Minimal safety-net tests for the risky paths: merge gating and git rebase."""

from __future__ import annotations

import contextlib
import io
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import pipeline
import update_queue
from forge import ForgeError, Github


class TestMergeGate(unittest.TestCase):
    """Never merge without a green nixbot/nix-build check on an open non-draft PR."""

    def _run(self, check_runs: list[dict], *, draft: bool = False) -> tuple[bool, int]:
        gh = Github("o", "r", "tok")
        gh._request = mock.Mock(
            side_effect=[
                {"state": "open", "draft": draft, "head": {"sha": "abc"}},
                {"check_runs": check_runs},
                None,
            ]
        )
        with contextlib.redirect_stdout(io.StringIO()):
            merged = gh.merge_if_green(7)
        return merged, gh._request.call_count

    def test_refuses_missing_pending_failed_or_draft(self):
        for runs, draft, expected_calls in (
            ([], False, 2),
            ([{"status": "in_progress", "conclusion": None}], False, 2),
            ([{"status": "completed", "conclusion": "failure"}], False, 2),
            ([{"status": "completed", "conclusion": "success"}], True, 1),
        ):
            merged, calls = self._run(runs, draft=draft)
            self.assertFalse(merged)
            self.assertEqual(calls, expected_calls)

    def test_merges_only_when_green(self):
        merged, calls = self._run([{"status": "completed", "conclusion": "success"}])
        self.assertTrue(merged)
        self.assertEqual(calls, 3)


class TestCheckout(unittest.TestCase):
    """Preserve human commits on rebase, auto-reset bot-only conflicts, merge green PRs first."""

    BRANCH = "update-flake-input-nixpkgs"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = {
            "GIT_AUTHOR_NAME": "human",
            "GIT_AUTHOR_EMAIL": "human@example.com",
            "GIT_COMMITTER_NAME": "human",
            "GIT_COMMITTER_EMAIL": "human@example.com",
            "GIT_CONFIG_GLOBAL": "/dev/null",
        }
        patcher = mock.patch.dict("os.environ", env)
        patcher.start()
        self.addCleanup(patcher.stop)

        self.origin = Path(tmp.name) / "origin"
        self.work = Path(tmp.name) / "work"
        self.origin.mkdir()
        self.git(self.origin, "init", "-q", "-b", "main")
        self.commit("flake.lock", "lock-0\n", "init")
        self.git(self.origin, "switch", "-qc", self.BRANCH)
        self.commit("flake.lock", "lock-1\n", "flake: update nixpkgs")
        self.commit("fix.nix", "fixed\n", "manual fix")
        self.git(self.origin, "switch", "-q", "main")
        self.commit("other.nix", "new\n", "other change")

    def git(self, repo: Path, *args: str) -> str:
        return subprocess.run(
            ["git", *args], cwd=repo, capture_output=True, text=True, check=True
        ).stdout

    def commit(self, path: str, content: str, message: str) -> None:
        (self.origin / path).write_text(content)
        self.git(self.origin, "add", path)
        self.git(self.origin, "commit", "-qm", message)

    def clone_and_checkout(
        self, branch: str, prs: list[dict], forge: mock.Mock | None = None
    ) -> None:
        subprocess.run(
            [
                "git",
                "clone",
                "-q",
                "--depth",
                "1",
                "--single-branch",
                "-b",
                "main",
                f"file://{self.origin}",
                str(self.work),
            ],
            check=True,
        )
        with (
            mock.patch("pipeline.BASE", "main"),
            contextlib.redirect_stdout(io.StringIO()),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            pipeline.checkout(self.work, branch, prs, forge=forge)

    def test_rebases_human_commits_onto_main(self):
        prs = [{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}, "number": 1}]
        self.clone_and_checkout(self.BRANCH, prs)
        subjects = self.git(self.work, "log", "--format=%s").splitlines()
        self.assertEqual(
            subjects, ["manual fix", "flake: update nixpkgs", "other change", "init"]
        )

    def test_human_conflict_raises_and_leaves_clean_tree(self):
        self.commit("fix.nix", "conflict\n", "conflicting change")
        prs = [{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}, "number": 1}]
        with self.assertRaisesRegex(RuntimeError, "conflicts"):
            self.clone_and_checkout(self.BRANCH, prs)
        self.assertEqual(self.git(self.work, "status", "--porcelain"), "")
        self.assertFalse((self.work / ".git" / "rebase-merge").exists())

    def test_bot_only_conflict_resets_to_main(self):
        bot_env = {
            "GIT_AUTHOR_NAME": "fosskar[bot]",
            "GIT_AUTHOR_EMAIL": "300917551+fosskar[bot]@users.noreply.github.com",
            "GIT_COMMITTER_NAME": "fosskar[bot]",
            "GIT_COMMITTER_EMAIL": "300917551+fosskar[bot]@users.noreply.github.com",
        }
        bot_branch = "update-flake-input-bot"
        self.git(self.origin, "switch", "-qc", bot_branch, "HEAD~1")
        with mock.patch.dict("os.environ", bot_env):
            self.commit("flake.lock", "lock-bot\n", "flake: update bot")
        self.git(self.origin, "switch", "-q", "main")
        self.commit("flake.lock", "lock-main\n", "flake: update other")

        prs = [{"head": {"ref": bot_branch}, "base": {"ref": "main"}, "number": 2}]
        self.clone_and_checkout(bot_branch, prs)
        self.assertEqual(
            self.git(self.work, "rev-parse", "HEAD"),
            self.git(self.origin, "rev-parse", "main"),
        )

    def test_green_pr_merges_before_rebase(self):
        prs = [{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}, "number": 3}]
        forge = mock.Mock()
        forge.merge_if_green.return_value = True
        self.clone_and_checkout(self.BRANCH, prs, forge=forge)
        forge.merge_if_green.assert_called_once_with(3)
        self.assertEqual(prs, [])
        self.assertEqual(
            self.git(self.work, "rev-parse", "HEAD"),
            self.git(self.origin, "rev-parse", "main"),
        )


def _make_pr(
    number: int,
    branch: str,
    merge_state: str,
    checks: tuple[tuple[str, str, str | None, int], ...]
    | list[tuple[str, str, str | None, int]]
    | None = None,
    *,
    automerge: bool = True,
    draft: bool = False,
    repo: str = "o/r",
    sha: str | None = None,
) -> dict:
    nodes = [
        {
            "__typename": "CheckRun",
            "name": name,
            "status": status,
            "conclusion": conclusion,
            "databaseId": db_id,
        }
        for name, status, conclusion, db_id in (checks or [])
    ]
    return {
        "number": number,
        "isDraft": draft,
        "headRefName": branch,
        "headRefOid": sha or f"sha-{number}",
        "headRepository": {"nameWithOwner": repo},
        "autoMergeRequest": {"mergeMethod": "SQUASH"} if automerge else None,
        "mergeStateStatus": merge_state,
        "commits": {
            "nodes": [{"commit": {"statusCheckRollup": {"contexts": {"nodes": nodes}}}}]
        },
    }


class TestMergeQueue(unittest.TestCase):
    """Serialize BEHIND green auto-merge PRs, putting nixpkgs last and respecting busy/failed states."""

    GREEN = ((Github.REQUIRED_CHECK, "COMPLETED", "SUCCESS", 10),)
    PENDING = ((Github.REQUIRED_CHECK, "IN_PROGRESS", None, 10),)
    FAILED = ((Github.REQUIRED_CHECK, "COMPLETED", "FAILURE", 10),)

    def test_prioritizes_non_nixpkgs_before_nixpkgs(self):
        pulls = [
            _make_pr(10, "update-flake-input-nixpkgs", "BEHIND", self.GREEN),
            _make_pr(12, "update-flake-input-umbriel", "BEHIND", self.GREEN),
            _make_pr(11, "update-flake-input-hex", "BEHIND", self.GREEN),
        ]
        action, candidates = update_queue.select_next(pulls)
        self.assertEqual(action, "advance")
        self.assertEqual([p["number"] for p in candidates], [11, 12, 10])

    def test_uses_latest_check_run_after_restart(self):
        restarted_green = [
            (Github.REQUIRED_CHECK, "COMPLETED", "FAILURE", 10),
            (Github.REQUIRED_CHECK, "COMPLETED", "SUCCESS", 20),
        ]
        pr = _make_pr(1, "update-flake-input-tangled", "BEHIND", restarted_green)
        self.assertEqual(update_queue.check_state(pr), "green")

    def test_busy_when_up_to_date_pr_is_building_or_clean(self):
        for state, checks in (("BLOCKED", self.PENDING), ("CLEAN", self.GREEN)):
            pulls = [
                _make_pr(1, "update-flake-input-hex", state, checks),
                _make_pr(2, "update-flake-input-umbriel", "BEHIND", self.GREEN),
            ]
            action, candidates = update_queue.select_next(pulls)
            self.assertTrue(action.startswith("busy:#1"))
            self.assertEqual(candidates, [])

    def test_failed_up_to_date_pr_does_not_block_healthy_behind_pr(self):
        pulls = [
            _make_pr(1, "update-flake-input-broken", "BLOCKED", self.FAILED),
            _make_pr(2, "update-flake-input-hex", "BEHIND", self.GREEN),
        ]
        action, candidates = update_queue.select_next(pulls)
        self.assertEqual(action, "advance")
        self.assertEqual([p["number"] for p in candidates], [2])

    def test_skips_failed_pending_dirty_draft_fork_and_non_automerge(self):
        forge = mock.Mock()
        forge.open_queue_pulls.return_value = [
            _make_pr(1, "update-flake-input-a", "BEHIND", self.FAILED),
            _make_pr(2, "update-flake-input-b", "BEHIND", self.PENDING),
            _make_pr(3, "update-flake-input-c", "DIRTY", self.GREEN),
            _make_pr(4, "update-flake-input-d", "BEHIND", self.GREEN, draft=True),
            _make_pr(5, "update-flake-input-e", "BEHIND", self.GREEN, automerge=False),
            _make_pr(6, "update-flake-input-f", "BEHIND", self.GREEN, repo="other/r"),
        ]
        with contextlib.redirect_stdout(io.StringIO()):
            updated = update_queue.advance_queue(
                forge, full_name="o/r", base="main", retry_delay=0
            )
        self.assertIsNone(updated)
        forge.update_branch.assert_not_called()

    def test_retries_unknown_merge_state_and_falls_through_on_conflict(self):
        forge = mock.Mock()
        forge.open_queue_pulls.side_effect = [
            [_make_pr(1, "update-flake-input-hex", "UNKNOWN", self.GREEN)],
            [
                _make_pr(1, "update-flake-input-hex", "BEHIND", self.GREEN),
                _make_pr(2, "update-flake-input-umbriel", "BEHIND", self.GREEN),
            ],
        ]
        forge.update_branch.side_effect = [False, True]
        with contextlib.redirect_stdout(io.StringIO()):
            updated = update_queue.advance_queue(
                forge, full_name="o/r", base="main", retry_delay=0
            )
        self.assertEqual(updated, 2)
        self.assertEqual(
            forge.update_branch.call_args_list,
            [
                mock.call(1, expected_head_sha="sha-1"),
                mock.call(2, expected_head_sha="sha-2"),
            ],
        )

    def test_github_update_branch_handles_races(self):
        gh = Github("o", "r", "tok")
        gh._request = mock.Mock(return_value={"message": "Updating"})
        self.assertTrue(gh.update_branch(5, expected_head_sha="abc"))
        for code in (409, 422):
            gh._request = mock.Mock(side_effect=ForgeError("race", status=code))
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertFalse(gh.update_branch(5, expected_head_sha="abc"))
        gh._request = mock.Mock(side_effect=ForgeError("boom", status=500))
        with self.assertRaises(ForgeError):
            gh.update_branch(5, expected_head_sha="abc")


if __name__ == "__main__":
    unittest.main()
