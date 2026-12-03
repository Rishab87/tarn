"""Builds video/timeline-smart.json for render.swift: the second feature video's edited cut
(smart options, typing in place, hold to talk, the drop shelf).

Same rules as build_feature_timeline.py, whose Shot and snap it reuses: each feature is its own
real take (video/footage/feat-<take>.mov, recorded by make_feature_demo.sh), played at real time;
only waits for the model may run faster, labelled "sped up". Cuts land on the beat.

Also writes video/out/smart-voice.txt: how far into the cut the talking starts, so the render
can lay props/talk.aiff (the very sound the talk take heard) under that scene.

    python3 video/build_smart_timeline.py
"""

import json
from pathlib import Path

HERE = Path(__file__).parent
# Shot, snap, union and the beat come from the first video's builder (everything above its shots).
_src = (HERE / "build_feature_timeline.py").read_text()
exec(_src[:_src.index("shots = []")])

shots = []

# 1. Circle a message: the box offers Reply first, and the reply is typed into the other window.
r = Shot("reply")
m, b = r.m, r.b
both = union(b["propwin"], b["replywin"])
r.play(m["chord"] - 0.5, m["pick"] + 0.4)
r.wait(m["pick"] + 0.4, m["first"] - 0.2)
r.play(m["first"] - 0.2, m["done"] + 3.4)
r.key(m["chord"] - 0.5, r.frame(both, fill=0.94))
r.key(m["draw"], r.frame(b["propwin"], fill=0.72))
r.key(m["panel"] + 0.25, r.frame(union(b["sel"], b["panel"]), fill=0.88))
r.key(m["pick"] + 0.3, r.frame(union(b["sel"], b["panel"]), fill=0.88))
r.key(m["done"] - 0.2, r.frame(both, fill=0.94))
r.caption(m["chord"] - 0.3, m["panel"] - 0.2, "hold ⌥⌘, circle a message")
r.caption(m["panel"] + 0.2, m["pick"] + 0.3, "it offers what fits")
r.caption(m["done"] - 0.1, m["done"] + 3.0, "typed where your cursor was")
shots.append((r, 0.0))

# 2. Click in a text box: Fix goes over the words that were there.
f = Shot("fix")
m, b = f.m, f.b
f.play(m["chord"] - 0.5, m["pick"] + 0.4)
f.wait(m["pick"] + 0.4, m["first"] - 0.2)
f.play(m["first"] - 0.2, m["done"] + 3.2)
f.key(m["chord"] - 0.5, f.frame(b["propwin"], fill=0.7))
f.key(m["click"] + 0.2, f.frame(b["propwin"], fill=0.7))
f.key(m["panel"] + 0.3, f.frame(union(b["propwin"], b["panel"]), fill=0.9))
f.key(m["done"] + 0.4, f.frame(union(b["propwin"], b["panel-done"]), fill=0.9))
f.caption(m["chord"] - 0.3, m["panel"] - 0.1, "hold ⌥⌘, click in any text box")
f.caption(m["pick"] - 0.3, m["first"] + 0.2, "Fix")
f.caption(m["done"] - 0.1, m["done"] + 2.8, "replaced in place")
shots.append((f, 0.0))

# 3. Hold ⌃⌥ and talk: cleaned, then typed.
t = Shot("talk")
m, b = t.m, t.b
t.play(m["talk"] - 0.6, m["typed"] + 3.2)
t.key(m["talk"] - 0.6, t.frame(union(b["propwin"], b["pill"]), fill=0.9))
t.caption(m["talk"] - 0.3, m["release"] - 0.2, "hold ⌃⌥ and talk")
t.caption(m["release"] + 0.1, m["typed"] + 2.8, "let go: cleaned up and typed")
shots.append((t, 0.0))

# 4. Drag files anywhere: the shelf slides out, takes them, renames and organizes them.
s = Shot("shelf")
m, b = s.m, s.b
# The notch is at the very top of the screen, above the area the other shots stay inside, so
# this shot frames the top two thirds of the screen itself.
whole = (0.5, 0.335, 1.5)
s.play(m["select"] - 0.6, m["pick"] + 0.5)
s.wait(m["pick"] + 0.5, m["planned"] - 0.3)
s.play(m["planned"] - 0.3, m["applied"])
s.key(m["select"] - 0.6, whole)
s.key(m["drop"] + 0.4, whole)
s.key(m["pick"] + 0.3, (0.5, 0.27, 1.85))
s.key(m["planned"] + 1.2, (0.5, 0.27, 1.85))
s.key(m["planned"] + 2.0, whole)
s.caption(m["select"] - 0.3, m["drag"] + 0.6, "drag files anywhere")
s.caption(m["drop"] - 0.4, m["pick"] + 0.4, "the notch catches them")
s.caption(m["pick"] - 0.2, m["pick"] + 1.6, "one click: Rename & organize")
s.caption(m["planned"] + 0.3, m["applied"] - 0.2, "renamed and sorted, one Undo")
shots.append((s, 0.0))

end = snap(shots, start=0.0)
segments = [sh.segment(fade) for sh, fade in shots]
card = {"type": "card", "dur": 6.5, "frames": "card-night", "fadeIn": 1.0,
        "lines": ["tarn", "open models, running on your mac.", "music: in dreamland by chillpeach"]}
segments.append(card)
timeline = {"fps": 60, "width": 1848, "height": 1200, "fadeIn": 0.8, "fadeOut": 1.2, "segments": segments}
(HERE / "timeline-smart.json").write_text(json.dumps(timeline, indent=1))

at = 0.0
voice = None
for sh, _ in shots:
    sped = sum((b - a) for a, b, sp in sh.pieces if sp > 1)
    print(f"{at:6.2f}–{at + sh.dur:6.2f}  {sh.take:10s} {sh.dur:5.2f} s" + (f"  ({sped:.1f} s of waiting at {WAIT_SPEED:g}x)" if sped else ""))
    if sh.take == "talk":
        # The file starts playing as the pill starts listening.
        voice = at + sh.local(sh.m["listening"])
    at += sh.dur
print(f"{at:6.2f}–{at + 6.5:6.2f}  card; total {at + 6.5:.1f} s")
(HERE / "out").mkdir(exist_ok=True)
(HERE / "out/smart-voice.txt").write_text("" if voice is None else f"{voice:.3f}")
