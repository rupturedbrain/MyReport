#!/usr/bin/env python3
"""Validate the built site (python3 build/check.py public). Stdlib only.

Checks: nav on every page, relative links/assets resolve, drafts excluded
everywhere, section indexes complete, no third-party requests.
"""
import json
import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parent.parent
PUB = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "public"
errors = []


def err(msg):
    errors.append(msg)
    print("FAIL:", msg)


class P(HTMLParser):
    def __init__(self):
        super().__init__()
        self.refs, self.nav, self.ext = [], False, []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "nav" and a.get("aria-label") == "Main":
            self.nav = True
        for k in ("href", "src"):
            v = a.get(k)
            if not v:
                continue
            if re.match(r"^(https?:)?//", v):
                # <a> links to the outside world are fine; resources are not
                if tag != "a":
                    self.ext.append(v)
            elif not re.match(r"^(mailto:|tel:|data:|#|javascript:)", v):
                self.refs.append(v)


def org_pages():
    for f in (ROOT / "org").rglob("*.org"):
        text = f.read_text(encoding="utf-8")
        m = re.search(r"^#\+DRAFT:[ \t]*(\S+)", text, re.M)
        yield f, bool(m and m.group(1).lower() in ("t", "true", "yes")), text


def main():
    if not PUB.is_dir():
        sys.exit("no such directory: %s" % PUB)
    pages = sorted(PUB.rglob("*.html"))
    for h in pages:
        p = P()
        p.feed(h.read_text(encoding="utf-8"))
        rel = h.relative_to(PUB)
        if not p.nav:
            err("%s: no main nav" % rel)
        for u in p.ext:
            err("%s: third-party resource %s" % (rel, u))
        for r in p.refs:
            path = unquote(urlparse(r).path)
            if not path:
                continue
            target = (h.parent / path).resolve()
            if target.is_dir():
                target = target / "index.html"
            if not target.exists():
                err("%s: broken link %s" % (rel, r))

    # absolute URLs inside our own JS/CSS
    for f in list((PUB / "static").rglob("*.js")) + list((PUB / "static").rglob("*.css")):
        for m in re.finditer(r"https?://[^\s\"')]+", f.read_text(encoding="utf-8")):
            if "w3.org" in m.group(0):
                continue
            err("%s: absolute URL %s" % (f.relative_to(PUB), m.group(0)))

    # drafts and section indexes
    index = json.loads((PUB / "search-index.json").read_text(encoding="utf-8"))
    urls = {i["url"] for i in index}
    for f, draft, text in org_pages():
        rel = f.relative_to(ROOT / "org").with_suffix(".html")
        section = rel.parts[0] if len(rel.parts) > 1 else None
        if draft:
            tm = re.search(r"^#\+TITLE:[ \t]*(.*)$", text, re.M)
            title = tm.group(1).strip() if tm else f.stem
            if (PUB / rel).exists():
                err("draft published: %s" % rel)
            if rel.as_posix() in urls:
                err("draft in search index: %s" % rel)
            for h in pages:
                if title in h.read_text(encoding="utf-8"):
                    err("draft title %r appears in %s" % (title, h.relative_to(PUB)))
        elif section in ("projects", "progress", "meetings") and f.name != "index.org":
            if not (PUB / rel).exists():
                err("missing page: %s" % rel)
            if rel.as_posix() not in urls:
                err("not in search index: %s" % rel)
            idx = (PUB / section / "index.html").read_text(encoding="utf-8")
            if 'href="%s"' % rel.name not in idx:
                err("not listed in %s/index.html: %s" % (section, rel.name))

    if errors:
        sys.exit("%d problem(s)" % len(errors))
    print("OK: %d pages, %d indexed, no problems" % (len(pages), len(index)))


main()
