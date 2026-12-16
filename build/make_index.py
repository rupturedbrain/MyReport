#!/usr/bin/env python3
"""Build public/search-index.json from org/**/*.org (Python 3 stdlib only).

Skips drafts (#+DRAFT: t), the home page and the search page.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ORG = ROOT / "org"
OUT = ROOT / "public" / "search-index.json"
SECTIONS = {"projects", "progress", "meetings"}
BODY_CAP = 20000  # characters of body text kept per page


def keyword(key, text):
    m = re.search(r"^#\+%s:[ \t]*(.*)$" % key, text, re.M | re.I)
    return m.group(1).strip() if m else ""


def strip_org(text):
    """Reduce Org markup to plain text (good enough for searching)."""
    text = re.sub(r"^#\+begin_export.*?^#\+end_export[ \t]*$", "", text, flags=re.M | re.S | re.I)
    text = re.sub(r"^[ \t]*:PROPERTIES:.*?^[ \t]*:END:[ \t]*$", "", text, flags=re.M | re.S)
    text = re.sub(r"^[ \t]*#\+(begin|end)_\w+.*$", "", text, flags=re.M | re.I)
    text = re.sub(r"^#\+\w+:.*$", "", text, flags=re.M)             # keywords
    text = re.sub(r"^[ \t]*(DEADLINE|SCHEDULED|CLOSED):.*$", "", text, flags=re.M)
    text = re.sub(r"\[\[[^\]]*\]\[([^\]]*)\]\]", r"\1", text)         # [[url][text]]
    text = re.sub(r"\[\[([^\]]*)\]\]", r"\1", text)                    # [[url]]
    text = re.sub(r"^\*+ +(TODO|DONE) +", "", text, flags=re.M)        # todo states
    text = re.sub(r"^\*+ +", "", text, flags=re.M)                     # headline stars
    text = re.sub(r"[ \t]:[\w@:]+:[ \t]*$", "", text, flags=re.M)      # heading tags
    text = re.sub(r"^[ \t]*\|[-+]+\|?[ \t]*$", "", text, flags=re.M)   # table rules
    text = text.replace("|", " ")
    text = re.sub(r"^[ \t]*([-+]|\d+[.)])[ \t]+", "", text, flags=re.M)  # list bullets
    text = re.sub(r"(?<!\w)([*/=~+_])(\S(?:.*?\S)?)\1(?!\w)", r"\2", text)  # emphasis
    return re.sub(r"\s+", " ", text).strip()


def is_true(v):
    return v.strip().lower() in ("t", "true", "yes")


def main():
    pages = []
    for f in sorted(ORG.rglob("*.org")):
        rel = f.relative_to(ORG)
        if len(rel.parts) < 2 or rel.parts[0] not in SECTIONS:
            continue  # home, search
        if rel.name == "index.org":
            continue  # generated/hand-written section index
        text = f.read_text(encoding="utf-8")
        if is_true(keyword("DRAFT", text)):
            continue
        m = re.search(r"\d{4}-\d{2}-\d{2}", keyword("DATE", text))
        tags = [t for t in keyword("FILETAGS", text).split(":") if t.strip()]
        pages.append({
            "title": keyword("TITLE", text) or f.stem,
            "url": rel.with_suffix(".html").as_posix(),
            "section": rel.parts[0],
            "date": m.group(0) if m else "",
            "tags": tags,
            "description": keyword("DESCRIPTION", text),
            "body": strip_org(text)[:BODY_CAP],
        })
    pages.sort(key=lambda p: (p["date"], p["url"]), reverse=True)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(pages, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print("search index: %d pages -> %s" % (len(pages), OUT.relative_to(ROOT)))


if __name__ == "__main__":
    sys.exit(main())
