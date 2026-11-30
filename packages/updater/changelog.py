"""Inline github release notes for the `Diff:` link nix-update emits."""

from __future__ import annotations

import json
import os
import re
import urllib.error
import urllib.parse
import urllib.request

from forge import TIMEOUT

_COMPARE = re.compile(
    r"https://github\.com/([^/\s]+)/([^/\s]+)/compare/([^\s)\]>]+?)\.\.\.([^\s)\]>]+)"
)
_TITLE = re.compile(r"^\S+: (\S+) -> (\S+)$")
_SHA = re.compile(r"[0-9a-f]{40}")
_FENCE = re.compile(r"(?m)^[ \t]*(`{3,}|~{3,})")
_cache: dict[tuple[str, str, str], str | None] = {}


def fix_stale_urls(message: str) -> str:
    # nix-update evaluates meta.changelog before bumping the version, so a
    # version-templated changelog URL still points at the old release.
    # Rewrite old -> new version on Changelog: lines only; Diff: URLs are
    # computed post-fetch by nix-update and already correct.
    lines = message.splitlines()
    if not lines:
        return message
    title = _TITLE.match(lines[0])
    if not title:
        return message
    old, new = title.groups()
    if old == new:
        return message
    return "\n".join(
        line.replace(old, new) if line.startswith("Changelog:") else line
        for line in lines
    )


def _truncate(body: str, max_len: int) -> str:
    if len(body) <= max_len:
        return body
    cut = body[:max_len].rstrip()
    open_fence: str | None = None
    for match in _FENCE.finditer(cut):
        marker = match.group(1)
        if open_fence is None:
            open_fence = marker
        elif marker[0] == open_fence[0] and len(marker) >= len(open_fence):
            open_fence = None
    if open_fence is not None:
        cut += f"\n{open_fence}"
    return cut + "\n\n… (truncated)"


def _release_body(owner: str, repo: str, tag: str) -> str | None:
    key = (owner, repo, tag)
    if key in _cache:
        return _cache[key]
    body: str | None = None
    # tag may or may not carry a leading "v"; try both.
    candidates = [tag, tag[1:] if tag.startswith("v") else f"v{tag}"]
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("FORGE_TOKEN")
    for candidate in candidates:
        quoted = urllib.parse.quote(candidate, safe="")
        url = f"https://api.github.com/repos/{owner}/{repo}/releases/tags/{quoted}"
        headers = {
            "Accept": "application/vnd.github+json",
            "User-Agent": "nixfiles-updater",
        }
        if token:
            headers["Authorization"] = f"Bearer {token}"
        req = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
                body = (json.load(resp).get("body") or "").strip() or None
            break
        except urllib.error.HTTPError as e:
            if e.code == 404:
                continue
            break
        except (urllib.error.URLError, TimeoutError):
            break
    _cache[key] = body
    return body


def enrich(message: str, max_len: int = 3000) -> str:
    out = message
    seen: set[tuple[str, str, str]] = set()
    for owner, repo, _old, new in _COMPARE.findall(message):
        # flake input diffs compare commit shas, which never name a release
        if (owner, repo, new) in seen or _SHA.fullmatch(new):
            continue
        seen.add((owner, repo, new))
        body = _release_body(owner, repo, new)
        if not body:
            continue
        body = _truncate(body, max_len)
        out += (
            f"\n\n<details><summary>{repo} {new} release notes</summary>\n\n"
            f"{body}\n\n</details>"
        )
    return out
