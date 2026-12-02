#!/usr/bin/env python3
"""The release notes for one version, cut from CHANGELOG.md.

  scripts/release_notes.py 0.3.0           the section as Markdown (for the GitHub release)
  scripts/release_notes.py 0.3.0 --html    the same as HTML (for Sparkle's update window)

A version's section starts at "# Tarn <version>" and ends at the next line that starts with "# ".
Exits with status 1 and prints nothing when CHANGELOG.md has no section for the version.
"""
import html
import re
import sys
from pathlib import Path


def section(version: str) -> str | None:
    lines = (Path(__file__).resolve().parent.parent / "CHANGELOG.md").read_text().splitlines()
    start = next((i for i, l in enumerate(lines) if re.match(rf"# Tarn {re.escape(version)}(\s|$)", l)), None)
    if start is None:
        return None
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("# ")), len(lines))
    return "\n".join(lines[start + 1:end]).strip() + "\n"


def inline(text: str) -> str:
    t = html.escape(text, quote=False)
    t = re.sub(r"`([^`]+)`", r"<code>\1</code>", t)
    t = re.sub(r"\*\*([^*]+)\*\*", r"<b>\1</b>", t)
    t = re.sub(r"\*([^*]+)\*", r"<i>\1</i>", t)
    return t


def to_html(md: str) -> str:
    out: list[str] = []
    lines = md.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
        elif line.startswith("## "):
            out.append(f"<h3>{inline(line[3:])}</h3>")
            i += 1
        elif line.startswith("- "):
            out.append("<ul>")
            while i < len(lines) and lines[i].startswith("- "):
                out.append(f"<li>{inline(lines[i][2:])}</li>")
                i += 1
            out.append("</ul>")
        elif line.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                i += 1
            out.append('<table cellpadding="4">')
            for n, row in enumerate(r for r in rows if not all(set(c) <= set("-: ") for c in r)):
                tag = "th" if n == 0 else "td"
                out.append("<tr>" + "".join(f'<{tag} align="left">{inline(c)}</{tag}>' for c in row) + "</tr>")
            out.append("</table>")
        else:
            out.append(f"<p>{inline(line)}</p>")
            i += 1
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    md = section(sys.argv[1])
    if md is None:
        sys.exit(1)
    sys.stdout.write(to_html(md) if "--html" in sys.argv[2:] else md)
