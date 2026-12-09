"""Fetch one URL with curl_cffi and extract readable HTML/PDF text."""

import json
import sys
from urllib.parse import urlsplit

import pymupdf
import trafilatura
from curl_cffi import requests
from curl_cffi.requests.exceptions import RequestException

TIMEOUT = 30
MAX_BYTES = 20 * 1024 * 1024


def fail(url: str, kind: str, msg: str, status: int = 0) -> None:
    print(json.dumps({"url": url, "error": msg, "kind": kind, "status": status}))


def extract_pdf(data: bytes) -> tuple[str, str]:
    with pymupdf.open(stream=data, filetype="pdf") as doc:
        title = (doc.metadata or {}).get("title") or ""
        pages = [page.get_text("text").strip() for page in doc]
    content = "\n\n".join(p for p in pages if p)
    return title.strip(), content


def main() -> None:
    url = sys.argv[1]
    fmt = sys.argv[2] if len(sys.argv) > 2 else "markdown"
    scheme = urlsplit(url).scheme.lower()
    if scheme not in ("http", "https"):
        fail(url, "invalid", f"unsupported scheme: {scheme}")
        return

    try:
        resp = requests.get(
            url,
            impersonate="chrome",
            timeout=TIMEOUT,
            allow_redirects=True,
            max_redirects=8,
            stream=True,
        )
    except RequestException as exc:
        fail(url, "network", f"network error: {exc}")
        return

    try:
        status = resp.status_code
        if status == 429:
            fail(url, "rate_limited", "rate limited (HTTP 429)", status)
            return
        if status in (401, 403):
            fail(url, "blocked", f"access blocked (HTTP {status})", status)
            return
        if status >= 400:
            fail(url, "http_error", f"HTTP {status}", status)
            return

        content_length = resp.headers.get("content-length")
        if (
            content_length
            and content_length.isdigit()
            and int(content_length) > MAX_BYTES
        ):
            fail(url, "too_large", f"response exceeded {MAX_BYTES} bytes", status)
            return

        chunks = []
        total = 0
        for chunk in resp.iter_content(chunk_size=65536):
            total += len(chunk)
            if total > MAX_BYTES:
                fail(url, "too_large", f"response exceeded {MAX_BYTES} bytes", status)
                return
            chunks.append(chunk)
        data = b"".join(chunks)

        ctype = (resp.headers.get("content-type") or "").lower()
        final_url = str(resp.url or url)
    finally:
        resp.close()

    if "application/pdf" in ctype or final_url.lower().endswith(".pdf"):
        try:
            title, content = extract_pdf(data)
        except (pymupdf.FileDataError, RuntimeError, ValueError) as exc:
            fail(url, "pdf_error", f"PDF extraction failed: {exc}", status)
            return
        if not content:
            fail(url, "empty", "PDF contained no extractable text", status)
            return
        print(json.dumps({"url": final_url, "title": title, "content": content}))
        return

    if "text/plain" in ctype or "application/json" in ctype:
        text = data.decode(resp.encoding or "utf-8", errors="replace").strip()
        print(json.dumps({"url": final_url, "title": "", "content": text}))
        return

    html = data.decode(resp.encoding or "utf-8", errors="replace")
    out_fmt = "txt" if fmt == "text" else "markdown"
    content = trafilatura.extract(
        html,
        url=final_url,
        output_format=out_fmt,
        include_links=(out_fmt == "markdown"),
        include_tables=True,
    )
    if not content:
        fail(
            url,
            "empty",
            "page returned no readable text (may require JavaScript or sign-in)",
            status,
        )
        return
    meta = trafilatura.extract_metadata(html, default_url=final_url)
    title = (meta.title if meta and meta.title else "").strip()
    print(json.dumps({"url": final_url, "title": title, "content": content}))


if __name__ == "__main__":
    main()
