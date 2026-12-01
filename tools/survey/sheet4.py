# 점마다 네 방향 한 줄: 4 x 4 (타일 480x270) 판. sheet4.py 폴더 출력폴더
import sys, glob, os
from PIL import Image, ImageDraw
d, out = sys.argv[1], sys.argv[2]
fs = sorted(glob.glob(d + '/*.jpg')); os.makedirs(out, exist_ok=True)
for s in range(0, len(fs), 16):
    S = Image.new('RGB', (1920, 1080))
    for k, f in enumerate(fs[s:s + 16]):
        im = Image.open(f).resize((480, 270)); D = ImageDraw.Draw(im)
        D.rectangle((0, 0, 50, 14), fill=(0, 0, 0)); D.text((3, 1), os.path.basename(f)[:-4], fill=(255, 255, 0))
        S.paste(im, ((k % 4) * 480, (k // 4) * 270))
    S.save(f'{out}/s{s // 16:02d}.jpg', quality=85)
