"""Pure-logic tests; run at package build time (checkPhase), no network."""

from __future__ import annotations

import contextlib
import email.message
import io
import json
import subprocess
import tempfile
import unittest
import urllib.error
from pathlib import Path
from types import SimpleNamespace
from typing import ClassVar
from unittest import mock

import changelog
import pipeline
import update_effect
import update_flake_inputs
import update_packages
from forge import ForgeError, Github
from update_flake_inputs import FlakeInput
from update_packages import commit_message, group_packages, select_package

import packages
from packages import (
    Package,
    UpdateResult,
    classify,
    discover,
    nix_update_cmd,
    parse_update_script,
    script_cmd,
)


def pkg(name: str) -> Package:
    return Package(name, "nix-update", Path(f"packages/{name}"))


class TestPackageDiscovery(unittest.TestCase):
    def test_package_roots(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            classic = repo / "packages" / "classic"
            nested = repo / "nix" / "packages" / "nested"
            classic.mkdir(parents=True)
            nested.mkdir(parents=True)

            scripts = {"classic": ["nix-update"], "nested": ["nix-update"]}
            with mock.patch("packages._update_scripts", return_value=scripts):
                found = discover(repo)

            self.assertEqual([package.name for package in found], ["classic", "nested"])
            self.assertEqual([package.path for package in found], [classic, nested])
            self.assertEqual(found[0].update_args, ["nix-update"])


class TestGrouping(unittest.TestCase):
    def test_shared_prefix_grouped(self):
        groups = group_packages([pkg("netbird-client"), pkg("netbird-server")])
        self.assertEqual(list(groups), ["netbird"])
        self.assertEqual(len(groups["netbird"]), 2)

    def test_singleton_keeps_full_name(self):
        groups = group_packages([pkg("garage-ui"), pkg("example")])
        self.assertEqual(list(groups), ["example", "garage-ui"])

    def test_select_package_preserves_group_key(self):
        groups = group_packages(
            [pkg("netbird-client"), pkg("netbird-server"), pkg("example")]
        )
        selected = select_package(groups, "netbird-client")
        self.assertEqual(list(selected), ["netbird"])
        self.assertEqual([p.name for p in selected["netbird"]], ["netbird-client"])


class TestCommitMessage(unittest.TestCase):
    def test_single(self):
        self.assertEqual(
            commit_message("example", ["example: 1 -> 2"]), "example: 1 -> 2"
        )

    def test_group_gets_header(self):
        msg = commit_message("netbird", ["a: 1 -> 2", "b: 1 -> 2"])
        self.assertEqual(msg.splitlines()[0], "update netbird")
        self.assertIn("a: 1 -> 2", msg)
        self.assertIn("b: 1 -> 2", msg)


class TestProcessGroupFailure(unittest.TestCase):
    """A failing group member must not discard earlier members' updates."""

    def test_failed_member_reset_alone(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            git = ["git", "-c", "user.name=t", "-c", "user.email=t@t"]
            for name in ("a-one", "a-two"):
                (repo / "packages" / name).mkdir(parents=True)
                (repo / "packages" / name / "package.nix").write_text("old\n")
            for cmd in (
                ["git", "init", "-q", "-b", "main"],
                ["git", "add", "."],
                [*git, "commit", "-qm", "init"],
                ["git", "update-ref", "refs/remotes/origin/main", "HEAD"],
            ):
                subprocess.run(cmd, cwd=repo, check=True)

            def fake_update(repo: Path, pkg: Package) -> UpdateResult:
                (pkg.path / "package.nix").write_text("new\n")
                if pkg.name == "a-two":
                    raise subprocess.CalledProcessError(1, "nix-update")
                return UpdateResult(pkg.name, True, f"{pkg.name}: 1 -> 2")

            nix_calls: list[list[str]] = []

            def fake_run(cmd, repo, check=True):
                if cmd[0] == "nix":
                    nix_calls.append(cmd)
                    return SimpleNamespace(returncode=0)
                if cmd[:2] == ["git", "commit"]:
                    cmd = [*git, *cmd[1:]]
                return subprocess.run(cmd, cwd=repo, check=check)

            pkgs = [
                Package(n, "nix-update", repo / "packages" / n)
                for n in ("a-one", "a-two")
            ]
            with (
                mock.patch("update_packages.update", side_effect=fake_update),
                mock.patch("update_packages.run", side_effect=fake_run),
                mock.patch("update_packages.pipeline.publish", return_value=9),
                contextlib.redirect_stdout(io.StringIO()),
                self.assertRaises(pipeline.UnitFailure) as ctx,
            ):
                update_packages.process_group(repo, "a", pkgs, None, [])

            self.assertEqual(ctx.exception.failed, ["a-two"])
            self.assertEqual(ctx.exception.pr_index, 9)

            show = subprocess.run(
                ["git", "show", "--name-only", "--format=%s", "HEAD"],
                cwd=repo,
                capture_output=True,
                text=True,
                check=True,
            ).stdout.split()
            self.assertEqual(
                show, ["a-one:", "1", "->", "2", "packages/a-one/package.nix"]
            )
            self.assertEqual(
                (repo / "packages" / "a-two" / "package.nix").read_text(), "old\n"
            )
            self.assertEqual(nix_calls, [["nix", "fmt", "--", "packages/a-one"]])

    def test_run_units_fails_and_still_sweeps_partial_pr(self):
        forge_mock = mock.Mock()

        def failing_unit():
            raise pipeline.UnitFailure(["a-two"], pr_index=9)

        with contextlib.redirect_stdout(io.StringIO()):
            rc = pipeline.run_units({"a": failing_unit}, forge_mock, "group")
        self.assertEqual(rc, 1)
        forge_mock.merge_if_green.assert_called_once_with(9)


class TestProcessGroupNoUpdate(unittest.TestCase):
    def test_no_update_pushes_rebase(self):
        forge_mock = mock.Mock()
        prs = [{"head": {"ref": "update-package-a"}, "base": {"ref": "main"}}]
        pkgs = [Package("a", "nix-update", Path("/repo/packages/a"))]
        with (
            mock.patch("update_packages.pipeline.checkout"),
            mock.patch("update_packages.update", return_value=UpdateResult("a", False)),
            mock.patch(
                "update_packages.pipeline.push_rebase", return_value=4
            ) as push_rebase,
            mock.patch("update_packages.pipeline.publish") as publish,
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(
                update_packages.process_group(
                    Path("/repo"), "a", pkgs, forge_mock, prs
                ),
                4,
            )
        push_rebase.assert_called_once_with(
            Path("/repo"), "update-package-a", forge_mock, prs
        )
        publish.assert_not_called()


class TestChangelog(unittest.TestCase):
    COMPARE = "Diff: https://github.com/o/r/compare/v1.0.0...v1.1.0"

    def test_dedupe_same_release(self):
        msg = f"{self.COMPARE}\n\n{self.COMPARE}"
        with mock.patch.object(changelog, "_release_body", return_value="NOTES"):
            out = changelog.enrich(msg)
        self.assertEqual(out.count("<details>"), 1)

    def test_truncation(self):
        with mock.patch.object(changelog, "_release_body", return_value="x" * 5000):
            out = changelog.enrich(self.COMPARE, max_len=100)
        self.assertIn("(truncated)", out)

    def test_commit_sha_skips_lookup(self):
        msg = f"Diff: https://github.com/o/r/compare/{'a' * 40}...{'b' * 40}"
        with mock.patch.object(changelog, "_release_body") as body:
            self.assertEqual(changelog.enrich(msg), msg)
        body.assert_not_called()

    def test_no_notes_no_details(self):
        with mock.patch.object(changelog, "_release_body", return_value=None):
            out = changelog.enrich(self.COMPARE)
        self.assertNotIn("<details>", out)

    def test_truncation_closes_open_code_fence(self):
        body = "intro\n```nix\n" + "a = 1;\n" * 50 + "```"
        with mock.patch.object(changelog, "_release_body", return_value=body):
            out = changelog.enrich(self.COMPARE, max_len=40)
        self.assertIn("```\n\n… (truncated)\n\n</details>", out)

    def test_release_body_uses_forge_token_and_quotes_tag(self):
        changelog._cache.clear()
        resp = mock.MagicMock()
        resp.__enter__.return_value.read.return_value = b'{"body": "ok"}'
        with (
            mock.patch.dict("os.environ", {"FORGE_TOKEN": "ftok"}, clear=True),
            mock.patch("changelog.urllib.request.urlopen", return_value=resp) as uopen,
            mock.patch("changelog.json.load", return_value={"body": "notes"}),
        ):
            self.assertEqual(changelog._release_body("o", "r", "pkg/v1+1"), "notes")
        req = uopen.call_args[0][0]
        self.assertEqual(
            req.full_url,
            "https://api.github.com/repos/o/r/releases/tags/pkg%2Fv1%2B1",
        )
        self.assertEqual(req.get_header("Authorization"), "Bearer ftok")


class TestFixStaleUrls(unittest.TestCase):
    def test_empty_message_unchanged(self):
        self.assertEqual(changelog.fix_stale_urls(""), "")

    def test_rewrites_changelog_line(self):
        msg = (
            "limux: 0.1.19 -> 0.1.21\n\n"
            "Changelog: https://github.com/am-will/limux/releases/tag/v0.1.19"
        )
        out = changelog.fix_stale_urls(msg)
        lines = out.splitlines()
        self.assertEqual(lines[0], "limux: 0.1.19 -> 0.1.21")
        self.assertEqual(
            lines[-1],
            "Changelog: https://github.com/am-will/limux/releases/tag/v0.1.21",
        )

    def test_diff_line_untouched(self):
        diff = "Diff: https://github.com/o/r/compare/v1.0.0...v1.1.0"
        msg = f"r: 1.0.0 -> 1.1.0\n\n{diff}"
        out = changelog.fix_stale_urls(msg)
        self.assertEqual(out.splitlines()[-1], diff)

    def test_no_title_match_unchanged(self):
        msg = (
            "update netbird\n\n"
            "Changelog: https://github.com/netbirdio/netbird/releases/tag/v0.1.0"
        )
        self.assertEqual(changelog.fix_stale_urls(msg), msg)

    def test_old_equals_new_unchanged(self):
        msg = (
            "limux: 0.1.19 -> 0.1.19\n\n"
            "Changelog: https://github.com/am-will/limux/releases/tag/v0.1.19"
        )
        self.assertEqual(changelog.fix_stale_urls(msg), msg)


class TestFlakeInputs(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.repo = Path(self._tmp.name)
        root_lock = {
            "root": "root",
            "nodes": {
                "root": {
                    "inputs": {
                        "nixpkgs": "nixpkgs",
                        "home-manager": "home-manager",
                        "aliased": ["nixpkgs"],
                    }
                },
                "nixpkgs": {
                    "locked": {
                        "type": "github",
                        "owner": "NixOS",
                        "repo": "nixpkgs",
                        "rev": "aaa111",
                    }
                },
                "home-manager": {
                    "locked": {
                        "type": "github",
                        "owner": "nix-community",
                        "repo": "home-manager",
                        "rev": "bbb222",
                    }
                },
            },
        }
        (self.repo / "flake.nix").write_text("{}")
        (self.repo / "flake.lock").write_text(json.dumps(root_lock))
        # nested flake without a lock file: skipped
        (self.repo / "templates" / "rust").mkdir(parents=True)
        (self.repo / "templates" / "rust" / "flake.nix").write_text("{}")
        # nested flake with its own lock file
        sub_lock = {
            "root": "root",
            "nodes": {
                "root": {"inputs": {"foo": "foo"}},
                "foo": {
                    "locked": {
                        "type": "github",
                        "owner": "acme",
                        "repo": "foo",
                        "rev": "ddd444",
                    }
                },
            },
        }
        (self.repo / "sub").mkdir()
        (self.repo / "sub" / "flake.nix").write_text("{}")
        (self.repo / "sub" / "flake.lock").write_text(json.dumps(sub_lock))

    def discover(self, exclude: list[str] | None = None):
        with mock.patch("builtins.print"):
            return update_flake_inputs.discover_inputs(self.repo, exclude or [])

    def test_discover_inputs(self):
        inputs = self.discover()
        self.assertEqual(
            [inp.unit for inp in inputs],
            ["home-manager", "nixpkgs", "sub#foo"],
        )
        self.assertEqual(
            inputs[:2],
            [
                update_flake_inputs.FlakeInput(".", "home-manager"),
                update_flake_inputs.FlakeInput(".", "nixpkgs"),
            ],
        )
        self.assertEqual(inputs[2], update_flake_inputs.FlakeInput("sub", "foo"))

    def test_discover_exclude_nested_glob(self):
        units = [inp.unit for inp in self.discover(["sub#*"])]
        self.assertEqual(units, ["home-manager", "nixpkgs"])

    def test_discover_exclude_root_input(self):
        units = [inp.unit for inp in self.discover(["nixpkgs"])]
        self.assertEqual(units, ["home-manager", "sub#foo"])

    def test_branch_names(self):
        self.assertEqual(
            update_flake_inputs.FlakeInput(".", "nixpkgs").branch,
            "update-flake-input-nixpkgs",
        )
        self.assertEqual(
            update_flake_inputs.FlakeInput("sub", "foo").branch,
            "update-flake-input-sub-foo",
        )

    def test_locked_rev_returns_locked_dict(self):
        inp = update_flake_inputs.FlakeInput(".", "nixpkgs")
        self.assertEqual(
            update_flake_inputs._locked_rev(self.repo, inp),
            {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": "aaa111"},
        )

    def test_no_update_pushes_rebase(self):
        inp = update_flake_inputs.FlakeInput(".", "nixpkgs")
        forge_mock = mock.Mock()
        prs = [{"head": {"ref": inp.branch}, "base": {"ref": "main"}, "number": 5}]
        with (
            mock.patch("update_flake_inputs.pipeline.checkout"),
            mock.patch(
                "update_flake_inputs.run", return_value=SimpleNamespace(returncode=0)
            ),
            mock.patch(
                "update_flake_inputs.pipeline.push_rebase", return_value=5
            ) as push_rebase,
            mock.patch("update_flake_inputs.pipeline.publish") as publish,
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(
                update_flake_inputs.process_input(self.repo, inp, forge_mock, prs), 5
            )
        push_rebase.assert_called_once_with(self.repo, inp.branch, forge_mock, prs)
        publish.assert_not_called()

    def test_update_runs_hash_refresh_and_commits_it(self):
        git = ["git", "-c", "user.name=t", "-c", "user.email=t@t"]
        subprocess.run(["git", "init", "-q"], cwd=self.repo, check=True)
        script = self.repo / "packages" / "caddy" / "update.sh"
        script.parent.mkdir(parents=True)
        script.write_text("#!/usr/bin/env nix\n# --hash-only\n")
        script.chmod(0o755)
        (script.parent / "package.nix").write_text("old\n")
        # executable but without --hash-only: skipped during flake input bumps
        plain = self.repo / "packages" / "plain" / "update.sh"
        plain.parent.mkdir(parents=True)
        plain.write_text("#!/bin/sh\n")
        plain.chmod(0o755)
        # not executable: no update.sh hook to run
        (self.repo / "packages" / "other").mkdir()
        (self.repo / "packages" / "other" / "update.sh").write_text("# --hash-only\n")
        subprocess.run(["git", "add", "-A"], cwd=self.repo, check=True)
        subprocess.run([*git, "commit", "-qm", "init"], cwd=self.repo, check=True)

        nix_calls: list[list[str]] = []

        def fake_run(cmd, repo, check=True):
            if cmd[0] == "nix":
                nix_calls.append(cmd)
                if cmd[1:3] == ["flake", "update"]:
                    (self.repo / "flake.lock").write_text("{}")
                else:
                    (script.parent / "package.nix").write_text("new\n")
                return SimpleNamespace(returncode=0)
            if cmd[:2] == ["git", "commit"]:
                cmd = [*git, *cmd[1:]]
            return subprocess.run(cmd, cwd=repo, check=check)

        inp = update_flake_inputs.FlakeInput(".", "nixpkgs")
        with (
            mock.patch("update_flake_inputs.pipeline.checkout"),
            mock.patch("update_flake_inputs.run", side_effect=fake_run),
            mock.patch("update_flake_inputs._locked_rev", return_value=None),
            mock.patch(
                "update_flake_inputs.pipeline.publish", return_value=None
            ) as publish,
            contextlib.redirect_stdout(io.StringIO()),
        ):
            update_flake_inputs.process_input(self.repo, inp, None, [])

        self.assertEqual(
            nix_calls,
            [
                ["nix", "flake", "update", "nixpkgs"],
                ["nix", str(script), "--hash-only"],
            ],
        )
        files = subprocess.run(
            ["git", "show", "--name-only", "--format=", "HEAD"],
            cwd=self.repo,
            capture_output=True,
            text=True,
            check=True,
        ).stdout.split()
        self.assertEqual(files, ["flake.lock", "packages/caddy/package.nix"])
        publish.assert_called_once()

    def test_commit_message_github_diff_url(self):
        old = {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": "aaa111"}
        new = {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": "ccc333"}
        inp = update_flake_inputs.FlakeInput(".", "nixpkgs")
        msg = update_flake_inputs.commit_message(inp, old, new)
        self.assertEqual(
            msg,
            "flake: update nixpkgs\n\n"
            "Diff: https://github.com/NixOS/nixpkgs/compare/aaa111...ccc333",
        )

    def test_commit_message_nested_title(self):
        inp = update_flake_inputs.FlakeInput("sub", "foo")
        old = {"type": "github", "owner": "acme", "repo": "foo", "rev": "ddd444"}
        new = {"type": "github", "owner": "acme", "repo": "foo", "rev": "eee555"}
        msg = update_flake_inputs.commit_message(inp, old, new)
        self.assertEqual(
            msg,
            "flake: update sub#foo\n\n"
            "Diff: https://github.com/acme/foo/compare/ddd444...eee555",
        )

    def test_commit_message_no_old(self):
        new = {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": "ccc333"}
        inp = update_flake_inputs.FlakeInput(".", "nixpkgs")
        msg = update_flake_inputs.commit_message(inp, None, new)
        self.assertEqual(msg, "flake: update nixpkgs")

    def test_commit_message_non_github_no_diff(self):
        old = {"type": "git", "owner": "NixOS", "repo": "nixpkgs", "rev": "aaa111"}
        new = {"type": "git", "owner": "NixOS", "repo": "nixpkgs", "rev": "ccc333"}
        inp = update_flake_inputs.FlakeInput(".", "nixpkgs")
        msg = update_flake_inputs.commit_message(inp, old, new)
        self.assertEqual(msg, "flake: update nixpkgs")
        self.assertNotIn("Diff:", msg)

    def test_commit_message_same_rev_no_diff(self):
        rev = {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": "aaa111"}
        inp = update_flake_inputs.FlakeInput(".", "nixpkgs")
        self.assertEqual(
            update_flake_inputs.commit_message(inp, rev, rev),
            "flake: update nixpkgs",
        )

    def test_hash_refresh_skips_non_nixpkgs_and_nested_inputs(self):
        script = self.repo / "packages" / "caddy" / "update.sh"
        script.parent.mkdir(parents=True)
        script.write_text("#!/usr/bin/env nix\n# --hash-only\n")
        script.chmod(0o755)
        with mock.patch("update_flake_inputs.run") as run_mock:
            self.assertEqual(
                update_flake_inputs.refresh_package_hashes(
                    self.repo, FlakeInput(".", "home-manager")
                ),
                [],
            )
            self.assertEqual(
                update_flake_inputs.refresh_package_hashes(
                    self.repo, FlakeInput("sub", "nixpkgs")
                ),
                [],
            )
        run_mock.assert_not_called()


class TestParseOrigin(unittest.TestCase):
    def test_https_with_credentials(self):
        self.assertEqual(
            pipeline.parse_origin(
                "https://x-access-token:tok@github.com/fosskar/nixfiles.git"
            ),
            ("github.com", "fosskar", "nixfiles"),
        )

    def test_plain_https_without_git_suffix(self):
        self.assertEqual(
            pipeline.parse_origin("https://github.com/owner/repo"),
            ("github.com", "owner", "repo"),
        )

    def test_ssh_scp_form(self):
        self.assertEqual(
            pipeline.parse_origin("git@github.com:o/r.git"),
            ("github.com", "o", "r"),
        )

    def test_non_owner_repo_path_exits(self):
        with self.assertRaises(SystemExit):
            pipeline.parse_origin("https://host/a/b/c")

    def test_unparseable_url_exits(self):
        with self.assertRaises(SystemExit):
            pipeline.parse_origin("/local/path")


class TestForgeRetryStatus(unittest.TestCase):
    def _exhaust(self, exc: Exception, method: str = "GET") -> ForgeError:
        gh = Github("o", "r", "tok")
        self.urlopen = mock.Mock(side_effect=exc)
        with (
            mock.patch("forge._BACKOFF", (0,)),
            mock.patch("forge.time.sleep"),
            mock.patch("forge.urllib.request.urlopen", self.urlopen),
            contextlib.redirect_stdout(io.StringIO()),
            self.assertRaises(ForgeError) as ctx,
        ):
            gh._request(method, "https://h/x")
        return ctx.exception

    def test_write_not_retried_on_network_error(self):
        self._exhaust(urllib.error.URLError("down"), method="POST")
        self.assertEqual(self.urlopen.call_count, 1)

    def test_exhausted_429_carries_status(self):
        err = urllib.error.HTTPError(
            "https://h/x", 429, "Too Many Requests", email.message.Message(), None
        )
        exc = self._exhaust(err)
        self.assertEqual(exc.status, 429)
        self.assertTrue(exc.rate_limited)

    def test_403_primary_rate_limit_retried_and_marked(self):
        headers = email.message.Message()
        headers["X-RateLimit-Remaining"] = "0"
        err = urllib.error.HTTPError("https://h/x", 403, "Forbidden", headers, None)
        exc = self._exhaust(err)
        self.assertEqual(exc.status, 403)
        self.assertTrue(exc.rate_limited)
        self.assertEqual(self.urlopen.call_count, 2)

    def test_403_long_retry_after_defers_without_sleeping(self):
        headers = email.message.Message()
        headers["Retry-After"] = "3600"
        err = urllib.error.HTTPError("https://h/x", 403, "Forbidden", headers, None)
        exc = self._exhaust(err)
        self.assertEqual(exc.status, 403)
        self.assertTrue(exc.rate_limited)
        self.assertEqual(self.urlopen.call_count, 1)

    def test_transient_502_retried_on_get_only(self):
        err = urllib.error.HTTPError(
            "https://h/x", 502, "Bad Gateway", email.message.Message(), None
        )
        self._exhaust(err, method="GET")
        self.assertEqual(self.urlopen.call_count, 2)
        self._exhaust(err, method="POST")
        self.assertEqual(self.urlopen.call_count, 1)

    def test_exhausted_urlerror_has_no_status(self):
        self.assertIsNone(self._exhaust(urllib.error.URLError("down")).status)

    def test_read_timeout_retried(self):
        self.assertIn("retries exhausted", str(self._exhaust(TimeoutError("read"))))


class TestPublishSkipPush(unittest.TestCase):
    """Remote branch already up to date: never push, but ensure a PR exists."""

    BRANCH = "update-flake-input-nixpkgs"
    MESSAGE = "flake: update nixpkgs"

    def _publish(self, prs: list[dict], forge_mock: mock.Mock) -> int | None:
        self.run_cmds: list[list[str]] = []

        def fake_run(*, repo, cmd, check=True):
            self.run_cmds.append(cmd)
            return SimpleNamespace(returncode=0)  # fetch ok, diff --quiet clean

        def fake_capture(*, repo, cmd, check=True):
            if "rev-parse" in cmd:
                return SimpleNamespace(returncode=0, stdout="deadbeef\n")
            if "log" in cmd:
                return SimpleNamespace(returncode=0, stdout=self.MESSAGE + "\n")
            raise AssertionError(f"unexpected capture: {cmd}")

        with (
            mock.patch("pipeline.run", side_effect=fake_run),
            mock.patch("pipeline.capture", side_effect=fake_capture),
            mock.patch("pipeline.changelog.enrich", side_effect=lambda b: b),
            mock.patch("pipeline.BASE", "main"),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            return pipeline.publish(
                Path("/repo"), self.BRANCH, self.MESSAGE, forge_mock, prs
            )

    def test_existing_pr_only_pokes_merge(self):
        forge_mock = mock.Mock()
        prs = [{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}, "number": 7}]
        self.assertIsNone(self._publish(prs, forge_mock))
        forge_mock.merge_if_green.assert_called_once_with(7)
        forge_mock.create_pull.assert_not_called()

    def test_missing_pr_created_without_push(self):
        forge_mock = mock.Mock()
        forge_mock.create_pull.return_value = {"number": 12}
        prs: list[dict] = []
        self.assertEqual(self._publish(prs, forge_mock), 12)
        forge_mock.create_pull.assert_called_once_with(
            title=self.MESSAGE, head=self.BRANCH, base="main", body=self.MESSAGE
        )
        forge_mock.enable_automerge.assert_called_once_with(12)
        self.assertEqual(prs, [{"number": 12}])
        self.assertFalse(any("push" in cmd for cmd in self.run_cmds))


class TestCheckout(unittest.TestCase):
    """An open PR's branch is rebased onto main; without a PR it starts from main."""

    BRANCH = "update-flake-input-nixpkgs"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = {
            "GIT_AUTHOR_NAME": "t",
            "GIT_AUTHOR_EMAIL": "t@t",
            "GIT_COMMITTER_NAME": "t",
            "GIT_COMMITTER_EMAIL": "t@t",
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
        self.commit("crowdsec.nix", "fixed\n", "crowdsec: migrate")
        self.git(self.origin, "switch", "-q", "main")
        self.commit("other.nix", "new\n", "other: change")

    def git(self, repo: Path, *args: str) -> str:
        return subprocess.run(
            ["git", *args], cwd=repo, capture_output=True, text=True, check=True
        ).stdout

    def commit(self, path: str, content: str, message: str) -> None:
        (self.origin / path).write_text(content)
        self.git(self.origin, "add", path)
        self.git(self.origin, "commit", "-qm", message)

    def checkout(self, prs: list[dict]) -> None:
        # the effect clone is shallow and single-branch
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
            pipeline.checkout(self.work, self.BRANCH, prs)

    def subjects(self) -> list[str]:
        return self.git(self.work, "log", "--format=%s").split("\n")[:-1]

    def test_open_pr_rebased_onto_main(self):
        self.checkout([{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}}])
        self.assertEqual(
            self.subjects(),
            ["crowdsec: migrate", "flake: update nixpkgs", "other: change", "init"],
        )
        self.assertEqual(
            self.git(self.work, "branch", "--show-current"), f"{self.BRANCH}\n"
        )

    def test_no_pr_starts_from_main(self):
        self.checkout([])
        self.assertEqual(
            self.git(self.work, "rev-parse", "HEAD"),
            self.git(self.origin, "rev-parse", "main"),
        )

    def push_rebase(self, prs: list[dict]) -> int | None:
        with (
            mock.patch("pipeline.BASE", "main"),
            contextlib.redirect_stdout(io.StringIO()),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            return pipeline.push_rebase(self.work, self.BRANCH, mock.Mock(), prs)

    def test_push_rebase_pushes_branch_behind_main(self):
        prs = [{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}, "number": 3}]
        self.checkout(prs)
        self.assertEqual(self.push_rebase(prs), 3)
        self.assertEqual(
            self.git(self.origin, "log", "--format=%s", self.BRANCH).split("\n")[:-1],
            ["crowdsec: migrate", "flake: update nixpkgs", "other: change", "init"],
        )

    def test_push_rebase_skips_branch_on_main(self):
        self.git(self.origin, "switch", "-q", self.BRANCH)
        self.git(self.origin, "rebase", "-q", "main")
        self.git(self.origin, "switch", "-q", "main")
        before = self.git(self.origin, "rev-parse", self.BRANCH)
        prs = [{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}, "number": 3}]
        self.checkout(prs)
        self.assertIsNone(self.push_rebase(prs))
        self.assertEqual(self.git(self.origin, "rev-parse", self.BRANCH), before)

    def test_push_rebase_without_pr_is_noop(self):
        self.checkout([])
        self.assertIsNone(self.push_rebase([]))
        self.assertEqual(
            self.git(self.origin, "log", "-1", "--format=%s", self.BRANCH),
            "crowdsec: migrate\n",
        )

    def test_conflict_raises_and_leaves_clean_tree(self):
        self.commit("crowdsec.nix", "conflicting\n", "crowdsec: conflicting change")
        with self.assertRaisesRegex(RuntimeError, "conflicts"):
            self.checkout([{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}}])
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
            pipeline.checkout(
                self.work,
                bot_branch,
                [{"head": {"ref": bot_branch}, "base": {"ref": "main"}, "number": 8}],
            )
        self.assertEqual(
            self.git(self.work, "rev-parse", "HEAD"),
            self.git(self.origin, "rev-parse", "main"),
        )

    def test_green_open_pr_merged_before_rebase(self):
        prs = [{"head": {"ref": self.BRANCH}, "base": {"ref": "main"}, "number": 3}]
        forge_mock = mock.Mock()
        forge_mock.merge_if_green.return_value = True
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
            pipeline.checkout(self.work, self.BRANCH, prs, forge=forge_mock)
        forge_mock.merge_if_green.assert_called_once_with(3)
        self.assertEqual(prs, [])
        self.assertEqual(
            self.git(self.work, "rev-parse", "HEAD"),
            self.git(self.origin, "rev-parse", "main"),
        )

    def test_find_pr_ignores_fork_prs(self):
        prs = [
            {
                "head": {"ref": self.BRANCH, "repo": {"full_name": "other/repo"}},
                "base": {"ref": "main", "repo": {"full_name": "owner/repo"}},
                "number": 99,
            }
        ]
        with mock.patch("pipeline.BASE", "main"):
            self.assertIsNone(pipeline._find_pr(prs, self.BRANCH))


class TestRateLimitDeferral(unittest.TestCase):
    """A 429 from the forge defers the input; anything else is a failure."""

    def _main(self, exc: Exception) -> int:
        with (
            mock.patch("sys.argv", ["update_flake_inputs"]),
            mock.patch(
                "update_flake_inputs.discover_inputs",
                return_value=[FlakeInput(".", "nixpkgs")],
            ),
            mock.patch(
                "update_flake_inputs.pipeline.connect",
                return_value=(mock.Mock(), []),
            ),
            mock.patch("update_flake_inputs.pipeline.sweep"),
            mock.patch("update_flake_inputs.process_input", side_effect=exc),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            return update_flake_inputs.main()

    def test_429_deferred_not_a_failure(self):
        self.assertEqual(self._main(ForgeError("throttled", status=429)), 0)

    def test_403_rate_limit_deferred_and_stops_loop(self):
        calls = 0

        def boom(*_args):
            nonlocal calls
            calls += 1
            raise ForgeError("throttled", status=403, rate_limited=True)

        with contextlib.redirect_stdout(io.StringIO()):
            rc = pipeline.run_units({"a": boom, "b": boom}, mock.Mock(), "input")
        self.assertEqual(rc, 0)
        self.assertEqual(calls, 1)

    def test_other_status_still_fails(self):
        self.assertEqual(self._main(ForgeError("boom", status=None)), 1)


class TestGithubRequestShape(unittest.TestCase):
    """merge_if_green must verify CI, then emit the exact REST merge request."""

    @staticmethod
    def _resp(payload: dict) -> mock.MagicMock:
        resp = mock.MagicMock()
        resp.__enter__.return_value.read.return_value = json.dumps(payload).encode()
        return resp

    def test_open_pulls_paginates(self):
        gh = Github("owner", "repo", "tok")
        gh._request = mock.Mock(
            side_effect=[[{"number": i} for i in range(100)], [{"number": 100}]]
        )
        pulls = gh.open_pulls()
        self.assertEqual(len(pulls), 101)
        self.assertEqual(
            gh._request.call_args_list,
            [
                mock.call(
                    "GET",
                    "https://api.github.com/repos/owner/repo/pulls?state=open&per_page=100&page=1",
                ),
                mock.call(
                    "GET",
                    "https://api.github.com/repos/owner/repo/pulls?state=open&per_page=100&page=2",
                ),
            ],
        )

    def test_merge_request_method_url_auth_body(self):
        gh = Github("owner", "repo", "tok")
        urlopen = mock.Mock(
            side_effect=[
                self._resp(
                    {"state": "open", "draft": False, "head": {"sha": "abc123"}}
                ),
                self._resp(
                    {"check_runs": [{"status": "completed", "conclusion": "success"}]}
                ),
                self._resp({}),
            ]
        )
        with (
            mock.patch("forge.urllib.request.urlopen", urlopen),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertTrue(gh.merge_if_green(7))
        pull, checks, merge = (call[0][0] for call in urlopen.call_args_list)
        self.assertEqual(pull.get_method(), "GET")
        self.assertEqual(
            pull.full_url, "https://api.github.com/repos/owner/repo/pulls/7"
        )
        self.assertEqual(checks.get_method(), "GET")
        self.assertEqual(
            checks.full_url,
            "https://api.github.com/repos/owner/repo/commits/abc123"
            "/check-runs?check_name=nixbot%2Fnix-build&filter=latest",
        )
        self.assertEqual(merge.get_method(), "PUT")
        self.assertEqual(
            merge.full_url, "https://api.github.com/repos/owner/repo/pulls/7/merge"
        )
        self.assertEqual(merge.get_header("Authorization"), "Bearer tok")
        self.assertEqual(merge.get_header("Accept"), "application/vnd.github+json")
        self.assertEqual(merge.get_header("User-agent"), "nixfiles-updater")
        self.assertEqual(
            json.loads(merge.data), {"merge_method": "squash", "sha": "abc123"}
        )


class TestGithubMergeIfGreen(unittest.TestCase):
    """405/409 are expected races and stay silent; other failures print."""

    _GREEN: ClassVar = {
        "check_runs": [{"status": "completed", "conclusion": "success"}]
    }

    def _merge(self, exc: Exception | None) -> tuple[bool, str]:
        gh = Github("o", "r", "tok")
        gh._request = mock.Mock(
            side_effect=[{"head": {"sha": "abc"}}, self._GREEN, exc or None]
        )
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            merged = gh.merge_if_green(7)
        return merged, out.getvalue()

    def test_405_silent(self):
        self.assertEqual(self._merge(ForgeError("pending", status=405)), (False, ""))

    def test_409_silent(self):
        self.assertEqual(self._merge(ForgeError("head moved", status=409)), (False, ""))

    def test_other_status_prints_but_does_not_raise(self):
        merged, out = self._merge(ForgeError("forbidden", status=403))
        self.assertFalse(merged)
        self.assertIn("merge attempt failed", out)

    def test_success_prints_merged(self):
        merged, out = self._merge(None)
        self.assertTrue(merged)
        self.assertIn("merged directly", out)


class TestGithubMergeGate(unittest.TestCase):
    """No merge without a green nixbot/nix-build check run on the PR head."""

    def _merge(
        self, check_runs: list[dict], *, pr: dict | None = None
    ) -> tuple[mock.Mock, bool, str]:
        gh = Github("o", "r", "tok")
        gh._request = mock.Mock(
            side_effect=[
                pr or {"state": "open", "draft": False, "head": {"sha": "abc"}},
                {"check_runs": check_runs},
                None,
            ]
        )
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            merged = gh.merge_if_green(7)
        return gh._request, merged, out.getvalue()

    def test_no_check_runs_skips_merge(self):
        request, merged, out = self._merge([])
        self.assertFalse(merged)
        self.assertEqual(request.call_count, 2)
        self.assertIn("not green", out)

    def test_pending_run_skips_merge(self):
        request, merged, _ = self._merge(
            [{"status": "in_progress", "conclusion": None}]
        )
        self.assertFalse(merged)
        self.assertEqual(request.call_count, 2)

    def test_failed_run_skips_merge(self):
        request, merged, _ = self._merge(
            [{"status": "completed", "conclusion": "failure"}]
        )
        self.assertFalse(merged)
        self.assertEqual(request.call_count, 2)

    def test_draft_pr_skips_merge(self):
        request, merged, out = self._merge(
            [], pr={"state": "open", "draft": True, "head": {"sha": "abc"}}
        )
        self.assertFalse(merged)
        self.assertEqual(request.call_count, 1)
        self.assertIn("draft", out)

    def test_closed_pr_skips_merge(self):
        request, merged, _ = self._merge(
            [], pr={"state": "closed", "draft": False, "head": {"sha": "abc"}}
        )
        self.assertFalse(merged)
        self.assertEqual(request.call_count, 1)

    def test_green_run_merges_pinned_to_head(self):
        request, merged, out = self._merge(
            [{"status": "completed", "conclusion": "success"}]
        )
        self.assertTrue(merged)
        self.assertEqual(
            request.call_args_list[2],
            mock.call(
                "PUT",
                "https://api.github.com/repos/o/r/pulls/7/merge",
                {"merge_method": "squash", "sha": "abc"},
            ),
        )
        self.assertIn("merged directly", out)


class TestGithubEnableAutomerge(unittest.TestCase):
    """Automerge goes through GraphQL with the PR node id; never raises."""

    def _gh(
        self, side_effect, *, node_id: str | None = None
    ) -> tuple[Github, mock.Mock, str]:
        gh = Github("o", "r", "tok")
        gh._request = mock.Mock(side_effect=side_effect)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            gh.enable_automerge(7, node_id=node_id)
        return gh, gh._request, out.getvalue()

    def test_graphql_mutation_carries_node_id(self):
        _, request, out = self._gh(
            [{"node_id": "PR_X"}, {"data": {"enablePullRequestAutoMerge": {}}}]
        )
        self.assertEqual(
            request.call_args_list[0],
            mock.call("GET", "https://api.github.com/repos/o/r/pulls/7"),
        )
        method, url, body = request.call_args_list[1][0]
        self.assertEqual((method, url), ("POST", "https://api.github.com/graphql"))
        self.assertEqual(body["variables"], {"id": "PR_X"})
        self.assertIn("enablePullRequestAutoMerge", body["query"])
        self.assertEqual(out, "")

    def test_node_id_skips_pull_get(self):
        _, request, out = self._gh(
            [{"data": {"enablePullRequestAutoMerge": {}}}], node_id="PR_DIRECT"
        )
        self.assertEqual(request.call_count, 1)
        method, url, body = request.call_args_list[0][0]
        self.assertEqual((method, url), ("POST", "https://api.github.com/graphql"))
        self.assertEqual(body["variables"], {"id": "PR_DIRECT"})
        self.assertEqual(out, "")

    def test_graphql_errors_print_not_raise(self):
        _, _, out = self._gh(
            [{"node_id": "PR_X"}, {"errors": [{"message": "not allowed"}]}]
        )
        self.assertIn("not allowed", out)

    def test_forge_error_prints_not_raise(self):
        _, _, out = self._gh(ForgeError("boom", status=422))
        self.assertIn("boom", out)


class TestConnectDispatch(unittest.TestCase):
    """connect accepts only github.com origins."""

    def _connect(self, url: str) -> object:
        def fake_capture(*, repo, cmd, check=True):
            if "status" in cmd:
                return SimpleNamespace(returncode=0, stdout="")
            if "get-url" in cmd:
                return SimpleNamespace(returncode=0, stdout=url + "\n")
            raise AssertionError(f"unexpected capture: {cmd}")

        with (
            mock.patch("pipeline.capture", side_effect=fake_capture),
            mock.patch("pipeline.run"),
            mock.patch("pipeline.default_branch", return_value="main"),
            mock.patch("pipeline.read_token", return_value="tok"),
            mock.patch.object(Github, "open_pulls", return_value=[]),
        ):
            forge, prs = pipeline.connect(Path("/repo"), dry_run=False)
        self.assertEqual(prs, [])
        return forge

    def test_github_host(self):
        self.assertIsInstance(self._connect("https://github.com/o/r.git"), Github)

    def test_other_host_exits(self):
        with self.assertRaises(SystemExit):
            self._connect("https://gitlab.com/o/r.git")


class TestParseUpdateScript(unittest.TestCase):
    """parse_update_script reads one decoded `updateScript` from the eval."""

    def test_nix_update_script_list_form(self):
        value = ["/nix/store/abc-nix-update/bin/nix-update", "--version-regex", "v(.*)"]
        self.assertEqual(parse_update_script(value), value)

    def test_path_form_rejected(self):
        # updateScript = ./update.sh evals to a store-path string, not a list;
        # handled by the update.sh fallback instead.
        self.assertIsNone(parse_update_script("/nix/store/x-src/update.sh"))

    def test_null_rejected(self):
        # passthru.updateScript = null opts a package out
        self.assertIsNone(parse_update_script(None))

    def test_foreign_list_rejected(self):
        self.assertIsNone(
            parse_update_script(["/nix/store/x/bin/custom-update", "--foo"])
        )


class TestScriptCmd(unittest.TestCase):
    def test_nix_shebang_uses_nix(self):
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "update.sh"
            script.write_text("#!/usr/bin/env nix\n#!nix shell ...\n")
            self.assertEqual(
                script_cmd(script, "--hash-only"), ["nix", str(script), "--hash-only"]
            )

    def test_plain_shebang_invoked_directly(self):
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "update.sh"
            script.write_text("#!/bin/sh\necho ok\n")
            self.assertEqual(script_cmd(script), [str(script)])


class TestClassify(unittest.TestCase):
    def test_update_sh_wins_over_update_script(self):
        self.assertEqual(classify(["nix-update"], has_update_sh=True), "script")

    def test_update_script_used_without_update_sh(self):
        self.assertEqual(classify(["nix-update"], has_update_sh=False), "nix-update")

    def test_update_sh_fallback(self):
        self.assertEqual(classify(None, has_update_sh=True), "script")

    def test_neither_skips(self):
        self.assertIsNone(classify(None, has_update_sh=False))


class TestNixUpdateCmd(unittest.TestCase):
    def test_store_path_head_stripped_args_kept(self):
        cmd = nix_update_cmd(
            "garage-ui",
            ["/nix/store/abc-nix-update/bin/nix-update", "--version-regex", "v(.*)"],
            "/tmp/m.msg",
        )
        self.assertEqual(
            cmd,
            [
                "nix-update",
                "--version-regex",
                "v(.*)",
                "--flake",
                "--write-commit-message",
                "/tmp/m.msg",
                "garage-ui",
            ],
        )

    def test_bare_nix_update_head(self):
        cmd = nix_update_cmd("example", ["nix-update", "--flake"], "/tmp/m.msg")
        self.assertEqual(cmd[:2], ["nix-update", "--flake"])
        self.assertEqual(cmd[-1], "example")

    def test_foreign_head_drops_args(self):
        # a list updateScript not headed by nix-update: args are not
        # nix-update flags, so only the package name is passed
        cmd = nix_update_cmd("pkg", ["/nix/store/x/bin/custom-update", "--foo"], "m")
        self.assertEqual(
            cmd, ["nix-update", "--flake", "--write-commit-message", "m", "pkg"]
        )

    def test_empty_script(self):
        cmd = nix_update_cmd("pkg", [], "m")
        self.assertEqual(
            cmd, ["nix-update", "--flake", "--write-commit-message", "m", "pkg"]
        )


class TestScriptUpdateMessage(unittest.TestCase):
    def update(self, old: str, new: str):
        pkg = Package("caddy", "script", Path("/repo/packages/caddy"))
        with (
            mock.patch("packages.run"),
            mock.patch("packages._git_touched", return_value=True),
            mock.patch("packages._read_version", side_effect=[old, new]),
        ):
            return packages.update(Path("/repo"), pkg)

    def test_version_change(self):
        self.assertEqual(self.update("1", "2").message, "caddy: 1 -> 2")

    def test_same_version_no_arrow(self):
        # caddy.withPlugins keeps caddy's version when only a plugin moves
        self.assertEqual(self.update("2.11.9", "2.11.9").message, "caddy: update")

    def test_unchanged_skips_second_version_read(self):
        pkg = Package("caddy", "script", Path("/repo/packages/caddy"))
        with (
            mock.patch("packages.run"),
            mock.patch("packages._git_touched", return_value=False),
            mock.patch("packages._read_version", return_value="1") as read_ver,
        ):
            res = packages.update(Path("/repo"), pkg)
        self.assertFalse(res.changed)
        self.assertIsNone(res.message)
        self.assertEqual(read_ver.call_count, 1)


class TestUpdateEffectSetup(unittest.TestCase):
    def test_appends_to_existing_nix_config(self):
        with tempfile.TemporaryDirectory() as tmp:
            secrets = Path(tmp) / "secrets.json"
            secrets.write_text(json.dumps({"git": {"data": {"token": "tok"}}}))
            env = {
                "HERCULES_CI_SECRETS_JSON": str(secrets),
                "NIX_CONFIG": "substituters = https://cache.example",
            }
            with (
                mock.patch.dict("os.environ", env, clear=True),
                mock.patch("update_effect.run"),
            ):
                update_effect.setup(Path(tmp))
                cfg = update_effect.os.environ["NIX_CONFIG"]
        self.assertIn("substituters = https://cache.example", cfg)
        self.assertIn("access-tokens = github.com=tok", cfg)


if __name__ == "__main__":
    unittest.main()
