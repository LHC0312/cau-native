# 인스턴스 번호 그림 (CAU_DBG=5 / 6, CAU_LIN=1) -> 물체 이름 지도. pick.py instlist id5 id6 이름 [out.png]
import sys, numpy as np
from PIL import Image
inst = []
for ln in open(sys.argv[1]):
    p = ln.split(maxsplit=3); inst.append((int(p[1]), int(p[2]), p[3].strip() if len(p) > 3 else ''))
def name(i):
    for s, n, nm in reversed(inst):
        if i >= s: return nm if i < s + n else f'(인스턴스 {i}, 큰 묶음)'
    return '?'
def dec(path):
    a = np.asarray(Image.open(path).convert('RGB')).astype(float) / 255
    v = np.rint(a * a * 15).astype(int)
    return v[..., 0] | (v[..., 1] << 4) | (v[..., 2] << 8)
nm = sys.argv[4]
lo, hi = dec(f'{sys.argv[2]}/{nm}.png'), dec(f'{sys.argv[3]}/{nm}.png')
ids = lo | (hi << 12)
H, W = ids.shape
if len(sys.argv) > 5:
    for xy in sys.argv[5:]:
        x, y = [int(float(v)) for v in xy.split(',')]
        print(xy, name(int(ids[y, x])))
    sys.exit()
# 아래 반을 4x4 칸으로: 칸마다 가장 많은 물체
for r in range(4):
    row = []
    for c in range(4):
        blk = ids[H // 2 + r * H // 8:H // 2 + (r + 1) * H // 8, c * W // 4:(c + 1) * W // 4].ravel()
        u, k = np.unique(blk, return_counts=True)
        row.append(name(int(u[k.argmax()]))[:28])
    print(' | '.join(f'{x:28s}' for x in row))
