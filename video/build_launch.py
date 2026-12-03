"""Builds video/out/tarn-launch.mp4: a launch cut of under 30 seconds from the four real takes
(reply, fix, talk, shelf), opening on "now tarn lives outside the chatbox".

Unlike the feature videos this one is cut for pace: each take is trimmed to its moments (hard
cuts, never sped up), the camera punches in at every cut, and the five parts are joined with
quick transitions. Everything on screen is still the recorded app; only the opening title and
the end card are drawn. Cuts land on the beat of "In Dreamland" (117.01 BPM, first beat 0.25 s).

    python3 video/build_launch.py
"""

import json
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).parent
_src = (HERE / "build_feature_timeline.py").read_text()
exec(_src[:_src.index("shots = []")])          # Shot, union, BEAT, FIRST_BEAT

W, H, FPS = 1848, 1200, 60
X = 0.26                                        # each transition, seconds (half a beat)
OUT = HERE / "out"
TMP = OUT / "launch"
TMP.mkdir(parents=True, exist_ok=True)


def beat(k):
    return FIRST_BEAT + k * BEAT


# Where the parts meet (the middle of each transition), on the beat.
C1, C2, C3, C4 = beat(5), beat(19), beat(32), beat(50)
CARD = 4.0


def piece(shot, a, b, frame, caption=None, punch=1.07, top=False):
    """One trimmed stretch of a take at real time, with a camera that punches in and settles."""
    d = b - a
    x, y, z = frame
    seg = {"type": "clip", "src": f"footage/feat-{shot.take}.mov", "dur": round(d, 4), "map": [[0, round(a, 4)], [round(d, 4), round(b, 4)]],
           "cam": [[0, x, y, round(z * punch, 4)], [min(0.34, d * 0.6), x, y, z], [round(d, 3), x, y, round(z * 1.012, 4)]],
           "fadeIn": 0, "captions": []}
    if caption:
        # Bigger than the feature videos' captions: this cut is read at a glance.
        seg["captions"].append({"from": 0.05, "to": round(d - 0.05, 3), "text": caption, "size": 44, "top": top})
    return seg


def fit(segs, total):
    """Stretches the first and last stretch a little so the part lasts exactly `total` (the
    extra is what the transitions overlap)."""
    extra = total - sum(s["dur"] for s in segs)
    for s, share in ((segs[0], 0.5), (segs[-1], 0.5)):
        add = extra * share
        if s is segs[0]:
            s["map"][0][1] = round(s["map"][0][1] - add, 4)
        else:
            s["map"][1][1] = round(s["map"][1][1] + add, 4)
        s["dur"] = round(s["dur"] + add, 4)
        s["map"][1][0] = s["dur"]
        s["cam"][-1][0] = round(s["dur"], 3)
        for c in s["captions"]:
            c["to"] = round(s["dur"] - 0.05, 3)
    return segs


def render(name, segs):
    tl = {"fps": FPS, "width": W, "height": H, "fadeIn": 0, "fadeOut": 0, "segments": segs}
    # The renderer reads footage relative to the timeline file, so that sits beside the footage.
    timeline = HERE / f"timeline-launch-{name}.json"
    timeline.write_text(json.dumps(tl, indent=1))
    subprocess.run(["./render", timeline.name, str(TMP / f"{name}.mp4")], cwd=HERE, check=True, stdout=subprocess.DEVNULL)
    timeline.unlink()
    return TMP / f"{name}.mp4"


# MARK: the three features

r = Shot("reply")
m, b = r.m, r.b
both = union(b["propwin"], b["replywin"])
near = r.frame(union(b["sel"], b["panel"]), fill=0.74)
reply = [
    piece(r, m["draw"] - 0.2, m["draw"] + 1.4, r.frame(b["propwin"], fill=0.74), "hold ⌥⌘, circle a message"),
    piece(r, m["panel"] - 0.25, m["panel"] + 0.85, near, "it offers what fits"),
    piece(r, m["pick"] - 0.1, m["pick"] + 0.5, near, "Reply", punch=1.04),
    piece(r, m["done"] - 0.6, m["done"] + 0.2, r.frame(both, fill=0.95), "typed for you"),
]
f = Shot("fix")
m, b = f.m, f.b
around = f.frame(union(b["propwin"], b["panel"]), fill=0.9)
fix = [
    piece(f, m["click"] - 0.35, m["panel"] + 0.65, around, "click in any text box"),
    piece(f, m["pick"] - 0.1, m["pick"] + 0.35, around, "Fix", punch=1.04),
    piece(f, m["done"] - 0.55, m["done"] + 0.6, f.frame(union(b["propwin"], b["panel-done"]), fill=0.9), "fixed in place"),
]
part_a = fit(reply, beat(13) - C1 + X / 2) + fit(fix, C2 - beat(13) + X / 2)

t = Shot("talk")
m, b = t.m, t.b
# The pill is small and at the bottom of the screen: the camera goes to it while it listens and
# cleans, then to the window as the text lands.
pill = t.frame(b["pill"], fill=0.62)
talk = fit([
    # The pill is at the bottom of these frames, so their captions go at the top.
    piece(t, m["talk"] - 0.1, m["talk"] + 1.7, pill, "hold ⌃⌥ and talk", top=True),
    piece(t, m["release"] - 3.4, m["release"] - 2.0, pill, "say it however it comes out", punch=1.04, top=True),
    piece(t, m["release"] - 0.1, m["release"] + 1.6, pill, "let go: tarn cleans it up", punch=1.04, top=True),
    piece(t, m["typed"] - 0.35, m["typed"] + 1.4, t.frame(b["propwin"], fill=0.8), "typed where your cursor is"),
], C3 - C2 + X)

