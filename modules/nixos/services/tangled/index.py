"""Generate the knot.nix homepage for a Tangled knot from its XRPC API.

Queries the local knot-rs instance for hosted repositories, caches per-repo
metadata by revision, and renders a self-contained HTML page styled after
fosskar.eu's pi-jade Nix expression homepage in a split view: knot.nix on the
left, live-filtered repos.nix on the right.
"""

import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import UTC, datetime
from html import escape
from pathlib import Path
from typing import Any

KNOT = os.environ.get("KNOT_URL", "http://127.0.0.1:5555").rstrip("/")
HOST = os.environ.get("KNOT_HOST", "knot.fosskar.eu")
SSH_PORT = os.environ.get("KNOT_SSH_PORT", "2222")
OWNER = os.environ.get("OWNER_DID", "")
OWNER_HANDLE = os.environ.get("OWNER_HANDLE", "fosskar.eu")
HOME_URL = os.environ.get("HOME_URL", "https://simon.fosskar.eu")
GITHUB_URL = os.environ.get("GITHUB_URL", "https://github.com/fosskar")
STATE_DIR = Path(os.environ.get("STATE_DIRECTORY", "/var/lib/tangled-index"))
OUT = STATE_DIR / "index.html"
STATE = STATE_DIR / "state.json"
# Re-check cached repos after 24h even if their rev has not moved, so handle
# or description changes still show up.
MAX_AGE = 24 * 3600
NIX_IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_'-]*$")

