"""GitHub REST client; stdlib only, retries on rate limit and transient GET errors."""

from __future__ import annotations

import json
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

# sleeps *between* attempts (attempts = len + 1), used when a rate limit
# carries no Retry-After; geometric growth probes short burst limits cheaply
# and still outlasts a minutes-scale bucket (185s cumulative before the final
# attempt).
_BACKOFF = (5, 15, 45, 120)
# cap how long a single retry will sleep; longer windows (e.g. an hourly
# primary limit) defer to the next scheduled run instead of hanging the effect.
_MAX_WAIT = 180
_TRANSIENT_STATUS = frozenset({500, 502, 503, 504})
# generous: a stalled connection must not hang the effect, a slow forge
# must not fail it.
TIMEOUT = 120


class ForgeError(Exception):
    def __init__(
        self,
        msg: str,
        status: int | None = None,
        *,
        rate_limited: bool = False,
    ) -> None:
        super().__init__(msg)
        self.status = status
        self.rate_limited = rate_limited or status == 429


def _is_rate_limited(err: urllib.error.HTTPError, detail: str) -> bool:
    if err.code == 429:
        return True
    if err.code != 403:
        return False
    headers = err.headers
    if headers is not None:
        if headers.get("X-RateLimit-Remaining") == "0":
            return True
        if headers.get("Retry-After"):
            return True
    return "rate limit" in detail.lower()


def _retry_wait(err: urllib.error.HTTPError, fallback: int) -> int | None:
    """Seconds to wait before retrying a rate limit, or None to defer."""
    headers = err.headers
    if headers is not None:
        retry_after = headers.get("Retry-After")
        if retry_after and retry_after.isdigit():
            wait = int(retry_after)
            return wait if wait <= _MAX_WAIT else None
        if headers.get("X-RateLimit-Remaining") == "0":
            reset = headers.get("X-RateLimit-Reset")
            if reset and reset.isdigit():
                wait = max(1, int(reset) - int(time.time()) + 1)
                return wait if wait <= _MAX_WAIT else None
    return fallback


class Forge:
    """Shared request plumbing and interface for git forges."""

    api: str

    def __init__(self, token: str) -> None:
        self._token = token

    def _headers(self) -> dict[str, str]:
        raise NotImplementedError

    def _request(
        self, method: str, url: str, body: dict[str, Any] | None = None
    ) -> Any:
        data = json.dumps(body).encode() if body is not None else None
        last_status: int | None = None
        last_rate_limited = False
        attempts = len(_BACKOFF) + 1
        for attempt, delay in enumerate((*_BACKOFF, None), start=1):
            req = urllib.request.Request(url, data=data, method=method)
            for name, value in self._headers().items():
                req.add_header(name, value)
            if data is not None:
                req.add_header("Content-Type", "application/json")
            try:
                with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
                    raw = resp.read()
                    return json.loads(raw) if raw else None
            except urllib.error.HTTPError as e:
                try:
                    detail = (
                        e.read().decode(errors="replace")
                        if e.fp is not None and not getattr(e.fp, "closed", False)
                        else ""
                    )
                finally:
                    e.close()
                if _is_rate_limited(e, detail):
                    last_status = e.code
                    last_rate_limited = True
                    wait = _retry_wait(e, delay) if delay is not None else None
                    if wait is not None:
                        print(
                            f":: rate limited (attempt {attempt}/{attempts}, "
                            f"{method} {url}), sleeping {wait}s"
                        )
                        time.sleep(wait)
                        continue
                    print(f":: rate limited (attempt {attempt}/{attempts}, deferring)")
                    break
                if method == "GET" and e.code in _TRANSIENT_STATUS:
                    last_status = e.code
                    if delay is None:
                        break
                    print(
                        f":: transient {e.code} ({method} {url}); retrying in {delay}s"
                    )
                    time.sleep(delay)
                    continue
                msg = f"{method} {url} -> {e.code}: {detail}"
                raise ForgeError(msg, status=e.code) from e
            except (urllib.error.URLError, TimeoutError) as e:
                # the server may have acted on a write before the connection
                # failed; retrying could e.g. open a duplicate PR.
                if method != "GET":
                    msg = f"{method} {url}: {e}"
                    raise ForgeError(msg) from e
                if delay is None:
                    break
                print(f":: request error ({method} {url}): {e}; retrying in {delay}s")
                time.sleep(delay)
        msg = f"retries exhausted: {method} {url}"
        raise ForgeError(msg, status=last_status, rate_limited=last_rate_limited)

    def open_pulls(self) -> list[dict[str, Any]]:
        raise NotImplementedError

    def create_pull(
        self, *, title: str, head: str, base: str, body: str
    ) -> dict[str, Any]:
        return self._request(
            "POST",
            f"{self.api}/pulls",
            {"title": title, "head": head, "base": base, "body": body},
        )

    def update_pull(self, index: int, *, title: str, body: str) -> None:
        self._request(
            "PATCH", f"{self.api}/pulls/{index}", {"title": title, "body": body}
        )

    def merge_if_green(self, index: int) -> bool:
        raise NotImplementedError

    def enable_automerge(self, index: int, *, node_id: str | None = None) -> None:
        raise NotImplementedError


