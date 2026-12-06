#!/usr/bin/env python3
# 12-06 경로 추적 | 전 | 뒤 세 장 (raster_pair.py 결과 셋을 나란히) + 선택: 잘라 키운 줄 (--crop x0,y0,x1,y1 , 1280x720 기준)
#  쓰기: tri_pair.py <출력.jpg> <pt.png> <전.png> <뒤.png> [--labels "a|b|c"] [--crop ...] [--zoom 3]
import argparse
from PIL import Image, ImageDraw, ImageFont
ap = argparse.ArgumentParser(); ap.add_argument('out'); ap.add_argument('imgs', nargs=3); ap.add_argument('--labels', default='경로 추적 (기준)|전|뒤')
ap.add_argument('--crop', action='append', default=[]); ap.add_argument('--zoom', type=float, default=3)
a = ap.parse_args()
ims = [Image.open(p).convert('RGB').resize((1280, 720)) for p in a.imgs]; L = a.labels.split('|')
rows = [ims] + [[im.crop(tuple(map(int, c.split(',')))) for im in ims] for c in a.crop]
rows = [[r.resize((int(r.width * (1 if k == 0 else a.zoom)), int(r.height * (1 if k == 0 else a.zoom))), Image.LANCZOS) for r in row] for k, row in enumerate(rows)]
W = max(sum(r.width for r in row) + 16 for row in rows); H = sum(row[0].height for row in rows) + 36 + 8 * len(rows)
S = Image.new('RGB', (W, H), (20, 20, 20)); d = ImageDraw.Draw(S)
try: f = ImageFont.truetype('/System/Library/Fonts/AppleSDGothicNeo.ttc', 22)
except Exception: f = None
y = 36
for row in rows:
    x = 0
    for im in row: S.paste(im, (x, y)); x += im.width + 8
    y += row[0].height + 8
for k in range(3): d.text((10 + k * (1280 + 8), 6), L[k], fill=(255, 255, 255), font=f)
S.save(a.out, quality=90); print(a.out)