PAGE = """\
<!doctype html>
<html lang="en" data-theme="dark" data-hints="true" style="--font-size: 18px">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{host}</title>
<meta name="description" content="Tangled git knot at {host} ({handle}).">
<script>
(() => {{
  const root = document.documentElement;
  const light = matchMedia("(prefers-color-scheme: light)");
  const defaults = {{
    colorScheme: "system",
    protocol: "https",
    sort: "last-pushed",
    filter: "",
    fontSize: 18,
    "hints.enable": true,
  }};
  let saved = {{}};
  try {{
    saved = JSON.parse(localStorage.getItem("knot-settings") || "{{}}");
  }} catch {{
    localStorage.removeItem("knot-settings");
  }}
  let scheme = saved.colorScheme || defaults.colorScheme;
  const applyTheme = () => {{
    root.dataset.theme =
      scheme === "system" ? (light.matches ? "light" : "dark") : scheme;
  }};
  light.addEventListener("change", applyTheme);
  window.__applyKnotSettings = (s) => {{
    scheme = s.colorScheme;
    applyTheme();
    root.style.setProperty("--font-size", `${{s.fontSize}}px`);
    root.dataset.hints = String(s["hints.enable"]);
  }};
  window.__applyKnotSettings({{ ...defaults, ...saved }});
}})();
</script>
<style>
  :root {{
    --bg: #1b1b1b;
    --bg-alt: #232323;
    --border: #2e2e2e;
    --text: #cfcfcf;
    --strong: #f0f0f0;
    --muted: #9d9d9d;
    --dim: #8a8a8a;
    --accent: #6fc29b;
    --accent-bright: #8fd3b3;
    --string: #6fc29b;
    --path: #f09082;
    --ext: #4d9abf;
    --set: #f1be58;
    --red: #e65b53;
    --mono: "Commit Mono", ui-monospace, Menlo, Consolas, monospace;
    color-scheme: dark;
    font-family: system-ui, sans-serif;
  }}
  :root[data-theme="light"] {{
    --bg: #ebebeb;
    --bg-alt: #f5f5f5;
    --border: #d4d4d4;
    --text: #222222;
    --strong: #0e0e0e;
    --muted: #5b5b5b;
    --dim: #666666;
    --accent: #1f7855;
    --accent-bright: #165c41;
    --string: #1f7855;
    --path: #a85044;
    --ext: #207296;
    --set: #8a6403;
    --red: #b8352c;
    color-scheme: light;
  }}
  * {{ box-sizing: border-box; }}
  [hidden] {{ display: none !important; }}
  html {{
    font-size: var(--font-size);
    scroll-padding-top: 2rem;
  }}
  body {{
    margin: 0;
    min-height: 100svh;
    display: flex;
    flex-direction: column;
    background: var(--bg);
    color: var(--text);
  }}
  :focus-visible {{
    outline: 2px solid var(--accent);
    outline-offset: 2px;
  }}
  .visually-hidden {{
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
    white-space: nowrap;
  }}
  main {{
    flex: 1;
    display: flex;
    justify-content: center;
    padding: 3.5rem 2rem 2.5rem;
    position: relative;
  }}
  .split {{
    width: min(100%, 152ch);
    display: grid;
    grid-template-columns: minmax(42ch, 54ch) minmax(0, 1fr);
    gap: 2.5rem 3.5rem;
    align-items: start;
    font: 0.92rem/1.85 var(--mono);
    color: var(--muted);
  }}
  .pane-left {{
    position: sticky;
    top: 3rem;
    min-width: 0;
  }}
  .pane-right {{
    min-width: 0;
    padding-left: 2.5rem;
    border-left: 1px solid var(--border);
  }}
  .pane-left pre.nix {{
    overflow-x: visible;
  }}
  .left-hint {{
    min-height: 1.85em;
    color: var(--dim);
    white-space: pre-wrap;
  }}
  :root[data-hints="false"] .left-hint {{
    visibility: hidden;
  }}
  @media (max-width: 72rem) {{
    main {{
      padding: 2.5rem 1.25rem 2rem;
    }}
    .split {{
      width: min(100%, 84ch);
      grid-template-columns: minmax(0, 1fr);
      gap: 2rem;
    }}
    .pane-left {{
      position: static;
    }}
    .pane-left pre.nix {{
      white-space: pre-wrap;
      overflow-wrap: anywhere;
    }}
    .pane-right {{
      padding-left: 0;
      padding-top: 1.5rem;
      border-left: 0;
      border-top: 1px solid var(--border);
    }}
  }}
  pre.nix {{
    margin: 0;
    padding: 0 0 1rem;
    font: inherit;
    overflow-x: auto;
  }}
  .c {{ color: var(--dim); }}
  .k {{ color: var(--strong); }}
  .s {{ color: var(--string); }}
  .p {{ color: var(--dim); }}
  .path {{ color: var(--path); }}
  .ext {{ color: var(--ext); }}
  .set {{ color: var(--set); }}
  a.ext {{
    text-decoration: none;
    border-radius: 3px;
  }}
  .arrow {{
    font-size: 0.8em;
    margin-left: 0.1em;
  }}
  button.v,
  button.copy {{
    font: inherit;
    line-height: normal;
    background: none;
    border: 0;
    padding: 0;
    border-radius: 3px;
    cursor: pointer;
    text-align: left;
  }}
  button.v {{ color: inherit; }}
  button.copy {{ color: var(--path); }}
  .v[contenteditable="plaintext-only"] {{
    outline: none;
    border-radius: 3px;
    cursor: text;
  }}
  input.v {{
    font: inherit;
    line-height: normal;
    color: inherit;
    background: none;
    border: 0;
    padding: 0;
    margin: 0;
    outline: none;
    border-radius: 3px;
    cursor: text;
    width: 0;
  }}
  .filter-wrap {{
    cursor: text;
  }}
  :is(a.ext, button.v, button.copy, .v[contenteditable], input.v):is(:hover, :focus-visible),
  .v:focus {{
    background: color-mix(in srgb, currentColor 16%, transparent);
  }}
  .line-row {{
    display: inline;
  }}
  .hint {{
    white-space: pre;
    color: var(--dim);
    opacity: 0;
    transition: opacity 0.12s;
    pointer-events: none;
  }}
  :root[data-hints="false"] .hint {{ display: none; }}
  .line-row:is(:hover, :has(:focus-visible)) > .hint,
  .hint.flash {{
    opacity: 1;
  }}
  .hint.flash {{ color: var(--accent); }}
  .err {{
    display: block;
    contain: inline-size;
    white-space: pre-wrap;
    color: var(--text);
  }}
  .red {{ color: var(--red); }}
  .modified {{ color: var(--accent); }}
  .restore {{
    display: inline-flex;
    vertical-align: -0.35em;
    margin: -0.3em 0;
    padding: 0.3em;
    border-radius: 4px;
    background: none;
    border: 0;
    color: var(--dim);
    cursor: pointer;
  }}
  .restore svg {{
    width: 1.4em;
    height: 1.4em;
    fill: none;
    stroke: currentColor;
    stroke-width: 1.75;
    stroke-linecap: round;
    stroke-linejoin: round;
  }}
  .restore:hover {{
    color: var(--accent);
    background: color-mix(in srgb, var(--accent) 12%, transparent);
  }}
  footer {{
    border-top: 1px solid var(--border);
    padding: 1.25rem 2rem;
    font: 0.8rem/1.5 var(--mono);
    color: var(--dim);
  }}
  footer .bar {{
    max-width: 152ch;
    margin: 0 auto;
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    gap: 0.5rem 1.5rem;
  }}
  footer a {{
    color: var(--muted);
    text-decoration: none;
  }}
  footer a:hover {{ color: var(--accent); }}
</style>
</head>
<body>
<main>
  <h1 class="visually-hidden">{host} — Tangled git knot ({handle})</h1>
  <div class="split">
    <section class="pane-left" aria-label="knot configuration">
      <pre class="nix" id="nix"><code>{left_code}</code></pre>
      <div class="left-hint" id="left-hint" aria-hidden="true">&nbsp;</div>
    </section>
    <section class="pane-right" aria-label="repositories">
      <pre class="nix" id="repos-pre"><code>{right_code}</code></pre>
    </section>
  </div>
</main>
<footer>
  <div class="bar">
    <span><a href="{home_url}">~/fosskar</a> / knot</span>
    <span>indexed {indexed}</span>
  </div>
</footer>
<script type="application/json" id="knot-data">{data}</script>
<script>
{script}
</script>
</body>
</html>
"""

