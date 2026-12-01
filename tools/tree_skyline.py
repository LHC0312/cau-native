# 사진 식생 윗선으로 나무 키 위 한계 재기 (VR 파노 한 장 = 그 자리 주 사진).
#  파노를 방위 0~360, 고도 -10~50 으로 펴고 (0.1 도/px), 방위 칸마다 식생 화소 (초록 / 노랑) 맨 위 고도를 잼.
#  그 위가 하늘이면 (건물 / 전선 등 가림 없음) 그 방위의 나무 꼭대기는 그 고도 + 여유 1 도를 넘을 수 없음 (넘으면 하늘에 잎이 보였어야 함).
#  넘는 나무는 키를 (고도 + 0.5 도) 로 줄인 고침을 data/tree_fix.json 꼴로 냄 (--write 면 파일에 더함).
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/tree_skyline.py pano11838 --r 45 [--write] [--out 그림.jpg]
import os, sys, json, math, argparse
import numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'
sys.path.insert(0, CG + '/3D-Dev-wt/gfx/tools/check/vrtour'); import vrlib
ap = argparse.ArgumentParser(); ap.add_argument('name'); ap.add_argument('--r', type=float, default=45); ap.add_argument('--write', action='store_true'); ap.add_argument('--out')
ap.add_argument('--margin', type=float, default=1.0)
a = ap.parse_args()
P = {}
for f in (CG + '/recon/atl/b310_surround/vr_poses.json', CG + '/recon/atl/pano_poses/poses.json'):
    if os.path.exists(f): P.update(json.load(open(f)))
p = dict(P[a.name]); C = np.array(p['C'], float)
FX = json.load(open(NAT + '/data/pose_fix.json')).get(a.name, {})
p['A0'] += FX.get('dA0', 0.0)
if 'C' in FX: C = np.array(FX['C'], float)
if 'eye' in FX and FX.get('ground') is not None: C[1] = FX['ground'] + FX['eye']
p['tx'] = FX.get('tx', p.get('tx', 0)); p['ty'] = FX.get('ty', p.get('ty', 0))   # 기울기 보정
Rm = vrlib.rot_local_to_world(p['A0'], p.get('tx', 0), p.get('ty', 0))
pano = vrlib.Pano(CG + '/recon/vr_raw/' + a.name)
res = 0.1; EL1, EL0 = 50.0, -10.0
img = pano.equirect(Rm, 0, 360, EL0, EL1, res).astype(np.float32)
B, G, R = img[..., 0], img[..., 1], img[..., 2]
veg = (G > B * 1.3) & (R < G * 1.3) & (G > 25)
sky = (B > R * 1.05) & (B >= G * 0.95) & (B > 120)
veg = cv2.morphologyEx(veg.astype(np.uint8), cv2.MORPH_OPEN, np.ones((3, 3), np.uint8)) > 0
H, W = veg.shape
el_of = lambda row: EL1 - (row + 0.5) * res
top = np.full(W, np.nan); valid = np.zeros(W, bool)
for c in range(W):
    rows = np.nonzero(veg[:, c])[0]
    if rows.size == 0: continue
    r0 = rows.min(); top[c] = el_of(r0)
    above = sky[max(0, r0 - int(4 / res)):r0, c]   # 위 4 도
    valid[c] = above.size > 0 and above.mean() > 0.85
J = json.load(open(NAT + '/data/trees.json'))
fixes = []
for t in J['trees']:
    d = math.hypot(t['x'] - C[0], t['z'] - C[2])
    if d > a.r or d < 3: continue
    az = math.degrees(math.atan2(t['x'] - C[0], -(t['z'] - C[2]))) % 360
    span = math.degrees(math.atan2(max(0.5, t.get('cr', 2) * 0.6), d))
    cols = [int(((az + k) % 360) / res) for k in np.arange(-span, span + 1e-6, res)]
    tv = top[cols]; vv = valid[cols]
    if not vv.any() or np.isnan(tv[vv]).all(): continue
    sk = np.nanmax(tv[vv])
    el_t = math.degrees(math.atan2(t['top'] - C[1], d))
    if el_t > sk + a.margin:
        new_top = C[1] + d * math.tan(math.radians(sk + 0.5))
        h = max(2.0, new_top - t['y0'])
        fixes.append({'x': round(t['x'], 2), 'z': round(t['z'], 2), 'h': round(h, 2), 'src': f'{a.name} 식생 윗선 (tools/tree_skyline.py): 방위 {az:.1f}, 거리 {d:.1f} m, 꼭대기 고도 {el_t:.1f} > 사진 식생 윗선 {sk:.1f} 도 -> 키 {t["top"] - t["y0"]:.1f} -> {h:.1f} (옛 근거: {t.get("src", "")[:40]})'})
print(len(fixes), '그루 줄임')
for f in fixes: print(' ', f['x'], f['z'], f['h'], f['src'][:120])
if a.out:
    vis = img.astype(np.uint8).copy()
    for c in range(W):
        if not np.isnan(top[c]): vis[int((EL1 - top[c]) / res), c] = (0, 0, 255) if valid[c] else (0, 255, 255)
    cv2.imwrite(a.out, vis)
if a.write and fixes:
    p2 = NAT + '/data/tree_fix.json'; T = json.load(open(p2))
    # 같은 나무 고침이 있으면 키만 더 작은 값으로 합침 (수종 / 자리 고침은 그대로), 없으면 더함
    for f in fixes:
        old = [e for e in T['fix'] if not e.get('add') and abs(e.get('x', 1e9) - f['x']) < 0.6 and abs(e.get('z', 1e9) - f['z']) < 0.6]
        if old:
            e = old[0]
            if f['h'] < e.get('h', 1e9): e['h'] = f['h']; e['src'] = e.get('src', '') + ' / ' + f['src']
        else: T['fix'].append(f)
    json.dump(T, open(p2, 'w'), ensure_ascii=False, indent=1); print('써넣음', p2)
