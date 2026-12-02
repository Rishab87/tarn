"""Builds video/timeline-features.json for render.swift: the feature video's edited cut.

Each feature is its own real take (video/footage/feat-<take>.mov, recorded by
make_feature_demo.sh). A shot plays its take at real time; only waits for the model may run
faster, and then render.swift shows "sped up" in the corner (everything else says "real time").
Cuts land on the beat of "In Dreamland" by Chillpeach (117.0 BPM, first beat at 0.25 s, measured
with librosa: onset-strength comb over the first 110 s; the phase holds within ±10 ms from
40 s to 160 s). The camera never shows the Dock or the menu bar except in the menu bar shot.

    python3 video/build_feature_timeline.py
"""

import json
from pathlib import Path

HERE = Path(__file__).parent
BEAT, FIRST_BEAT = 60 / 117.01, 0.25
WAIT_SPEED = 4.0          # how much faster a wait for the model plays (labelled "sped up")


def load(take):
    marks, boxes = {}, {}
    for line in (HERE / f"footage/feat-{take}.marks").read_text().splitlines():
        p = line.split()
        if not p:
            continue
        if p[0] == "BOX":
            boxes[p[1]] = tuple(float(v) for v in p[2:6])
        else:
            marks[p[1]] = float(p[0])
    return marks, boxes


def union(*rs):
    rs = [r for r in rs if r]
    x0 = min(r[0] for r in rs); y0 = min(r[1] for r in rs)
    x1 = max(r[0] + r[2] for r in rs); y1 = max(r[1] + r[3] for r in rs)
    return (x0, y0, x1 - x0, y1 - y0)


class Shot:
    """One take, cut into pieces of source time, each at its own speed."""

    def __init__(self, take):
        self.take = take
        self.m, self.b = load(take)
        self.SW, self.SH = self.b["screen"][2:]
        vx, vy, vw, vh = self.b.get("visible", (0, 0, self.SW, self.SH))
        # The safe framing: the visible frame (no menu bar, no Dock), at the video's aspect.
        z = max(self.SH / vh, self.SW / vw) * 1.005
        self.safe = ((vx + vw / 2) / self.SW, (vy + vh / 2) / self.SH, z)
        self.pieces, self.cam, self.caps = [], [], []

    def frame(self, r, fill=0.8, zmax=2.4):
        x, y, w, h = r
        z = fill / max(w / self.SW, h / self.SH)
        z = max(self.safe[2], min(zmax, z))
        # Keep the frame inside the visible area, so a close-up never shows the Dock either.
        vx, vy, vw, vh = self.b.get("visible", (0, 0, self.SW, self.SH))
        fw, fh = self.SW / z, self.SH / z
        cx = min(max(x + w / 2, vx + fw / 2), vx + vw - fw / 2)
        cy = min(max(y + h / 2, vy + fh / 2), vy + vh - fh / 2)
        return (cx / self.SW, cy / self.SH, z)

    def play(self, a, b, speed=1.0):
        if b > a:
            self.pieces.append([a, b, speed])

    def wait(self, a, b):
        """A wait for the model: real time if short, else sped up."""
        self.play(a, b, WAIT_SPEED if b - a > 1.6 else 1.0)

    def key(self, t, f):
        self.cam.append((t, f))

    def caption(self, a, b, text):
        self.caps.append((a, b, text))

    def local(self, t):
        acc = 0.0
        for a, b, s in self.pieces:
            if t <= b:
                return acc + max(0.0, t - a) / s
            acc += (b - a) / s
        return acc

    @property
    def dur(self):
        return sum((b - a) / s for a, b, s in self.pieces)

    def segment(self, fade=0.0):
        mp, acc = [], 0.0
        for a, b, s in self.pieces:
            mp.append([round(acc, 4), round(a, 4)])
            acc += (b - a) / s
            mp.append([round(acc, 4), round(b, 4)])
        # A repeated local time would read as a jump; pieces are contiguous, so drop duplicates.
        clean = []
        for k in mp:
            if clean and abs(clean[-1][0] - k[0]) < 1e-6:
                clean[-1] = k
            else:
                clean.append(k)
        cam = sorted(([round(self.local(t), 3), *[round(v, 4) for v in f]] for t, f in self.cam), key=lambda k: k[0])
        if not cam or cam[0][0] > 0:
            cam.insert(0, [0, *[round(v, 4) for v in (cam[0][1:] if cam else self.safe)]])
        # Where the camera would hold still for a while (someone reading the result), it drifts in
        # slowly instead, so a still screen never looks like a frozen video.
        if self.dur - cam[-1][0] > 1.2:
            cam.append([round(self.dur, 3), *cam[-1][1:]])
        for i in range(1, len(cam)):
            if cam[i][0] - cam[i - 1][0] > 1.2 and cam[i][1:] == cam[i - 1][1:]:
                drift = min(1.05, 1 + 0.012 * (cam[i][0] - cam[i - 1][0]))
                cam[i] = [cam[i][0], cam[i][1], cam[i][2], round(cam[i][3] * drift, 4)]
                for j in range(i + 1, len(cam)):   # later keys at the same framing keep the drifted zoom
                    if cam[j][1:3] == cam[i][1:3]:
                        cam[j][3] = max(cam[j][3], cam[i][3])
        caps = [{"from": round(self.local(a), 3), "to": round(self.local(b), 3), "text": t} for a, b, t in self.caps]
        return {"type": "clip", "src": f"footage/feat-{self.take}.mov", "dur": round(self.dur, 4), "map": clean,
                "cam": cam, "fadeIn": fade, "tag": "real time", "captions": caps}


