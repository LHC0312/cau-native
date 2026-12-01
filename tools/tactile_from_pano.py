# 점자 블록 (노란 줄) 을 VR 파노에서 재기: 파노를 땅 높이 평면에 편 정사 (0.05 m/px) 의 노랑 마스크 덩이 -> 직선 맞춤 -> data/ground_marks.json 에 더함
#  땅 높이 = 캠퍼스 타일 윗면 가운데값 (카메라 둘레 반경 2~15 m) 또는 --gy. 길이 1.2 m 넘고 폭 0.2~0.6 m 인 덩이만, 같은 줄 (방향 차 < 8°, 거리 < 0.4 m) 은 합침
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/tactile_from_pano.py pano11742 [--gy 47.2] [--r 18] [--write]
import os, sys, json, math, argparse, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'
sys.path.insert(0, CG + '/3D-Dev-wt/gfx/tools/check/vrtour'); import vrlib
ap = argparse.ArgumentParser(); ap.add_argument('name'); ap.add_argument('--gy', type=float); ap.add_argument('--r', type=float, default=18); ap.add_argument('--write', action='store_true'); ap.add_argument('--viz')
a = ap.parse_args()
P = {}
for f in (CG + '/recon/atl/b310_surround/vr_poses.json', CG + '/recon/atl/pano_poses/poses.json'): P.update(json.load(open(f)))
p = dict(P[a.name]); C = np.array(p['C'], float)
FX = json.load(open(NAT + '/data/pose_fix.json')).get(a.name, {})
p['A0'] += FX.get('dA0', 0.0)
if 'C' in FX: C = np.array(FX['C'], float)
if 'eye' in FX and FX.get('ground') is not None: C[1] = FX['ground'] + FX['eye']
p['tx'] = FX.get('tx', p.get('tx', 0)); p['ty'] = FX.get('ty', p.get('ty', 0))
Rm = vrlib.rot_local_to_world(p['A0'], p['tx'], p['ty']); pano = vrlib.Pano(CG + '/recon/vr_raw/' + a.name)
gy = a.gy if a.gy is not None else C[1] - 1.5
res = 0.05; R = a.r
xs = np.arange(C[0] - R, C[0] + R, res); zs = np.arange(C[2] - R, C[2] + R, res); XX, ZZ = np.meshgrid(xs, zs)
d = np.stack([XX - C[0], np.full_like(XX, gy - C[1]), ZZ - C[2]], -1); d /= np.linalg.norm(d, axis=-1, keepdims=True)
img = pano.sample(d @ Rm)
hsv = cv2.cvtColor(img, cv2.COLOR_BGR2HSV); H_, S_, V_ = [hsv[..., k].astype(int) for k in range(3)]
yel = (H_ >= 15) & (H_ <= 32) & (S_ > 60) & (V_ > 110)
dist = np.hypot(XX - C[0], ZZ - C[2]); yel &= (dist < R - 1) & (dist > 1.2)
yel = cv2.morphologyEx(yel.astype(np.uint8), cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
n, lab, st, cen = cv2.connectedComponentsWithStats(yel)
segs = []
for k in range(1, n):
    if st[k, 4] < 120: continue
    ys, xs_ = np.nonzero(lab == k); pts = np.stack([xs[0] + xs_ * res, zs[0] + ys * res], 1)
    m = pts.mean(0); u, s, vt = np.linalg.svd(pts - m, full_matrices=False); dv = vt[0]
    t = (pts - m) @ dv; w = (pts - m) @ vt[1]
    Lk, Wk = t.max() - t.min(), np.percentile(w, 95) - np.percentile(w, 5)
    if Lk < 1.2 or not (0.18 < Wk < 0.7): continue
    segs.append([m + dv * t.min(), m + dv * t.max(), Wk])
# 같은 줄 합치기
merged = []
for s in segs:
    for mm in merged:
        d0 = mm[1] - mm[0]; d1 = s[1] - s[0]
        ang = abs(math.degrees(math.atan2(d0[0] * d1[1] - d0[1] * d1[0], d0 @ d1))) % 180
        ang = min(ang, 180 - ang)
        nrm = np.array([-d0[1], d0[0]]) / np.linalg.norm(d0)
        if ang < 8 and abs((s[0] - mm[0]) @ nrm) < 0.4 and abs((s[1] - mm[0]) @ nrm) < 0.4:
            dd = d0 / np.linalg.norm(d0); ts = [0, d0 @ dd, (s[0] - mm[0]) @ dd, (s[1] - mm[0]) @ dd]
            o = mm[0].copy(); mm[0] = o + dd * min(ts); mm[1] = o + dd * max(ts); break
    else: merged.append([s[0].copy(), s[1].copy(), s[2]])
print(a.name, '땅', round(gy, 2), '줄', len(merged))
for m in merged: print('  ', m[0].round(2), m[1].round(2), 'len %.1f w %.2f' % (np.linalg.norm(m[1] - m[0]), m[2]))
if a.viz:
    v = img.copy(); v[yel > 0] = (0, 0, 255); cv2.imwrite(a.viz, cv2.resize(v, None, fx=0.5, fy=0.5))
if a.write and merged:
    J = json.load(open(NAT + '/data/ground_marks.json'))
    J['lines'] = [l for l in J['lines'] if a.name not in l.get('src', '') or 'tactile_from_pano' not in l.get('src', '')]
    for m in merged:
        J['lines'].append({"pts": [m[0].round(2).tolist(), m[1].round(2).tolist()], "w": 0.3, "mat": "mark_tactile", "src": f"tools/tactile_from_pano.py {a.name}: 땅 {gy:.2f} 평면 정사 노랑 덩이 직선 (길이 {np.linalg.norm(m[1]-m[0]):.1f} m, 잼 / 높이 평면 가정)"})
    json.dump(J, open(NAT + '/data/ground_marks.json', 'w'), ensure_ascii=False, indent=1); print('써넣음')
