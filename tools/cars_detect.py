# 주차된 차 찾기: S-Map 2025 드론 정사 (0.25 m) 의 주차 / 차도 가장자리 칸에서 둘레 바닥과 다른 색의 직사각 덩이 (차 지붕) 를 찾아 data/cars.json
#  조건: lite seg 분류가 주차 (4) 또는 차도 (1) 이고 그 칸에서 6 m 안에 주차 칸이 있는 곳 (달리는 차는 정사에 흐르게 찍혀 대개 빠짐)
#  덩이 = |화소 - 5 m 가운데값| 이 문턱 넘음 -> 열고 닫기 -> 넓이 5~14 m², 긴 변 3.4~5.6, 짧은 변 1.5~2.3 (최소 넓이 사각형)
#  색 = 덩이 안 가운데 60 % 화소 중앙값 (지붕 = 차 색), 자리 / 방향 / 크기 = 사각형 (잼), 차종 = 길이로 (4.2 아래 소형, 4.9 넘으면 SUV / 대형, 가정)
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/cars_detect.py [--viz 그림]
import os, sys, json, math, argparse, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'; L = CG + '/3D-Dev-wt/lite/assets/lite/'
ap = argparse.ArgumentParser(); ap.add_argument('--viz'); ap.add_argument('--thr', type=float, default=24); a = ap.parse_args()
sm = cv2.imread(L + 'smap.jpg'); seg = cv2.imread(L + 'seg.png')[:, :, ::-1]
cls = {tuple(c['rgb']): c['id'] for c in json.load(open(L + 'lite.json'))['classes']}
lab = np.zeros(seg.shape[:2], np.uint8)
for rgb, i in cls.items(): lab[(seg == rgb).all(-1)] = i
park = (lab == 4).astype(np.uint8)
near = cv2.dilate(park, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (49, 49))) > 0   # 6 m
zone = (lab == 4) | ((lab == 1) & near)
zone = cv2.morphologyEx(zone.astype(np.uint8), cv2.MORPH_CLOSE, np.ones((9, 9), np.uint8)) > 0
f = sm.astype(np.float32)
med = np.stack([cv2.medianBlur(sm[..., k], 21) for k in range(3)], -1).astype(np.float32)   # 5 m
diff = np.linalg.norm(f - med, axis=-1)
m = ((diff > a.thr) & zone).astype(np.uint8)
m = cv2.morphologyEx(m, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))
n, labm, st, cen = cv2.connectedComponentsWithStats(m)
cars = []
def lin(c): c = c / 255; return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
H_, W_ = m.shape
for k in range(1, n):
    area = st[k, 4] * 0.0625
    if area < 4.0 or area > 600: continue
    ys, xs = np.nonzero(labm == k)
    (cx, cy), (w, h), ang = cv2.minAreaRect(np.stack([xs, ys], 1).astype(np.float32))
    if w < h: w, h = h, w; ang += 90
    Lb, Wb = w * 0.25, h * 0.25                      # 긴 변 / 짧은 변 (m)
    ua = np.array([math.cos(math.radians(ang)), math.sin(math.radians(ang))])   # 긴 변 방향 (그림 = 맵 xz)
    if 3.4 <= Wb <= 5.8 and Lb >= 1.6:               # 수직 주차 줄: 차 길이 = 짧은 변, 줄 따라 2.45 m 마다
        kk, step, clen, cwid, cyaw = max(1, round(Lb / 2.45)), Lb / max(1, round(Lb / 2.45)), Wb, 1.85, ang + 90
    elif 1.4 <= Wb <= 2.5 and Lb >= 3.4:            # 평행 주차 / 낱 차: 차 길이 = 긴 변 방향, 5.0 m 마다
        kk = max(1, round(Lb / 5.0)); step = Lb / kk; clen, cwid, cyaw = min(5.2, step * 0.95), Wb, ang
    else: continue
    rel = np.stack([xs - cx, ys - cy], 1) * 0.25; t = rel @ ua
    for q in range(kk):
        t0 = -Lb / 2 + q * step; sel = (t >= t0) & (t < t0 + step)
        if sel.sum() * 0.0625 < 0.35 * step * (clen if clen > 2.6 else Wb): continue   # 빈 칸
        tc = t0 + step / 2; c_ = np.array([cx, cy]) * 0.25 + ua * tc
        pix = f[ys[sel], xs[sel]]; core = pix[np.argsort(np.linalg.norm(pix - np.median(pix, 0), axis=1))[: max(3, int(len(pix) * 0.6))]]
        bgr = np.median(core, 0)
        cars.append({'x': round(float(-560 + c_[0] + 0.125), 2), 'z': round(float(-230 + c_[1] + 0.125), 2), 'yaw': round(float(math.radians(cyaw)), 4), 'len': round(float(min(5.2, max(3.8, clen))), 2), 'wid': round(float(min(2.0, max(1.7, cwid))), 2),
                     'col': [round(float(lin(bgr[2])), 4), round(float(lin(bgr[1])), 4), round(float(lin(bgr[0])), 4)]})