SCRIPT = r"""
(() => {
  const data = JSON.parse(document.getElementById("knot-data").textContent);
  const nix = document.getElementById("nix");
  const leftHint = document.getElementById("left-hint");
  const reposEl = document.getElementById("repos-block");
  const reposComment = document.getElementById("repos-comment");
  const modified = document.getElementById("modified");
  const restore = document.getElementById("restore");

  const settingTypes = {
    colorScheme: { enum: ["system", "dark", "light"] },
    protocol: { enum: ["https", "ssh"] },
    sort: { enum: ["last-pushed", "name", "language"] },
    filter: { string: true },
    fontSize: { min: 12, max: 24 },
    "hints.enable": { bool: true },
  };
  const defaults = {
    colorScheme: "system",
    protocol: "https",
    sort: "last-pushed",
    filter: "",
    fontSize: 18,
    "hints.enable": true,
  };

  function describeType(name) {
    const t = settingTypes[name];
    if (t.bool) return "boolean";
    if (t.string) return "string";
    if (t.enum) return `one of ${t.enum.map((v) => `"${v}"`).join(", ")}`;
    return `integer between ${t.min} and ${t.max} (both inclusive)`;
  }

  function checkSetting(name, value) {
    const t = settingTypes[name];
    let ok = false;
    if (t.bool) ok = typeof value === "boolean";
    else if (t.string) ok = typeof value === "string";
    else if (t.enum) ok = t.enum.includes(value);
    else ok = Number.isInteger(value) && value >= t.min && value <= t.max;
    if (ok) return undefined;
    const shown = typeof value === "string" ? `"${value}"` : String(value);
    return `A definition for option \`knot.settings.${name}' is not of type \`${describeType(name)}'. Definition values:\n- In \`knot.nix': ${shown}`;
  }

  let stored = {};
  try {
    stored = JSON.parse(localStorage.getItem("knot-settings") || "{}");
  } catch {
    localStorage.removeItem("knot-settings");
  }
  let current = { ...defaults };
  for (const name of Object.keys(settingTypes)) {
    if (name in stored && !checkSetting(name, stored[name])) {
      current[name] = stored[name];
    }
  }

  const esc = (s) =>
    String(s).replace(/[&<>"]/g, (c) => `&#${c.charCodeAt(0)};`);
  const nixStr = (s) =>
    `"${String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\$\{/g, "\\${")}"`;
  const nixKey = (k) =>
    /^[A-Za-z_][A-Za-z0-9_'-]*$/.test(k) ? k : nixStr(k);

  function cloneCmd(repo) {
    if (current.protocol === "ssh") {
      return `git clone ssh://git@${data.host}:${data.sshPort}/${repo.path}`;
    }
    return `git clone https://${data.host}/${repo.path}`;
  }

  function flashHint(btn, msg) {
    const row = btn.closest(".line-row");
    const hint = row && row.querySelector(".hint");
    if (!hint) return;
    const prev = hint.dataset.orig ?? hint.textContent;
    hint.dataset.orig = prev;
    hint.textContent = `  # ${msg}`;
    hint.classList.add("flash");
    clearTimeout(hint._timer);
    hint._timer = setTimeout(() => {
      hint.textContent = prev;
      hint.classList.remove("flash");
    }, 1500);
  }

  function wireCopy(root) {
    root.querySelectorAll("button.copy").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const cmd = btn.dataset.copy;
        try {
          await navigator.clipboard.writeText(cmd);
          flashHint(btn, "copied");
        } catch {
          flashHint(btn, "copy failed");
        }
      });
    });
  }

  function renderRepos() {
    const q = current.filter.trim().toLowerCase();
    const list = data.repos
      .filter((r) => {
        if (!q) return true;
        return (
          r.label.toLowerCase().includes(q) ||
          r.description.toLowerCase().includes(q) ||
          r.language.toLowerCase().includes(q)
        );
      })
      .slice();

    if (current.sort === "name") {
      list.sort((a, b) => a.label.localeCompare(b.label));
    } else if (current.sort === "language") {
      list.sort(
        (a, b) =>
          (a.language || "zzz").localeCompare(b.language || "zzz") ||
          b.updated.localeCompare(a.updated) ||
          a.label.localeCompare(b.label),
      );
    } else {
      list.sort(
        (a, b) =>
          b.updated.localeCompare(a.updated) || a.label.localeCompare(b.label),
      );
    }

    const total = data.repos.length;
    if (q) {
      reposComment.textContent = `# repos.nix — ${list.length} of ${total} match "${q}" (${current.protocol}, by ${current.sort})`;
    } else if (total === 0) {
      reposComment.textContent = "# repos.nix — no repositories indexed yet";
    } else {
      reposComment.textContent = `# repos.nix — ${total} repositories (${current.protocol}, by ${current.sort})`;
    }

    if (list.length === 0) {
      reposEl.innerHTML = `<span class="p">{</span> <span class="p">}</span>`;
      return;
    }

    const blocks = list.map((r) => {
      const cmd = cloneCmd(r);
      const lines = [
        `  <span class="k">${esc(nixKey(r.label))}</span> <span class="p">=</span> <span class="p">{</span>`,
        `<span class="line-row">    <span class="k">clone</span> <span class="p">=</span> <button class="copy path" type="button" data-copy="${esc(cmd)}">${esc(nixStr(cmd))}</button><span class="p">;</span><span class="hint" aria-hidden="true">  # click to copy</span></span>`,
      ];
      if (r.description) {
        lines.push(
          `    <span class="k">description</span> <span class="p">=</span> <span class="s">${esc(nixStr(r.description))}</span><span class="p">;</span>`,
        );
      }
      if (r.language) {
        lines.push(
          `    <span class="k">language</span> <span class="p">=</span> <span class="s">${esc(nixStr(r.language))}</span><span class="p">;</span>`,
        );
      }
      if (r.updated) {
        lines.push(
          `    <span class="k">last-pushed</span> <span class="p">=</span> <span class="s">${esc(nixStr(r.updated))}</span><span class="p">;</span>`,
        );
      }
      lines.push(
        `<span class="line-row">    <span class="k">url</span> <span class="p">=</span> <a class="ext" href="${esc(r.url)}">${esc(nixStr(r.url))}<span class="arrow" aria-hidden="true">↗</span></a><span class="p">;</span><span class="hint" aria-hidden="true">  # opens tangled.org</span></span>`,
      );
      lines.push(`  <span class="p">};</span>`);
      return lines.join("\n");
    });

    reposEl.innerHTML =
      `<span class="p">{</span>\n` + blocks.join("\n") + `\n<span class="p">}</span>`;
    wireCopy(reposEl);
  }

  function showError(key, message) {
    const el = nix.querySelector(`[data-err="${key}"]`);
    if (!el) return;
    el.hidden = !message;
    const red = Object.assign(document.createElement("span"), {
      className: "red",
      textContent: "error:",
    });
    el.replaceChildren(...(message ? [red, " ", message] : []));
  }

  function save() {
    const changed = Object.fromEntries(
      Object.entries(current).filter(([k, v]) => v !== defaults[k]),
    );
    const dirty = Object.keys(changed).length > 0;
    modified.hidden = !dirty;
    if (dirty) localStorage.setItem("knot-settings", JSON.stringify(changed));
    else localStorage.removeItem("knot-settings");
    window.__applyKnotSettings(current);
    renderRepos();
  }

  function selectAll(el) {
    const range = document.createRange();
    range.selectNodeContents(el);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
  }

  let activeRow = null;
  const updateLeftHint = (row) => {
    const text = row && row.dataset.hint;
    leftHint.textContent = text ? `# ${text}` : "\u00a0";
  };
  for (const row of nix.querySelectorAll(".line-row[data-hint]")) {
    row.addEventListener("pointerenter", () => {
      activeRow = row;
      updateLeftHint(row);
    });
    row.addEventListener("pointerleave", () => {
      if (activeRow === row) {
        activeRow = null;
        updateLeftHint(null);
      }
    });
    row.addEventListener("focusin", () => {
      activeRow = row;
      updateLeftHint(row);
    });
    row.addEventListener("focusout", () => {
      if (activeRow === row) {
        activeRow = null;
        updateLeftHint(null);
      }
    });
  }

  const settingsEls = [...nix.querySelectorAll("[data-setting]")];
  const resets = [];
  for (const el of settingsEls) {
    const name = el.dataset.setting;
    const type = settingTypes[name];
    const values = type.enum || (type.bool ? [true, false] : undefined);
    if (values) {
      const next = () =>
        values[(values.indexOf(current[name]) + 1) % values.length];
      const row = el.closest(".line-row");
      const show = () => {
        el.textContent = String(current[name]);
        row.dataset.hint = `click: ${current[name]} → ${next()}`;
        if (activeRow === row) updateLeftHint(row);
      };
      show();
      el.addEventListener("click", () => {
        current = { ...current, [name]: next() };
        show();
        save();
      });
      resets.push(show);
      continue;
    }

    if (type.string) {
      const resize = () => {
        const focused = document.activeElement === el;
        const n = el.value.length;
        el.style.width = n > 0 ? `${n}ch` : focused ? "1ch" : "0";
      };
      const show = () => {
        el.value = current[name];
        resize();
      };
      show();
      el.closest(".line-row").addEventListener("click", (e) => {
        if (e.target !== el) el.focus();
      });
      el.addEventListener("focus", resize);
      el.addEventListener("blur", resize);
      el.addEventListener("input", () => {
        current = { ...current, [name]: el.value };
        resize();
        save();
      });
      el.addEventListener("keydown", (e) => {
        if (e.key === "Enter") {
          e.preventDefault();
          el.blur();
        } else if (e.key === "Escape") {
          current = { ...current, [name]: "" };
          show();
          save();
          el.blur();
        }
      });
      resets.push(show);
      continue;
    }

    const commit = () => {
      const raw = el.textContent.trim();
      const value = /^-?\d+$/.test(raw) ? Number(raw) : raw;
      const error = checkSetting(name, value);
      showError(el.dataset.key, error);
      if (error) return;
      current = { ...current, [name]: value };
      save();
    };
    el.textContent = String(current[name]);
    el.addEventListener("focus", () => selectAll(el));
    el.addEventListener("blur", commit);
    el.addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        el.blur();
      } else if (e.key === "Escape") {
        el.textContent = String(current[name]);
        showError(el.dataset.key);
        el.blur();
      } else if (e.key === "ArrowUp" || e.key === "ArrowDown") {
        e.preventDefault();
        const step = e.key === "ArrowUp" ? 1 : -1;
        el.textContent = String(
          Math.min(type.max, Math.max(type.min, Number(current[name]) + step)),
        );
        commit();
        selectAll(el);
      }
    });
    resets.push(() => {
      el.textContent = String(current[name]);
    });
  }

  restore.addEventListener("click", () => {
    current = { ...defaults };
    for (const show of resets) show();
    for (const el of nix.querySelectorAll("[data-err]")) {
      showError(el.dataset.err);
    }
    save();
  });

  save();
})();
"""


