#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["playwright>=1.47", "numpy>=1.26", "pillow>=10.1"]
# ///
"""The launch film: video/launch/film.html, a seek(t) page drawn by the motion-design renderer
(~/.claude/skills/motion-design). Everything inside the Mac's screen is the recorded takes in
video/footage (the same ones the feature videos use); only the type and the black shape that
comes out of the notch are drawn.

    uv run video/launch/cut.py frames          the footage frames the cut uses -> launch/frames/
    uv run video/launch/cut.py sound           the song from the right bar, plus the cues -> launch/out/mix.wav
    uv run video/launch/cut.py stills T [T…]   stills at those times -> launch/out/stills.png
    uv run video/launch/cut.py frame T [T…]    the same, one full-size picture each -> launch/out/frame-T.jpg
    uv run video/launch/cut.py beats | draft | full | qa …    the renderer's own commands

The cut itself (which stretch of which take plays on which beats, and where the camera sits) is
cut.js; the type and the timing of the slates are in film.html.
"""

from __future__ import annotations

import base64
import io
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SKILL = Path.home() / ".claude/skills/motion-design/scripts"
sys.path.insert(0, str(SKILL))

import numpy as np  # noqa: E402
import render as R  # noqa: E402
from PIL import Image  # noqa: E402


def grab(self, t: float) -> np.ndarray:
    """The renderer's capture, but it waits until the footage frame for time t has been decoded
    (film.html's window.settled). Patched in at import, so the render workers get it too."""
    self.page.evaluate("t => { window.seek(t); return window.settled ? window.settled() : null }", t)
    data = self.cdp.send("Page.captureScreenshot", {"format": "png", "optimizeForSpeed": True})["data"]
    return np.asarray(Image.open(io.BytesIO(base64.b64decode(data))).convert("RGB"))


R.Film.grab = grab


def cut() -> dict:
    text = (HERE / "cut.js").read_text()
    return json.loads(text[text.index("{"): text.rindex("}") + 1])


def frames() -> None:
    """Every footage frame the cut can show, named by its frame number in the take."""
    c = cut()
    beat = 60 / c["bpm"]
    want: dict[str, set[int]] = {}
    for s in c["shots"]:
        # A beat of lead (the first shot of a part starts under the slate) and a beat and a half
        # of tail (the last one keeps playing until the next slate has covered it).
        a = s["f0"] - beat - 0.1
        b = s["f0"] + (s["b1"] - s["b0"]) * beat + 1.5 * beat + 0.1
        want.setdefault(s["take"], set()).update(range(max(0, int(a * 60)), int(b * 60) + 1))
    for take, ns in want.items():
        out = HERE / "frames" / take
        out.mkdir(parents=True, exist_ok=True)
        ns = sorted(n for n in ns if not (out / f"{n:05d}.jpg").exists())
        runs: list[list[int]] = []
        for n in ns:
            if runs and n == runs[-1][1] + 1:
                runs[-1][1] = n
            else:
                runs.append([n, n])
        for a, b in runs:
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", f"{a / 60:.4f}", "-i", str(HERE.parent / f"footage/feat-{take}.mov"),
                            "-frames:v", str(b - a + 1), "-start_number", str(a), "-q:v", "2", str(out / "%05d.jpg")], check=True)
        print(f"{take}: {len(ns)} new frames, {len(list(out.glob('*.jpg')))} in all")


def sound() -> None:
    c = cut()
    start = c["drop"] - c["dropBeat"] * 60 / c["bpm"]
    sys.argv = ["render.py", "cues", str(HERE / "film.html")]
    R.main()
    subprocess.run(["uv", "run", str(SKILL / "audio.py"), "mix", str(HERE / "out/cues.json"), "--music", str((HERE / c["song"]).resolve()),
                    "--start", f"{start:.4f}", "--fade-out", "1.4"], check=True)


def frame(times: list[float]) -> None:
    from playwright.sync_api import sync_playwright
    srv, url = R.open_film(HERE / "film.html")
    with sync_playwright() as pw:
        film = R.Film(pw, url)
        for t in times:
            out = HERE / "out" / f"frame-{t:06.3f}.jpg"
            out.parent.mkdir(exist_ok=True)
            Image.fromarray(film.grab(t)).save(out, quality=90)
            print(out)
        film.check()
        film.close()
    srv.shutdown()


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "frames":
        frames()
    elif cmd == "sound":
        sound()
    elif cmd == "frame":
        frame([float(x) for x in sys.argv[2:]])
    elif cmd in ("qa", "strip"):
        R.main()
    else:
        sys.argv = [sys.argv[0], cmd, str(HERE / "film.html"), *sys.argv[2:]]
        R.main()