s = Shot("shelf")
m, b = s.m, s.b
# The notch is at the very top of the screen, above the area the other shots stay inside.
top = (0.5, 0.335, 1.5)
close = ((b["shelf"][0] + b["shelf"][2] / 2) / s.SW, 0.27, 1.85)
shelf = fit([
    piece(s, m["select"] - 0.1, m["select"] + 0.8, top, "drag files from anywhere"),
    piece(s, m["drag"] + 0.45, m["drop"] + 0.55, top, "the notch catches them", punch=1.04),
    piece(s, m["pick"] - 0.1, m["pick"] + 0.9, close, "one click: Rename & organize"),
    # The names arrive and are applied; then the folder itself, sorted.
    piece(s, m["planned"] - 1.0, m["planned"] + 0.9, close, None, punch=1.04),
    piece(s, m["planned"] + 0.9, m["planned"] + 2.8, top, "renamed and sorted, one Undo"),
], C4 - C3 + X)

# MARK: the opening title (drawn) and the end card

FONT = "/System/Library/Fonts/Supplemental/Iowan Old Style.ttc"


def spring(x, w=17.0):
    """0 → 1, quick and without a bounce."""
    return 0.0 if x <= 0 else 1 - (1 + w * x) * pow(2.718281828, -w * x)


def title(path, dur):
    sky = [Image.open(p).convert("RGB").resize((W, H), Image.LANCZOS) for p in sorted((HERE / "card-night").glob("frame-*.png"))]
    font = ImageFont.truetype(FONT, 168)
    lines = [(["now", "tarn", "lives"], [beat(0), beat(1), beat(2)], H * 0.40), (["outside", "the", "chatbox"], [beat(3)] * 3, H * 0.60)]
    space = font.getlength(" ")
    words = []
    for texts, starts, cy in lines:
        widths = [font.getlength(x) for x in texts]
        x = (W - (sum(widths) + space * (len(texts) - 1))) / 2
        for text, start, w in zip(texts, starts, widths):
            box = font.getbbox(text)
            img = Image.new("RGBA", (int(w) + 40, 260), (0, 0, 0, 0))
            ImageDraw.Draw(img).text((20, 30), text, font=font, fill=(246, 244, 238, 255))
            words.append((img, x + w / 2, cy, start))
            x += w + space
    frames = TMP / "title"
    frames.mkdir(exist_ok=True)
    n = round(dur * FPS)
    for i in range(n):
        tt = i / FPS
        base = sky[(i // 5) % len(sky)].copy()
        base = Image.blend(base, Image.new("RGB", (W, H), (6, 9, 20)), 0.38)
        # The whole title rushes toward the viewer as the first cut arrives.
        rush = spring((tt - (dur - 0.42)) * 0.9, 9.0)
        zoom = 1 + 0.22 * rush
        for img, cx, cy, start in words:
            k = spring(tt - start)
            if k <= 0.001:
                continue
            scale = (1.32 - 0.32 * k) * zoom
            ww, hh = int(img.width * scale), int(img.height * scale)
            glyph = img.resize((ww, hh), Image.LANCZOS)
            if k < 0.999:
                glyph.putalpha(glyph.getchannel("A").point(lambda a, k=k: int(a * min(1.0, k * 1.6))))
            px = W / 2 + (cx - W / 2) * zoom - ww / 2
            py = H / 2 + (cy - H / 2) * zoom - hh / 2 + (1 - k) * 46
            base.paste(glyph, (int(px), int(py)), glyph)
        base.save(frames / f"f{i:04d}.png")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", str(FPS), "-i", str(frames / "f%04d.png"), "-c:v", "libx264", "-preset", "slow",
                    "-crf", "14", "-pix_fmt", "yuv420p", str(path)], check=True)
    return path


D1 = C1 + X / 2
parts = [title(TMP / "title.mp4", D1), render("a", part_a), render("b", talk), render("c", shelf),
         render("card", [{"type": "card", "dur": CARD + X / 2, "frames": "card-night", "fadeIn": 0,
                          "lines": ["tarn", "now outside the chatbox. open models, on your mac.", "music: in dreamland by chillpeach"]}])]
durs = [float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(p)], capture_output=True, text=True).stdout) for p in parts]

# MARK: join with transitions, add the music

kinds = ["zoomin", "hblur", "pixelize", "fadeblack"]
# The parts come from two encoders: give them one frame rate, time base and pixel format first.
chain = [f"[{i}:v]fps={FPS},format=yuv420p,setsar=1,settb=AVTB[p{i}]" for i in range(len(parts))]
last, offset = "[p0]", 0.0
for i, kind in enumerate(kinds):
    offset += durs[i] - X
    out = f"[v{i + 1}]"
    chain.append(f"{last}[p{i + 1}]xfade=transition={kind}:duration={X}:offset={offset:.4f}{out}")
    last = out
total = offset + durs[-1]
music = HERE / "music/in-dreamland.m4a"
chain.append(f"[{len(parts)}:a]atrim=0:{total:.3f},asetpts=PTS-STARTPTS,afade=t=in:d=0.3,afade=t=out:st={total - 2.2:.3f}:d=2.2[a]")
cmd = ["ffmpeg", "-v", "error", "-y"]
for p in parts:
    cmd += ["-i", str(p)]
cmd += ["-i", str(music), "-filter_complex", ";".join(chain), "-map", last, "-map", "[a]", "-c:v", "libx264", "-preset", "slow", "-crf", "16",
        "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", str(OUT / "tarn-launch.mp4")]
subprocess.run(cmd, check=True)
print(f"parts {[round(d, 2) for d in durs]} → {total:.2f} s: {OUT / 'tarn-launch.mp4'}")
