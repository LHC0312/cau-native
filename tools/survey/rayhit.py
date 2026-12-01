# 시점 화소 -> 옛 땅 (덤프) 과 만나는 점. rayhit.py g.bin x z eye yaw pitch fov W H px py
import sys, json, math, numpy as np
L = json.load(open('/Users/haechan/Downloads/CG/3D-Dev-wt/lite/assets/lite/lite.json'))['height']
g = np.fromfile(sys.argv[1], np.float32).reshape(L['nz'], L['nx'])
x, z, eye, yaw, pitch, fov, W, H, px, py = [float(v) for v in sys.argv[2:12]]
def G(x, z):
    fi, fj = (x - L['x0']) / L['d'], (z - L['z0']) / L['d']; i, j = int(fi), int(fj); u, v = fi - i, fj - j
    return (g[j, i] * (1 - u) + g[j, i + 1] * u) * (1 - v) + (g[j + 1, i] * (1 - u) + g[j + 1, i + 1] * u) * v
yw, pt = math.radians(yaw), math.radians(pitch)
f = np.array([math.sin(yw) * math.cos(pt), math.sin(pt), -math.cos(yw) * math.cos(pt)]); r = np.array([math.cos(yw), 0, math.sin(yw)]); u = np.cross(r, f)
t = math.tan(math.radians(fov) / 2); sx = (2 * (px + .5) / W - 1) * t * W / H; sy = (1 - 2 * (py + .5) / H) * t
d = f + r * sx + u * sy; d /= np.linalg.norm(d)
o = np.array([x, eye, z])
for s in np.arange(0.2, 200, 0.05):
    p = o + d * s
    if p[1] < G(p[0], p[2]): print('hit', np.round(p, 2), 'dist %.1f' % s); break
