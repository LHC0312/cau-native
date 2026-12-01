# 같은 이름 그림을 여러 폴더에서 가로로 이어 붙임 (갈래 비교): compare.py out.jpg 폴더1 폴더2 ...
import sys, glob, os
from PIL import Image, ImageDraw
out, ds = sys.argv[1], sys.argv[2:]
names = sorted(os.path.basename(f) for f in glob.glob(ds[0] + '/*.jpg'))
W, H = 480, 270
S = Image.new('RGB', (W * len(ds), H * len(names)))
for r, n in enumerate(names):
    for c, d in enumerate(ds):
        p = d + '/' + n
        if not os.path.exists(p): continue
        im = Image.open(p).resize((W, H)); D = ImageDraw.Draw(im)
        D.rectangle((0, 0, 150, 16), fill=(0, 0, 0)); D.text((3, 2), n[:-4] + ' ' + os.path.basename(d.rstrip('/')), fill=(255, 255, 0))
        S.paste(im, (c * W, r * H))
S.save(out, quality=85)
