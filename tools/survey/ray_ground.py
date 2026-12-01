# 파노 원근 그림 화소 -> 땅 (캠퍼스 타일 윗면) 위 맵 자리 (x, z). 11-21 연못 정원 의자 / 표지판 자리 재기용.
#  쓰는 법: ray_ground.py --pose x,y,z --az A --el E --hfov H --w W --h H u,v [u,v ...]  (u, v = 원근 그림 화소, 물체 밑동)
#  땅 = tiles.py 삼각형 윗면 0.1 m 칸 최고 높이 (pair.py 와 같은 카메라 식: 방위 0 = 북 (-z), x 동)
import sys, os, math, argparse, numpy as np, cv2
sys.path.insert(0, os.path.dirname(__file__)); import tiles
ap = argparse.ArgumentParser(); ap.add_argument('--pose'); ap.add_argument('--az', type=float); ap.add_argument('--el', type=float)
ap.add_argument('--hfov', type=float); ap.add_argument('--w', type=int, default=1280); ap.add_argument('--h', type=int, default=720); ap.add_argument('pts', nargs='+')
a = ap.parse_args(); C = np.array([float(v) for v in a.pose.split(',')])
R = 30; x0, z0 = C[0] - R, C[2] - R; s = 10
H = np.full((2 * R * s, 2 * R * s), -1e9, np.float32)
for cls, m, T in tiles.load((x0, z0, x0 + 2 * R, z0 + 2 * R)):
    for tr in T:
        p = np.array([[(v[0] - x0) * s, (v[2] - z0) * s] for v in tr], np.int32); y = float(tr[:, 1].max())
        m_ = np.zeros_like(H, np.uint8); cv2.fillPoly(m_, [p], 1); H[m_ > 0] = np.maximum(H[m_ > 0], y)
A, E = math.radians(a.az), math.radians(a.el); f = a.w / 2 / math.tan(math.radians(a.hfov) / 2)
F = np.array([math.sin(A) * math.cos(E), math.sin(E), -math.cos(A) * math.cos(E)]); Rt = np.array([math.cos(A), 0, math.sin(A)]); U = np.cross(Rt, F)
for q in a.pts:
    u, v = [float(t) for t in q.split(',')]
    d = F + (u - a.w / 2) / f * Rt - (v - a.h / 2) / f * U; d /= np.linalg.norm(d)
    t = 0.2; hit = None
    while t < 2 * R - 1:
        P = C + d * t; i, j = int((P[0] - x0) * s), int((P[2] - z0) * s)
        if 0 <= i < H.shape[1] and 0 <= j < H.shape[0] and P[1] <= H[j, i]: hit = P; break
        t += 0.02
    az = (math.degrees(math.atan2(d[0], -d[2])) + 360) % 360
    print(q, 'az %.1f' % az, 'hit' if hit is not None else 'miss', None if hit is None else 'x %.2f z %.2f y %.2f dist %.1f' % (hit[0], hit[2], hit[1], t))
