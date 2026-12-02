# 수관 채우기: S-Map 2025 정사 (0.25 m) 에서 숲 수관 화소를 찾아, 기존 나무 자료 (data/trees.json + 잰 추가) 가 덮지 않는 큰 덩이에 넓은잎 나무를 놓음 -> data/trees_extra.json
#  수관 화소 = 초록 (G > R + 6, G > B + 4, G < 150) + 결 (2 m 창 밝기 표준편차 > 7: 인조 잔디 / 칠한 지붕 같은 고른 초록 뺌)
#  뺌: 건물 (lite L0 윤곽 + campus_bldg atl + OSM cau.json), 캠퍼스 땅 타일 잔디 / 포장 칸은 그대로 둠 (타일 재질이 lawn 이어도 나무 밑일 수 있음)
#  자리 = 덩이 안 푸아송 원반 (간격 5.5 m), 수관 반지름 = 가장 가까운 덩이 가장자리 거리 (2.5~5 m), 키 = 가정 (덩이 넓이 따라 8~14 m, 사진 덩이 큰 숲이 높음)
#  Z12 동쪽 비탈: 땅 세션이 잰 수관 26 (recon/atl/ground/campus/z12_east_forest/work/trees/canopy_list.json, 꼭대기 top_site) 을 그대로
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/canopy_fill.py
import os, json, math, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'; L = CG + '/3D-Dev-wt/lite/assets/lite/'
sm = cv2.imread(L + 'smap.jpg'); S = sm.astype(np.int16); B, G, R = S[..., 0], S[..., 1], S[..., 2]
gray = cv2.cvtColor(sm, cv2.COLOR_BGR2GRAY).astype(np.float32)
mu = cv2.blur(gray, (8, 8)); sd = np.sqrt(np.maximum(cv2.blur(gray * gray, (8, 8)) - mu * mu, 0))
can = (G > R + 6) & (G > B + 4) & (G < 150) & (sd > 7)
can = cv2.morphologyEx(can.astype(np.uint8), cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
can = cv2.morphologyEx(can, cv2.MORPH_CLOSE, np.ones((7, 7), np.uint8)) > 0
H, W = can.shape
def px(x, z): return int((x + 560) / 0.25), int((z + 230) / 0.25)
bmask = np.zeros((H, W), np.uint8)
import glob
for f in glob.glob(L + 'layers/b*.json'):
    try: J = json.load(open(f))
    except Exception: continue
    if not isinstance(J, dict): continue
    for s in J.get('solids', []) or []:
        if s.get('layer') == 'L0' and s.get('outline'): cv2.fillPoly(bmask, [np.array([px(*p) for p in s['outline']], np.int32)], 1)
O = json.load(open(CG + '/sites/310/live/site/campus_bldg/outlines.json'))['buildings']
for k, b in O.items():
    for s in b.get('solids', []):
        if s.get('outline'): cv2.fillPoly(bmask, [np.array([px(*p) for p in s['outline']], np.int32)], 1)
bmask_base = bmask.copy()   # lite + campus_bldg 윤곽만 (OSM 빼고): 손 다각형 숲의 ignore_osm 용
OSM = json.load(open(CG + '/3D-Dev-wt/gfx/assets/cau/cau.json'))['buildings']
for b in OSM:
    cv2.fillPoly(bmask, [np.array([px(*p) for p in b['p']], np.int32)], 1)
can &= bmask == 0
# 인조 잔디 운동장 / 코트 뺌: 축구장 (FIELD 선 + 3 m) 과 캠퍼스 타일 turf / court 칸 (선이 결을 만들어 결 거르기를 통과했음, 짝 r32)
f0, f1 = px(-191, 312), px(-145, 384); cv2.rectangle(bmask, f0, f1, 1, -1)
can &= bmask == 0
occ = np.zeros((H, W), np.uint8)
T = json.load(open(NAT + '/data/trees.json'))['trees']
Z12 = json.load(open(CG + '/recon/atl/ground/campus/z12_east_forest/work/trees/canopy_list.json'))['trees']
for t in T:
    if t['top'] - t['y0'] < 2: continue
    cv2.circle(occ, px(t['x'], t['z']), int(max(1.5, t.get('cr', 2)) / 0.25), 1, -1)
for t in Z12: cv2.circle(occ, px(t['x'], t['z']), int(t['r'] / 0.25), 1, -1)
bw = json.load(open(NAT + '/data/bank_wall.json'))['trees']['box']
cv2.rectangle(occ, px(bw[0], bw[1]), px(bw[2], bw[3]), 1, -1)
miss = (can & (occ == 0)).astype(np.uint8)
# 맵 땅 격자 안 (lite height) 만
Lh = json.load(open(L + 'lite.json'))['height']; gx0, gz0, gx1, gz1 = Lh['x0'] + 10, Lh['z0'] + 10, Lh['x0'] + Lh['nx'] - 10, Lh['z0'] + Lh['nz'] - 10
n, lab, st, cen = cv2.connectedComponentsWithStats(miss)
dist = cv2.distanceTransform(miss, cv2.DIST_L2, 5) * 0.25
rng = np.random.default_rng(1118)
out = []
for k in range(1, n):
    area = st[k, 4] * 0.0625
    if area < 120: continue
    ys, xs = np.nonzero(lab == k)
    order = rng.permutation(len(xs))
    placed = []
    hk = float(np.clip(8 + 6 * (area - 120) / 2500, 8, 14))
    for o in order[: min(len(order), 4000)]:
        x = -560 + (xs[o] + 0.5) * 0.25; z = -230 + (ys[o] + 0.5) * 0.25
        if not (gx0 < x < gx1 and gz0 < z < gz1): continue
        if any((x - a) ** 2 + (z - b) ** 2 < 5.5 ** 2 for a, b in placed): continue
        placed.append((x, z))
        cr = float(np.clip(dist[ys[o], xs[o]] + 1.0, 2.5, 5.0))
        h = hk * rng.uniform(0.8, 1.15)
        out.append({'x': round(x, 2), 'z': round(z, 2), 'h': round(h, 1), 'cr': round(cr, 2), 'src': f'canopy_fill: S-Map 2025 수관 덩이 {area:.0f} m2 (자리 잼 = 정사 수관 화소, 키 / 수관은 가정)'})
for t in Z12:
    if t.get('status') != 'main': continue
    out.append({'x': t['x'], 'z': t['z'], 'top': t['top_site'], 'cr': t['r'], 'sp': 'pine' if t.get('leaf') == 'needle' else None,
                'src': f"Z12 동쪽 비탈 숲 {t['id']} (땅 세션 canopy_list.json, 수관 가운데 / 꼭대기 {t['conf']}, 줄기 밑 = 수관 가운데 가정)"})
# 손 다각형 숲 (data/forest_polys.json, 11-19 Z08): 정사에서 그늘로 어두워 위 수관 문턱에 안 걸린 숲. 위 결과를 바꾸지 않게 따로 난수 + 뒤에 덧붙임
if os.path.exists(NAT + '/data/forest_polys.json'):
    rng2 = np.random.default_rng(1119)
    bm2 = cv2.dilate(bmask, np.ones((13, 13), np.uint8))   # 건물 윤곽 + 1.5 m
    for it in json.load(open(NAT + '/data/forest_polys.json'))['items']:
        pm = np.zeros((H, W), np.uint8); cv2.fillPoly(pm, [np.array([px(*p) for p in it['poly']], np.int32)], 1)
        bmi = bm2
        if it.get('ignore_osm'):   # 이 다각형에서는 OSM 윤곽 중 no 가 목록에 든 것은 안 뺌 (예: 310 OSM 대지 윤곽이 x -278 까지 숲 비탈을 덮음, 310 몸은 정밀 모형)
            mk = bmask_base.copy()
            for b in OSM:
                if str(b.get('no', '')) not in it['ignore_osm']: cv2.fillPoly(mk, [np.array([px(*p) for p in b['p']], np.int32)], 1)
            bmi = cv2.dilate(mk, np.ones((13, 13), np.uint8))
        ok = (pm > 0) & (bmi == 0) & (occ == 0)
        ys, xs = np.nonzero(ok); placed = []; sp = it.get('spacing', 5.5); n0 = len(out)
        for o in rng2.permutation(len(xs)):
            x = -560 + (xs[o] + 0.5) * 0.25; z = -230 + (ys[o] + 0.5) * 0.25
            if any((x - a) ** 2 + (z - b) ** 2 < sp ** 2 for a, b in placed): continue
            placed.append((x, z))
            t = {'x': round(x, 2), 'z': round(z, 2), 'h': round(float(rng2.uniform(*it['h'])), 1), 'cr': round(float(rng2.uniform(*it['cr'])), 2), 'src': f"forest_polys {it['tag']}: 자리 = 손 다각형 안 푸아송 (간격 {sp} m), 키 / 수관 / 수종 가정 (이웃 잰 숲 통계)"}
            if rng2.random() < it.get('pine_frac', 0): t['sp'] = 'pine'
            out.append(t)
        print(it['tag'], len(out) - n0)
# 줄 나무 (data/forest_polys.json "rows", 12-02 Z05): 길가 나무 벽처럼 줄로 빽빽이 선 나무. 선 (lines) 을 따라 간격 spacing 마다 한 그루 (흔들기 없음: 좁은 띠라 옆으로 밀면 길 / 골목 위),
#  수관이 겹쳐 이어진 초록 벽. 자리 = 정사 / 드론 띠 가운데 선 (손 점, 어림 1 m), 키 / 수관은 드론 사선 차 어림
if os.path.exists(NAT + '/data/forest_polys.json'):
    rng3 = np.random.default_rng(1202)
    for it in json.load(open(NAT + '/data/forest_polys.json')).get('rows', []):
        n0 = len(out); sp = it['spacing']
        for ln in it['lines']:
            P = np.array(ln, float); seg = np.linalg.norm(np.diff(P, axis=0), axis=1); L = seg.sum(); cum = np.concatenate([[0], np.cumsum(seg)])
            for d in np.arange(sp / 2 if it.get('half_start', True) else 0, L + 1e-6, sp):
                k = min(int(np.searchsorted(cum, d, 'right')) - 1, len(seg) - 1); t = (d - cum[k]) / seg[k]
                x, z = P[k] + (P[k + 1] - P[k]) * t
                out.append({'x': round(float(x), 2), 'z': round(float(z), 2), 'h': round(float(rng3.uniform(*it['h'])), 1), 'cr': round(float(rng3.uniform(*it['cr'])), 2),
                            'src': f"forest_polys rows {it['tag']}: 줄 간격 {sp} m, 선 = 손 점 (어림 1 m), 키 / 수관 가정"})
        print(it['tag'], len(out) - n0)
json.dump({'note': 'tools/canopy_fill.py 가 만듦. Forest.add 가 trees.json 뒤에 더함. h = 땅 위 키 (y0 는 엔진이 땅에서), top = 해발 꼭대기', 'trees': out}, open(NAT + '/data/trees_extra.json', 'w'), ensure_ascii=False, indent=0)
print('수관 화소 m2 %.0f, 빠진 덩이 m2 %.0f, 더한 나무 %d (Z12 %d)' % (can.sum() * 0.0625, miss.sum() * 0.0625, len(out), sum(1 for t in Z12 if t.get('status') == 'main')))