# 정밀 모형 난간 / 쇠 (metal, railfill, frame, lowframe) 세운 면 2.8 m 안 차는 뺌 (차 반 길이 + 그늘): 난간 그늘 띠가 차로 잡혔음 (pano11757 짝 r35, 310 옥상 주차장 가장자리)
import base64
R = json.load(open(CG + '/sites/310/live/site/v2/render.json')); raw = np.frombuffer(base64.b64decode(open(CG + '/sites/310/live/site/v2/render_bin.txt').read().strip()), np.float32).reshape(-1, 3)
rail = []
for g in R['groups']:
    if g['mat'] not in ('metal', 'railfill', 'frame', 'lowframe', 'b204rail', 'b208fence', 'b208steel'): continue
    T = raw[g['off'] // 3: g['off'] // 3 + g['n'] // 3 // 3 * 3].reshape(-1, 3, 3)
    nrm = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0]); vert = np.abs(nrm[:, 1]) < 0.3 * (np.linalg.norm(nrm, axis=1) + 1e-9)
    low = T[:, :, 1].min(1) < 60
    Tv = T[vert & low]
    for u_ in np.linspace(0, 1, 9):   # 긴 삼각형이라 꼭짓점만으로는 성김 -> 무게 중심 격자로 촘촘히
        for v_ in np.linspace(0, 1 - u_, max(1, int(9 * (1 - u_)))):
            rail.append((Tv[:, 0] * (1 - u_ - v_) + Tv[:, 1] * u_ + Tv[:, 2] * v_)[:, [0, 2]])
rail = np.concatenate(rail) if rail else np.zeros((0, 2))
from scipy.spatial import cKDTree
rt = cKDTree(rail) if len(rail) else None
n0 = len(cars)
if rt is not None: cars = [c for c in cars if rt.query([c['x'], c['z']])[0] > 2.8]
print('난간 옆 뺀 차', n0 - len(cars))
json.dump({'note': 'tools/cars_detect.py: S-Map 2025 정사 (0.25 m) 주차 칸의 차 지붕 덩이. 자리 / 방향 / 크기 / 지붕 색 잼 (정사), 차종 / 높이는 엔진 가정. 색은 정사 화소 선형 (노출 / 그늘 섞임, 어림)', 'cars': cars}, open(NAT + '/data/cars.json', 'w'), ensure_ascii=False, indent=0)
print('차', len(cars))
if a.viz:
    v = sm.copy()
    for c in cars:
        i, j = (c['x'] + 560) / 0.25, (c['z'] + 230) / 0.25
        box = cv2.boxPoints(((i, j), (c['len'] / 0.25, c['wid'] / 0.25), math.degrees(c['yaw']))).astype(np.int32)
        cv2.polylines(v, [box], True, (0, 0, 255), 2)
    cx, cz = -95, 215; i0, j0 = int((cx - 40 + 560) / 0.25), int((cz - 40 + 230) / 0.25)
    cv2.imwrite(a.viz, cv2.resize(v[j0:j0 + 320, i0:i0 + 320], None, fx=2, fy=2))