def get_json(url: str) -> Any:
    req = urllib.request.Request(
        url, headers={"User-Agent": f"tangled-index (+https://{HOST})"}
    )
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                return json.loads(resp.read())
        except urllib.error.HTTPError as err:
            if err.code == 429:
                wait = int(err.headers.get("Retry-After") or 2**attempt)
                time.sleep(min(wait, 15))
                continue
            if err.code == 404:
                return None
            raise
    raise RuntimeError(f"{url}: rate limited")


def xrpc(method: str, **params: str | int) -> dict[str, Any]:
    query = urllib.parse.urlencode(params)
    return get_json(f"{KNOT}/xrpc/{method}?{query}") or {}


def list_repos() -> list[dict[str, Any]]:
    repos: list[dict[str, Any]] = []
    cursor = None
    while True:
        params: dict[str, str | int] = {"limit": 1000}
        if cursor:
            params["cursor"] = cursor
        page = xrpc("com.atproto.sync.listRepos", **params)
        repos.extend(page.get("repos", []))
        cursor = page.get("cursor")
        if not cursor:
            return repos


def handle_of(did: str) -> str:
    if did == OWNER:
        return OWNER_HANDLE
    aliases = (get_json(f"https://plc.directory/{did}") or {}).get("alsoKnownAs", [])
    return next((a[5:] for a in aliases if a.startswith("at://")), did)