class Github(Forge):
    def __init__(self, owner: str, repo: str, token: str) -> None:
        super().__init__(token)
        self.api = f"https://api.github.com/repos/{owner}/{repo}"

    def _headers(self) -> dict[str, str]:
        return {
            "Authorization": f"Bearer {self._token}",
            "Accept": "application/vnd.github+json",
            "User-Agent": "nixfiles-updater",
            "X-GitHub-Api-Version": "2022-11-28",
        }

    def open_pulls(self) -> list[dict[str, Any]]:
        pulls: list[dict[str, Any]] = []
        page = 1
        while True:
            batch = (
                self._request(
                    "GET",
                    f"{self.api}/pulls?state=open&per_page=100&page={page}",
                )
                or []
            )
            pulls.extend(batch)
            if len(batch) < 100:
                break
            page += 1
        return pulls

    # The check run gating direct merges; nixbot creates it per push and it
    # succeeds only when every build attribute did.
    REQUIRED_CHECK = "nixbot/nix-build"

    def merge_if_green(self, index: int) -> bool:
        # GitHub refuses automerge on a PR whose checks already passed;
        # this direct merge unsticks such PRs. GitHub cannot be trusted to
        # reject the merge: branch protection is unavailable on
        # private repos under the free plan, so an unconditional PUT merges
        # anything (nixwork PR #28 merged 96s after creation, hours before
        # nix-build failed). Verify CI ourselves: the latest aggregate nixbot
        # check run on the PR head must have concluded successfully. A missing
        # run fails closed - nixbot has not reported (or not started) yet.
        # Branch deletion is not a merge parameter on GitHub; the repo's
        # "automatically delete head branches" setting covers it.
        try:
            pr = self._request("GET", f"{self.api}/pulls/{index}")
            if pr.get("state") and pr["state"] != "open":
                return False
            if pr.get("draft"):
                print(f":: PR {index} - draft, not merging")
                return False
            head = pr["head"]["sha"]
            runs = self._request(
                "GET",
                f"{self.api}/commits/{head}/check-runs"
                f"?check_name={urllib.parse.quote(self.REQUIRED_CHECK, safe='')}"
                "&filter=latest",
            ).get("check_runs", [])
            if not runs or not all(
                run["status"] == "completed" and run["conclusion"] == "success"
                for run in runs
            ):
                print(f":: PR {index} - {self.REQUIRED_CHECK} not green, not merging")
                return False
            # `sha` pins the merge to the verified head; a push racing this
            # check is rejected with 409 instead of merging unverified work.
            self._request(
                "PUT",
                f"{self.api}/pulls/{index}/merge",
                {"merge_method": "squash", "sha": head},
            )
            print(f":: PR {index} - checks already green, merged directly")
            return True
        except ForgeError as e:
            # 405 = not mergeable (yet), 409 = head moved during the attempt;
            # both are expected when racing CI and covered by the next run.
            if e.status not in (405, 409):
                print(f":: PR {index} - merge attempt failed: {e}")
            return False

    def enable_automerge(self, index: int, *, node_id: str | None = None) -> None:
        # REST cannot enable automerge; the GraphQL mutation needs the PR
        # node id and the repo setting "allow auto-merge". Failure is
        # tolerable either way: sweep/next run merges green PRs directly.
        try:
            if node_id is None:
                node_id = self._request("GET", f"{self.api}/pulls/{index}")["node_id"]
            result = self._request(
                "POST",
                "https://api.github.com/graphql",
                {
                    "query": (
                        "mutation($id: ID!) { enablePullRequestAutoMerge("
                        "input: {pullRequestId: $id, mergeMethod: SQUASH})"
                        " { clientMutationId } }"
                    ),
                    "variables": {"id": node_id},
                },
            )
            errors = (result or {}).get("errors")
            if errors:
                print(f":: automerge request queued or pending: {errors[0]['message']}")
        except ForgeError as e:
            print(f":: automerge request queued or pending: {e}")