def snap(shots_and_fades, start=0.0):
    """Stretches each shot's last (real-time) piece so every cut lands on a beat."""
    t = start
    for shot, _ in shots_and_fades:
        end = t + shot.dur
        k = round((end - FIRST_BEAT) / BEAT)
        target = FIRST_BEAT + k * BEAT
        if target <= t + 0.8:
            target += BEAT
        last = shot.pieces[-1]
        last[1] += (target - end) * last[2]
        t = target
    return t


shots = []

# 1. The Pixel sky look at night, then the other three times of day.
def sky_frame(sh):
    """The scene inside Tarn's window: right of the sidebar (140 pt), below the toolbar (52 pt)."""
    bx, by, bw, bh = sh.b["backdrop"]
    x0, y0 = bx + 140, by + 52
    z = max(sh.SW / (bx + bw - x0), sh.SH / (by + bh - y0)) * 1.01
    return ((x0 + bx + bw) / 2 / sh.SW, (y0 + by + bh) / 2 / sh.SH, z)


night = Shot("sky-night")
s = night.m["start"] + 0.4
night.play(s, s + 4.4)
sf = sky_frame(night)
night.key(s, sf)
night.key(s + 4.4, (sf[0], sf[1] + 0.02, sf[2] * 1.06))
night.caption(s + 0.5, s + 4.2, "tarn, in the pixel sky look")
shots.append((night, 0.0))
for p in ("dawn", "day", "dusk"):
    sh = Shot(f"sky-{p}")
    s = sh.m["start"] + 0.6
    sh.play(s, s + 1.45)
    sh.key(s, sky_frame(sh))
    sh.caption(s + 0.05, s + 1.45, p)
    shots.append((sh, 0.0))