def describe(did: str) -> dict[str, Any] | None:
    records = xrpc(
        "com.atproto.repo.listRecords",
        repo=did,
        collection="org.tangled.repo.manifest",
        limit=1,
    ).get("records", [])
    manifest = records[0]["value"] if records else None
    if not manifest or not manifest.get("declaration", {}).get("name"):
        return None
    listing = xrpc("org.tangled.git.listBranches", repo=did, limit=100)
    branches = listing.get("branches", [])
    default = [b for b in branches if b.get("name") == listing.get("defaultBranch")]
    times = [
        b["committer"]["when"]
        for b in (default or branches)
        if (b.get("committer") or {}).get("when")
    ]
    languages = xrpc("org.tangled.git.listLanguages", repo=did).get("languages", [])
    top = max(languages, key=lambda lang: lang.get("size", 0), default=None)
    return {
        "name": manifest["declaration"]["name"],
        "owner": handle_of(manifest["declaration"].get("owner") or OWNER),
        "description": manifest.get("description") or "",
        "updated": max(map(datetime.fromisoformat, times)).date().isoformat()
        if times
        else "",
        "language": top["name"] if top and top.get("size") else "",
    }


def nix_str(value: str) -> str:
    escaped = value.replace("\\", "\\\\").replace('"', '\\"').replace("${", "\\${")
    return f'"{escaped}"'


