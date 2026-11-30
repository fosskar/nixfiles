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
from forge import Github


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


if __name__ == "__main__":
    unittest.main()
