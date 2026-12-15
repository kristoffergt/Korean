"""Makes Desk's two Windows icons in desktop/windows/Assets:
Desk.ico, the app icon (the site's own icon-512.png at every size Windows
asks for), and Tray.ico, a calendar drawn for the notification area (a white
page with a green top band, rings and a grid of days, outlined so it shows on
a dark and a light taskbar). Run from the repository root with PIL:
  python3 desktop/windows/tools/make_icons.py
"""
import os
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
OUT = os.path.join(HERE, '..', 'Assets')
os.makedirs(OUT, exist_ok=True)

src = Image.open(os.path.join(ROOT, 'icon-512.png')).convert('RGBA')
src.save(os.path.join(OUT, 'Desk.ico'), sizes=[(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48), (64, 64), (128, 128), (256, 256)])


def tray(n):
    k = 8  # drawn large, then scaled down for clean edges
    s = n * k
    im = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    pad = s * 0.08
    top = s * 0.16
    r = s * 0.12
    edge = (40, 44, 42, 255)
    green = (79, 117, 99, 255)
    line = max(k, round(s * 0.06))
    box = [pad, top, s - pad, s - pad * 0.6]
    d.rounded_rectangle(box, radius=r, fill=(255, 255, 255, 255), outline=edge, width=line)
    band = [pad + line / 2, top + line / 2, s - pad - line / 2, top + s * 0.26]
    d.rounded_rectangle(band, radius=r * 0.8, fill=green)
    d.rectangle([band[0], band[1] + (band[3] - band[1]) / 2, band[2], band[3]], fill=green)
    ring_w = max(k, round(s * 0.09))
    for x in (s * 0.32, s * 0.68):
        d.rounded_rectangle([x - ring_w / 2, top - s * 0.1, x + ring_w / 2, top + s * 0.1], radius=ring_w / 2, fill=edge)
    # Days: three rows of three.
    gx0, gx1 = s * 0.25, s * 0.75
    gy0, gy1 = top + s * 0.38, s - pad * 0.6 - s * 0.14
    dot = s * 0.1
    for row in range(3):
        for col in range(3):
            cx = gx0 + (gx1 - gx0) * col / 2
            cy = gy0 + (gy1 - gy0) * row / 2
            fill = green if (row, col) == (1, 1) else edge
            d.rectangle([cx - dot / 2, cy - dot / 2, cx + dot / 2, cy + dot / 2], fill=fill)
    return im.resize((n, n), Image.LANCZOS)


sizes = [16, 20, 24, 32, 40, 48, 64]
big = tray(256)
big.save(os.path.join(OUT, 'Tray.ico'), sizes=[(n, n) for n in sizes], append_images=[tray(n) for n in sizes])
print('icons written')