def nix_key(key: str) -> str:
    return key if NIX_IDENT.match(key) else nix_str(key)


def render_static_repos(repos: list[dict[str, Any]]) -> str:
    if not repos:
        return '<span class="p">{</span> <span class="p">}</span>'
    blocks = []
    for r in repos:
        cmd = f"git clone https://{HOST}/{r['path']}"
        lines = [
            f'  <span class="k">{escape(nix_key(r["label"]))}</span> <span class="p">=</span> <span class="p">{{</span>',
            f'<span class="line-row">    <span class="k">clone</span> <span class="p">=</span> <button class="copy path" type="button" data-copy="{escape(cmd)}">{escape(nix_str(cmd))}</button><span class="p">;</span><span class="hint" aria-hidden="true">  # click to copy</span></span>',
        ]
        if r["description"]:
            lines.append(
                f'    <span class="k">description</span> <span class="p">=</span> <span class="s">{escape(nix_str(r["description"]))}</span><span class="p">;</span>'
            )
        if r["language"]:
            lines.append(
                f'    <span class="k">language</span> <span class="p">=</span> <span class="s">{escape(nix_str(r["language"]))}</span><span class="p">;</span>'
            )
        if r["updated"]:
            lines.append(
                f'    <span class="k">last-pushed</span> <span class="p">=</span> <span class="s">{escape(nix_str(r["updated"]))}</span><span class="p">;</span>'
            )
        lines.append(
            f'<span class="line-row">    <span class="k">url</span> <span class="p">=</span> <a class="ext" href="{escape(r["url"])}">{escape(nix_str(r["url"]))}<span class="arrow" aria-hidden="true">↗</span></a><span class="p">;</span><span class="hint" aria-hidden="true">  # opens tangled.org</span></span>'
        )
        lines.append('  <span class="p">};</span>')
        blocks.append("\n".join(lines))
    return (
        '<span class="p">{</span>\n' + "\n".join(blocks) + '\n<span class="p">}</span>'
    )


