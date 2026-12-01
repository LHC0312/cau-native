# 화소 광선 -> 캠퍼스 타일 (원본 파일) 첫 교차: raytile.py x z camy yaw pitch fov W H px py
import sys, math, numpy as np, os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import tiles
x, z, cy, yaw, pitch, fov, W, H, px, py = [float(v) for v in sys.argv[1:11]]
yw, pt = math.radians(yaw), math.radians(pitch)
f = np.array([math.sin(yw) * math.cos(pt), math.sin(pt), -math.cos(yw) * math.cos(pt)]); r = np.array([math.cos(yw), 0, math.sin(yw)]); u = np.cross(r, f)
t = math.tan(math.radians(fov) / 2); sx = (2 * (px + .5) / W - 1) * t * W / H; sy = (1 - 2 * (py + .5) / H) * t
d = f + r * sx + u * sy; d /= np.linalg.norm(d); o = np.array([x, cy, z])
best = (1e9, None)
for cls, mat, T in tiles.load((x - 60, z - 60, x + 60, z + 60)):
    a, b, c = T[:, 0], T[:, 1], T[:, 2]; e1, e2 = b - a, c - a
    p = np.cross(d, e2); det = (e1 * p).sum(1); ok = np.abs(det) > 1e-9
    inv = np.where(ok, 1 / np.where(ok, det, 1), 0); s = o - a; uu = (s * p).sum(1) * inv
    q = np.cross(s, e1); vv = (q @ d) * inv; tt = (q * e2).sum(1) * inv
    m = ok & (uu >= 0) & (vv >= 0) & (uu + vv <= 1) & (tt > 0.01)
    if m.any():
        k = np.argmin(np.where(m, tt, 1e9))
        if tt[k] < best[0]: best = (tt[k], (cls, mat, T[k].round(2).tolist()))
        for kk in np.where(m)[0][:3]: print("  hit", round(float(tt[kk]),2), cls, mat)
print(round(best[0], 2), (o + d * best[0]).round(2), best[1])
