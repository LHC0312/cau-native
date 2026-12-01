# 점검 그림 묶음: 폴더의 jpg 를 3x3 (타일 640x360) 판으로, 이름 글자
import sys, glob, os
from PIL import Image, ImageDraw
d, out = sys.argv[1], sys.argv[2]
fs = sorted(glob.glob(d + '/*.jpg')); os.makedirs(out, exist_ok=True)
for s in range(0, len(fs), 9):
    S = Image.new('RGB', (1920, 1080))
    for k, f in enumerate(fs[s:s + 9]):
        im = Image.open(f).resize((640, 360)); D = ImageDraw.Draw(im)
        D.rectangle((0, 0, 70, 18), fill=(0, 0, 0)); D.text((4, 3), os.path.basename(f)[:-4], fill=(255, 255, 0))
        S.paste(im, ((k % 3) * 640, (k // 3) * 360))
    S.save(f'{out}/sheet{s // 9:02d}.jpg', quality=85)