def render(repos: list[dict[str, Any]], indexed: str) -> str:
    normalized = []
    for r in sorted(
        repos,
        key=lambda item: (
            item.get("updated") or item.get("pushed") or "",
            item["name"],
        ),
        reverse=True,
    ):
        path = urllib.parse.quote(f"{r['owner']}/{r['name']}", safe="/")
        label = r["name"] if r["owner"] == OWNER_HANDLE else f"{r['owner']}/{r['name']}"
        normalized.append(
            {
                "name": r["name"],
                "owner": r["owner"],
                "label": label,
                "path": path,
                "description": r["description"],
                "language": r["language"],
                "updated": r.get("updated") or r.get("pushed") or "",
                "url": f"https://tangled.org/{path}",
            }
        )

    tangled_url = f"https://tangled.org/{OWNER_HANDLE}"
    count_comment = (
        f"# repos.nix — {len(normalized)} repositories (https, by last-pushed)"
        if normalized
        else "# repos.nix — no repositories indexed yet"
    )

    restore_svg = (
        '<svg viewBox="0 0 16 16" aria-hidden="true">'
        '<path d="M3.5 6.5A5 5 0 1 1 3 9.5" />'
        '<path d="M3.5 2.5v4h4" /></svg>'
    )

    left_lines = [
        (
            '<span class="c"># knot.nix<span class="modified" id="modified" hidden> (modified) '
            f'<button class="restore" id="restore" type="button" title="revert to knot.nix" aria-label="revert to knot.nix">{restore_svg}</button></span></span>'
        ),
        '<span class="p">{</span>',
        f'  <span class="k">hostname</span> <span class="p">=</span> <span class="s">{escape(nix_str(HOST))}</span><span class="p">;</span>',
        f'  <span class="k">owner</span> <span class="p">=</span> <span class="s">{escape(nix_str(OWNER_HANDLE))}</span><span class="p">;</span>',
        f'  <span class="k">did</span> <span class="p">=</span> <span class="s">{escape(nix_str(OWNER))}</span><span class="p">;</span>',
        "",
        '  <span class="c"># links</span>',
        '  <span class="k">links</span> <span class="p">=</span> <span class="p">{</span>',
        f'<span class="line-row" data-hint="opens {escape(urllib.parse.urlparse(HOME_URL).netloc)}">    <span class="k">homepage</span> <span class="p">=</span> <a class="ext" href="{escape(HOME_URL)}">{escape(nix_str(HOME_URL))}<span class="arrow" aria-hidden="true">↗</span></a><span class="p">;</span></span>',
        f'<span class="line-row" data-hint="opens tangled.org">    <span class="k">tangled</span> <span class="p">=</span> <a class="ext" href="{escape(tangled_url)}">{escape(nix_str(tangled_url))}<span class="arrow" aria-hidden="true">↗</span></a><span class="p">;</span></span>',
        f'<span class="line-row" data-hint="opens github.com">    <span class="k">github</span> <span class="p">=</span> <a class="ext" href="{escape(GITHUB_URL)}">{escape(nix_str(GITHUB_URL))}<span class="arrow" aria-hidden="true">↗</span></a><span class="p">;</span></span>',
        '  <span class="p">};</span>',
        "",
        '  <span class="c"># click a value to change it</span>',
        '  <span class="k">knot.settings</span> <span class="p">=</span> <span class="p">{</span>',
        '<span class="line-row" data-hint="">    <span class="k">colorScheme</span> <span class="p">=</span> <span class="set">"<button class="v" type="button" data-setting="colorScheme" data-key="knot.settings.colorScheme" aria-label="knot.settings.colorScheme">system</button>"</span><span class="p">;</span></span>',
        '<span class="line-row" data-hint="">    <span class="k">protocol</span> <span class="p">=</span> <span class="set">"<button class="v" type="button" data-setting="protocol" data-key="knot.settings.protocol" aria-label="knot.settings.protocol">https</button>"</span><span class="p">;</span></span>',
        '<span class="line-row" data-hint="">    <span class="k">sort</span> <span class="p">=</span> <span class="set">"<button class="v" type="button" data-setting="sort" data-key="knot.settings.sort" aria-label="knot.settings.sort">last-pushed</button>"</span><span class="p">;</span></span>',
        '<span class="line-row filter-wrap" data-hint="click and type to filter">    <span class="k">filter</span> <span class="p">=</span> <span class="set">"<input class="v" type="text" spellcheck="false" autocomplete="off" data-setting="filter" data-key="knot.settings.filter" aria-label="knot.settings.filter" value="">"</span><span class="p">;</span></span>',
        '<span class="line-row" data-hint="type a number (12–24)">    <span class="k">fontSize</span> <span class="p">=</span> <span class="set"><span class="v" contenteditable="plaintext-only" spellcheck="false" role="textbox" data-setting="fontSize" data-key="knot.settings.fontSize" aria-label="knot.settings.fontSize">18</span></span><span class="p">;</span></span>',
        '<span class="err" data-err="knot.settings.fontSize" style="padding-left: 4ch" role="alert" hidden></span><span class="line-row" data-hint="">    <span class="k">hints.enable</span> <span class="p">=</span> <span class="set"><button class="v" type="button" data-setting="hints.enable" data-key="knot.settings.hints.enable" aria-label="knot.settings.hints.enable">true</button></span><span class="p">;</span></span>',
        '  <span class="p">};</span>',
        '<span class="p">}</span>',
    ]

    right_lines = [
        f'<span class="c" id="repos-comment">{escape(count_comment)}</span>',
        f'<span id="repos-block">{render_static_repos(normalized)}</span>',
    ]

    data = {
        "host": HOST,
        "sshPort": SSH_PORT,
        "handle": OWNER_HANDLE,
        "repos": normalized,
    }
    return PAGE.format(
        host=escape(HOST),
        handle=escape(OWNER_HANDLE),
        home_url=escape(HOME_URL),
        indexed=escape(indexed),
        left_code="\n".join(left_lines),
        right_code="\n".join(right_lines),
        data=json.dumps(data).replace("</", "<\\/"),
        script=SCRIPT,
    )


