# 타일 윗면 구멍 찾기: 상자 안 0.5 m 칸에 타일 윗면 (기울기 60 도 안) 이 없고 둘레 3 m 안 타일 윗면이 옛 땅보다 0.6 m 넘게 높은 칸 = 구덩이로 보일 자리
# holes.py x0 z0 x1 z1 [g.bin]
import sys, os, json, numpy as np; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import tiles
x0, z0, x1, z1 = [float(v) for v in sys.argv[1:5]]
L = json.load(open('/Users/haechan/Downloads/CG/3D-Dev-wt/lite/assets/lite/lite.json'))['height']
if len(sys.argv) > 5: g = np.fromfile(sys.argv[5], np.float32).reshape(L['nz'], L['nx'])
else:
    raw = np.fromfile('/Users/haechan/Downloads/CG/3D-Dev-wt/lite/assets/lite/height_demraw.bin', np.uint16).reshape(L['nz'], L['nx']); g = (raw.astype(float) + L['base_cm']) / 100
d = 0.5; nx, nz = int((x1 - x0) / d), int((z1 - z0) / d)
top = np.full((nz, nx), np.nan)
for cls, mat, T in tiles.load((x0, z0, x1, z1)):
    for a, b, c in T:
        n = np.cross(b - a, c - a); ln = np.linalg.norm(n)
        if ln < 1e-9 or abs(n[1]) / ln < 0.5: continue
        det = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
        i0 = max(0, int((min(a[0], b[0], c[0]) - x0) / d)); i1 = min(nx - 1, int((max(a[0], b[0], c[0]) - x0) / d))
        j0 = max(0, int((min(a[2], b[2], c[2]) - z0) / d)); j1 = min(nz - 1, int((max(a[2], b[2], c[2]) - z0) / d))
        for j in range(j0, j1 + 1):
            pz = z0 + (j + .5) * d
            for i in range(i0, i1 + 1):
                px = x0 + (i + .5) * d
                w0 = ((b[2] - c[2]) * (px - c[0]) + (c[0] - b[0]) * (pz - c[2])) / det; w1 = ((c[2] - a[2]) * (px - c[0]) + (a[0] - c[0]) * (pz - c[2])) / det; w2 = 1 - w0 - w1
                if min(w0, w1, w2) < -1e-3: continue
                y = w0 * a[1] + w1 * b[1] + w2 * c[1]
                if np.isnan(top[j, i]) or y > top[j, i]: top[j, i] = y
def G(x, z): return g[int(round((z - L['z0']) / L['d'])), int(round((x - L['x0']) / L['d']))]
out = []
for j in range(nz):
    for i in range(nx):
        if not np.isnan(top[j, i]): continue
        px, pz = x0 + (i + .5) * d, z0 + (j + .5) * d
        nb = top[max(0, j - 6):j + 7, max(0, i - 6):i + 7]
        if np.all(np.isnan(nb)): continue
        hi = np.nanmax(nb); gy = G(px, pz)
        if hi - gy > 0.6: out.append((px, pz, gy, hi))
print(len(out), 'cells')
o = np.array(out)
if len(o):
    import collections
    cl = collections.Counter((int(x // 4) * 4, int(z // 4) * 4) for x, z, _, _ in o)
    for k, v in sorted(cl.items(), key=lambda t: -t[1])[:15]:
        m = (o[:, 0] // 4 * 4 == k[0]) & (o[:, 1] // 4 * 4 == k[1])
        print(k, v, 'ground %.1f tile-top %.1f' % (o[m, 2].mean(), o[m, 3].mean()))
