#!/usr/bin/env python3
"""Generate Tarn/Resources/catalog.json from scripts/catalog.source.json.

catalog.source.json holds hand-picked facts (which file, quality rank, measured memory use,
sampling). This adds what must be exact, read from the Hugging Face API: the pinned commit,
file size and SHA-256. Run after editing the source: python3 scripts/build_catalog.py

Models already in catalog.json keep their pins; pass --refresh to re-pin all of them.
"""
from __future__ import annotations

import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def get(url: str) -> object:
    with urllib.request.urlopen(url, timeout=30) as r:
        return json.load(r)


PART = re.compile(r"^(.*)-(\d{5})-of-(\d{5})\.gguf$")


def main() -> None:
    refresh = "--refresh" in sys.argv
    dest = ROOT / "Tarn" / "Resources" / "catalog.json"
    pinned = {m["id"]: m for m in json.loads(dest.read_text())} if dest.exists() else {}
    entries = json.loads((ROOT / "scripts" / "catalog.source.json").read_text())
    out = []
    for e in entries:
        entry = {k: v for k, v in e.items() if k not in ("repo", "path", "revision", "visionPath")}
        old = pinned.get(e["id"])
        # A model already in the catalog keeps its pinned commit, size and hashes, so adding a
        # model never changes the files other users were given. --refresh re-pins everything.
        if old and not refresh and old["file"]["repo"] == e["repo"] and old["file"]["path"] == e["path"] \
                and (old.get("vision") or {}).get("path") == e.get("visionPath"):
            entry["file"] = old["file"]
            if old.get("vision"):
                entry["vision"] = old["vision"]
            out.append(entry)
            print(f"{e['id']:<28} kept at {old['file']['revision'][:8]}")
            continue
        info = get(f"https://huggingface.co/api/models/{e['repo']}")
        if info.get("gated"):
            raise SystemExit(f"{e['repo']} is gated; Tarn can only use models anyone can download.")
        revision = e.get("revision") or info["sha"]
        trees: dict[str, list] = {}

        def lfs(path: str) -> dict:
            folder = path.rsplit("/", 1)[0] if "/" in path else ""
            if folder not in trees:
                trees[folder] = get(f"https://huggingface.co/api/models/{e['repo']}/tree/{revision}" + (f"/{folder}" if folder else ""))
            f = next((x for x in trees[folder] if x["path"] == path), None)
            if not f or not f.get("lfs"):
                raise SystemExit(f"{e['repo']}/{path} not found at {revision}")
            return f["lfs"]

        first = lfs(e["path"])
        entry["file"] = {"repo": e["repo"], "path": e["path"], "revision": revision, "size": first["size"], "sha256": first["oid"]}
        # Files over 50 GB are split on Hugging Face: name-00001-of-0000N.gguf. Pin every part.
        split = PART.match(e["path"])
        if split and int(split.group(3)) > 1:
            count = int(split.group(3))
            parts = []
            for i in range(1, count + 1):
                path = f"{split.group(1)}-{i:05d}-of-{count:05d}.gguf"
                part = lfs(path)
                parts.append({"path": path, "size": part["size"], "sha256": part["oid"]})
            entry["file"]["size"] = sum(p["size"] for p in parts)
            entry["file"]["parts"] = parts
        if e.get("visionPath"):
            v = lfs(e["visionPath"])
            entry["vision"] = {"repo": e["repo"], "path": e["visionPath"], "revision": revision, "size": v["size"], "sha256": v["oid"]}
        out.append(entry)
        vis = f" + vision {entry['vision']['size'] / 1e9:.2f} GB" if "vision" in entry else ""
        parts = f" in {len(entry['file']['parts'])} parts" if "parts" in entry["file"] else ""
        print(f"{e['id']:<28} {entry['file']['size'] / 1e9:7.2f} GB{parts}{vis}  {revision[:8]}  {entry['file']['sha256'][:12]}")
    dest.write_text(json.dumps(out, indent=2) + "\n")
    print(f"Wrote {len(out)} models to {dest.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