# 2. Circle to act: hold ⌥⌘, circle the message, Reply.
c = Shot("circle")
m, b = c.m, c.b
c.play(m["chord"] - 0.5, m["pick"] + 0.5)
c.wait(m["pick"] + 0.5, m["first"] - 0.2)
c.play(m["first"] - 0.2, m["done"] + 3.2)
c.key(m["chord"] - 0.5, c.frame(b["propwin"], fill=0.62))
c.key(m["draw"], c.frame(b["propwin"], fill=0.62))
c.key(m["panel"] + 0.2, c.frame(union(b["sel"], b["panel"]), fill=0.86))
c.key(m["first"], c.frame(union(b["sel"], b["panel-done"]), fill=0.86))
c.key(m["done"] + 0.6, c.frame(b["panel-done"], fill=0.8))
c.caption(m["chord"] - 0.3, m["panel"] - 0.2, "hold ⌥⌘, circle a message")
c.caption(m["pick"] - 0.3, m["first"] + 0.2, "Reply")
shots.append((c, 0.0))

# 3. Write here: hold ⌥⌘, click after a rough sentence, Fix.
w = Shot("write")
m, b = w.m, w.b
w.play(m["chord"] - 0.5, m["pick"] + 0.5)
w.wait(m["pick"] + 0.5, m["first"] - 0.2)
w.play(m["first"] - 0.2, m["done"] + 3.2)
w.key(m["chord"] - 0.5, w.frame(b["propwin"], fill=0.66))
w.key(m["click"] + 0.2, w.frame(b["propwin"], fill=0.66))
w.key(m["panel"] + 0.3, w.frame(union(b["propwin"], b["panel"]), fill=0.9))
w.key(m["done"] + 0.6, w.frame(union(b["propwin"], b["panel-done"]), fill=0.9))
w.caption(m["chord"] - 0.3, m["panel"] - 0.1, "hold ⌥⌘, click where you write")
w.caption(m["pick"] - 0.3, m["first"] + 0.2, "Fix")
shots.append((w, 0.0))

# 4. The quick bar on copied notes: Summarize.
q = Shot("quick")
m, b = q.m, q.b
q.play(m["open"] - 1.0, m["pick"] + 0.5)
q.wait(m["pick"] + 0.5, m["first"] - 0.2)
q.play(m["first"] - 0.2, m["done"] + 3.5)
q.key(m["open"] - 1.0, q.frame(union(b["propwin"], b["panel"]), fill=0.9))
q.key(m["done"], q.frame(union(b["propwin"], b["panel-done"]), fill=0.9))
q.key(m["done"] + 1.0, q.frame(b["panel-done"], fill=0.85))
q.caption(m["open"] - 0.2, m["panel"] + 1.4, "⌥Space, with notes copied")
q.caption(m["pick"] - 0.3, m["first"] + 0.2, "Summarize")
shots.append((q, 0.0))

# 5. Calendar, Reminders and Notes in the chat (made-up stores): the one-time card, then an
# event added after its card is allowed once, tomorrow's events, and a reminder.
def chat_frame(sh):
    """The chat column in Tarn's window: right of the sidebar, below the toolbar."""
    bx, by, bw, bh = sh.b["backdrop"]
    x0, y0 = bx + 140, by + 52
    w, h = bx + bw - x0, by + bh - y0
    z = CHAT_ZOOM
    fh = sh.SH / z
    return ((x0 + w / 2) / sh.SW, min(by + bh - fh / 2, y0 + fh / 2 + (h - fh)) / sh.SH, z)


CHAT_ZOOM = 1.32
if (HERE / "footage/feat-connectors.marks").exists():
    cc = Shot("connectors")
    m = cc.m
    cc.play(m["card"] - 0.2, m["card"] + 3.4)
    cc.key(m["card"] - 0.2, sky_frame(cc))
    cc.caption(m["card"] + 0.2, m["card"] + 3.2, "calendar, reminders and notes, built in")
    shots.append((cc, 0.0))


