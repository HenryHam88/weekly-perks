"""生成启动图标：灰绿底 + 白色「词」字 + 一颗小星（装备词条）。"""
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONT_CANDIDATES = [
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc',
    '/usr/share/fonts/opentype/noto/NotoSerifCJK-Bold.ttc',
]
font_path = next(p for p in FONT_CANDIDATES if os.path.exists(p))


def draw(size):
    s = size * 4
    im = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([0, 0, s - 1, s - 1], radius=int(s * 0.22), fill=(102, 128, 95, 255))
    d.rounded_rectangle([int(s * .06), int(s * .06), s - int(s * .06), s - int(s * .06)], radius=int(s * 0.18), outline=(217, 203, 180, 255), width=max(2, s // 60))
    f = ImageFont.truetype(font_path, int(s * 0.56))
    t = '词'
    b = d.textbbox((0, 0), t, font=f)
    w, h = b[2] - b[0], b[3] - b[1]
    d.text(((s - w) / 2 - b[0], (s - h) / 2 - b[1] + s * 0.02), t, font=f, fill=(255, 255, 255, 255))
    # 右上角小星
    import math
    cx, cy, r = s * 0.78, s * 0.22, s * 0.09
    pts = []
    for i in range(10):
        a = -math.pi / 2 + i * math.pi / 5
        rr = r if i % 2 == 0 else r * 0.45
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    d.polygon(pts, fill=(226, 196, 138, 255))
    return im.resize((size, size), Image.LANCZOS)


sizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
for k, v in sizes.items():
    p = os.path.join(ROOT, 'android/app/src/main/res', f'mipmap-{k}', 'ic_launcher.png')
    draw(v).save(p)
draw(512).save(os.path.join(ROOT, 'docs/logo.png'))
print('ok', font_path)
