# /// script
# dependencies = ["pillow"]
# ///
"""Tiles rendered frames (out/<dir>/element-*.jpeg) into one picture to look at: sheet.py DIR [cols] [width]"""
import sys, glob, re
from PIL import Image, ImageDraw
d = sys.argv[1]; cols = int(sys.argv[2]) if len(sys.argv) > 2 else 3; w = int(sys.argv[3]) if len(sys.argv) > 3 else 640
fs = sorted(glob.glob(f'{d}/element-*.*'))
ims = []
for fn in fs:
    im = Image.open(fn).convert('RGB'); im = im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
    n = int(re.findall(r'(\d+)\.', fn)[-1]); dr = ImageDraw.Draw(im); dr.rectangle([0, 0, 92, 20], fill=(0, 0, 0)); dr.text((4, 4), f"{n / 60:.2f}s f{n}", fill=(255, 230, 0))
    ims.append(im)
h = ims[0].height; rows = (len(ims) + cols - 1) // cols
s = Image.new('RGB', (w * cols + 6 * (cols - 1), h * rows + 6 * (rows - 1)), (25, 25, 25))
for i, im in enumerate(ims): s.paste(im, ((i % cols) * (w + 6), (i // cols) * (h + 6)))
s.save(f'{d}.jpg', quality=86); print(f'{d}.jpg', s.size)