def chat_step(sh, n, caption=None, last=False):
    m = sh.m
    sh.play(m[f"type{n}"] - 0.3, m[f"send{n}"] + 0.3)
    if f"card{n}" in m:
        sh.wait(m[f"send{n}"] + 0.3, m[f"card{n}"] - 0.3)
        sh.play(m[f"card{n}"] - 0.3, m[f"allow{n}"] + 0.6)
        sh.wait(m[f"allow{n}"] + 0.6, m[f"done{n}"] - 0.8)
        sh.caption(m[f"card{n}"], m[f"allow{n}"] + 0.4, "Allow once")
    else:
        sh.wait(m[f"send{n}"] + 0.3, m.get(f"first{n}", m[f"done{n}"]) - 0.2)
    sh.play(sh.pieces[-1][1], m[f"done{n}"] + (2.6 if last else 1.0))
    if caption:
        sh.caption(m[f"type{n}"] - 0.2, m[f"send{n}"] + 0.6, caption)


if (HERE / "footage/feat-calendar.marks").exists():
    cal = Shot("calendar")
    cal.key(cal.m["type1"] - 0.3, chat_frame(cal))
    chat_step(cal, 1, "your calendar, from the chat")
    chat_step(cal, 2, last=True)
    # The takes run with faster answers on; +18% is this Mac's own timing for the 9B (docs/MODELS.md).
    if "first2" in cal.m:
        cal.caption(cal.m["first2"] + 0.2, cal.m["done2"] + 2.2, "answers 18% faster on this mac")
    shots.append((cal, 0.0))
if (HERE / "footage/feat-reminders.marks").exists():
    rem = Shot("reminders")
    rem.key(rem.m["type1"] - 0.3, chat_frame(rem))
    chat_step(rem, 1, "and reminders", last=True)
    shots.append((rem, 0.0))

# 6. Files: tidy a messy folder, apply, undo.
f = Shot("files")
m, b = f.m, f.b
f.play(m["plan"] - 0.8, m["plan"] + 0.6)
f.wait(m["plan"] + 0.6, m["planned"])
f.play(m["planned"], m["undo"] + 2.0)
fx, fy, fw, fh = b["files"]
f.key(m["plan"] - 0.8, f.frame(b["files"], fill=0.95))     # the whole Tidy window, nothing cut off
f.caption(m["plan"] - 0.6, m["planned"], "tidy a messy folder")
f.caption(m["apply"] - 0.2, m["apply"] + 1.6, "Apply")
f.caption(m["undo"] - 0.2, m["undo"] + 1.6, "Undo")
shots.append((f, 0.0))

# 7. The menu bar icon and its menu.
mb = Shot("menubar")
m, b = mb.m, mb.b
ix, iy, iw, ih = b["menuicon"]
# The icon and the menu that drops from it; this is the only shot that shows the menu bar.
MZ = 3.0
mz = ((ix + iw / 2 + 60) / mb.SW, (mb.SH / MZ / 2) / mb.SH, MZ)
mb.play(m["menu"] - 1.0, m["menu-closed"] - 0.3)
mb.key(m["menu"] - 1.0, mz)
mb.caption(m["menu"] + 0.2, m["menu-closed"] - 0.4, "from the menu bar")
shots.append((mb, 0.0))

end = snap(shots, start=0.0)
segments = [sh.segment(fade) for sh, fade in shots]
card = {"type": "card", "dur": 6.5, "frames": "card-night", "fadeIn": 1.0,
        "lines": ["tarn", "open models, running on your mac.", "music: in dreamland by chillpeach"]}
segments.append(card)
timeline = {"fps": 60, "width": 1848, "height": 1200, "fadeIn": 0.8, "fadeOut": 1.2, "segments": segments}
(HERE / "timeline-features.json").write_text(json.dumps(timeline, indent=1))
t = 0.0
for sh, _ in shots:
    sped = sum((b - a) for a, b, s in sh.pieces if s > 1)
    print(f"{t:6.2f}–{t + sh.dur:6.2f}  {sh.take:10s} {sh.dur:5.2f} s" + (f"  ({sped:.1f} s of waiting at {WAIT_SPEED:g}x)" if sped else ""))
    t += sh.dur
print(f"{t:6.2f}–{t + 6.5:6.2f}  card; total {t + 6.5:.1f} s")