def main() -> None:
    if "--empty" in sys.argv:
        sys.stdout.write(render([], "pending"))
        return

    state = json.loads(STATE.read_text()) if STATE.exists() else {}
    fresh: dict[str, dict[str, Any]] = {}
    changed = failed = 0
    for repo in list_repos():
        did, rev = repo["did"], repo.get("rev")
        cached = state.get(did)
        if (
            cached
            and cached["rev"] == rev
            and time.time() - cached.get("checked", 0) < MAX_AGE
        ):
            fresh[did] = cached
            continue
        try:
            fresh[did] = {"rev": rev, "checked": time.time(), "repo": describe(did)}
            changed += 1
        except (OSError, RuntimeError, ValueError) as err:
            print(f"{did}: {err}", flush=True)
            failed += 1
            if cached:
                fresh[did] = cached

    indexed = datetime.now(UTC).strftime("%Y-%m-%d %H:%M UTC")
    page = render([entry["repo"] for entry in fresh.values() if entry["repo"]], indexed)
    if not OUT.exists() or OUT.read_text() != page:
        tmp = OUT.with_suffix(".tmp")
        tmp.write_text(page)
        tmp.chmod(0o644)
        tmp.replace(OUT)
    STATE.write_text(json.dumps(fresh))
    print(f"{len(fresh)} repos, {changed} refreshed, {failed} failed", flush=True)


if __name__ == "__main__":
    main()
