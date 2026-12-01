# 점검용 시점 목록: lite seg.png 에서 걸을 수 있는 칸 (차도/보도/건널목/주차) 위 격자 점, 점마다 방위 둘
# 쓰는 법: python -I make_poses.py 간격 x0 x1 z0 z1 > poses.txt
import sys, numpy as np
from PIL import Image
L = '/Users/haechan/Downloads/CG/3D-Dev-wt/lite/assets/lite/seg.png'
step, x0, x1, z0, z1 = [float(v) for v in sys.argv[1:6]]
im = np.asarray(Image.open(L).convert('RGB')).astype(int)
pal = np.array([(128,128,128),(70,70,78),(200,200,190),(245,245,245),(120,140,170),(125,185,70),(40,105,45),(190,120,90)])
def cls(x, z):
    i, j = int((x + 560) / 0.25), int((z + 230) / 0.25)
    if not (0 <= i < im.shape[1] and 0 <= j < im.shape[0]): return 0
    return int(np.abs(pal - im[j, i]).sum(1).argmin())
rng = np.random.default_rng(7)
n = 0
for z in np.arange(z0, z1, step):
    for x in np.arange(x0, x1, step):
        # 칸 안에서 걸을 수 있는 자리 찾기
        for t in range(12):
            px, pz = x + rng.uniform(0, step), z + rng.uniform(0, step)
            if cls(px, pz) in (1, 2, 3, 4): break
        else: continue
        y = rng.uniform(0, 360)
        for k, yy in enumerate((y, y + 180)):
            print(f's{n:03d}{"ab"[k]} {px:.1f} {pz:.1f} {yy % 360:.0f} 2 70')
        n += 1
