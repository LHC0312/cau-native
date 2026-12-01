# 캠퍼스 타일 마스크 (sites/310 live site/campus/mask.png, 0.25 m, 255 = 타일이 덮음) 안 걷는 칸 (seg 차도/보도/건널목/주차/잔디) 격자 시점, 점마다 4 방향
# make_poses_campus.py 접두 간격 x0 x1 z0 z1 [씨앗]
import sys, os, json, numpy as np
from PIL import Image
pre, step, x0, x1, z0, z1 = sys.argv[1], *[float(v) for v in sys.argv[2:7]]
seed = int(sys.argv[7]) if len(sys.argv) > 7 else 1
J = json.load(open('/Users/haechan/Downloads/CG/sites/310/live/site/campus/index.json'))['mask']
mk = np.asarray(Image.open('/Users/haechan/Downloads/CG/sites/310/live/site/campus/' + J['file']).convert('L'))
bx, res = J['box'], J['res']
im = np.asarray(Image.open('/Users/haechan/Downloads/CG/3D-Dev-wt/lite/assets/lite/seg.png').convert('RGB')).astype(int)
pal = np.array([(128,128,128),(70,70,78),(200,200,190),(245,245,245),(120,140,170),(125,185,70),(40,105,45),(190,120,90)])
def cls(x, z):
    i, j = int((x + 560) / 0.25), int((z + 230) / 0.25); return int(np.abs(pal - im[j, i]).sum(1).argmin())
def inmask(x, z):
    i, j = int((x - bx[0]) / res), int((z - bx[1]) / res)
    return 0 <= i < mk.shape[1] and 0 <= j < mk.shape[0] and mk[j, i] > 127
rng = np.random.default_rng(seed); n = 0
for z in np.arange(z0, z1, step):
    for x in np.arange(x0, x1, step):
        for t in range(15):
            px, pz = x + rng.uniform(0, step), z + rng.uniform(0, step)
            if (os.environ.get("NOMASK") or inmask(px, pz)) and cls(px, pz) in (1, 2, 3, 4, 5): break
        else: continue
        y = rng.uniform(0, 90)
        for k in range(4): print(f'{pre}{n:02d}{"abcd"[k]} {px:.1f} {pz:.1f} {(y + 90 * k) % 360:.0f} 1 62')
        n += 1
