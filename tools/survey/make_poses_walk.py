# 걷는 자리 시점 (11-22, 사용자 "한 시점 한 시점"): 캠퍼스 타일 윗면 재질이 걷는 면 (포장 / 데크 / 계단 아님) 이거나 연못 정원 길 / 데크 다각형 안인 칸만, 간격 step 흔든 격자, 점마다 4 방향
# make_poses_walk.py 접두 간격 x0 x1 z0 z1 [씨앗]
import sys, os, json, numpy as np, cv2
sys.path.insert(0, os.path.dirname(__file__)); import tiles
pre, step, x0, x1, z0, z1 = sys.argv[1], *[float(v) for v in sys.argv[2:7]]
rng = np.random.default_rng(int(sys.argv[7]) if len(sys.argv) > 7 else 1)
WALK = ('paving', 'brick', 'granite_slab', 'deck', 'red_pave', 'plaza', 'stripe', 'paver', 'pave', 'mark_tactile', 'asphalt', 'road', 'conc')
s = 4; W, H = int((x1 - x0) * s), int((z1 - z0) * s)
top = np.full((H, W), -1e9, np.float32); ok = np.zeros((H, W), bool)
for cls, m, T in tiles.load((x0, z0, x1, z1)):
    for tr in T:
        n = np.cross(tr[1] - tr[0], tr[2] - tr[0])
        if abs(n[1]) / (np.linalg.norm(n) + 1e-9) < 0.5: continue
        p = np.array([[(v[0] - x0) * s, (v[2] - z0) * s] for v in tr], np.int32); mm = np.zeros((H, W), np.uint8); cv2.fillPoly(mm, [p], 1)
        y = tr[:, 1].mean(); sel = (mm > 0) & (y >= top); top[sel] = y; ok[sel] = any(k in m for k in WALK)
pg = json.load(open(os.path.expanduser('~/Downloads/CG/native/data/pond_garden.json')))
for poly in [d['poly'] for d in pg.get('decks', [])] + [p['poly'] for p in pg.get('paths', [])]:
    mm = np.zeros((H, W), np.uint8); cv2.fillPoly(mm, [np.array([[(x - x0) * s, (z - z0) * s] for x, z in poly], np.int32)], 1); ok |= mm > 0
# 11-25: 건물 안 빼기 (b310e_walk pe10* / pe20* 가 건물 / 현관 상자 안이었음): lite L0 윤곽 + campus_bldg + 310 정밀 모형 지붕 밑 (점 위 2 m 위에 둘레 층 / 정밀 판) + 310 현관 상자
import glob
bm = np.zeros((H, W), np.uint8)
def fillw(poly): cv2.fillPoly(bm, [np.array([[(x - x0) * s, (z - z0) * s] for x, z in poly], np.int32)], 1)
L = os.path.expanduser('~/Downloads/CG/3D-Dev-wt/lite/assets/lite/layers/')
for f in glob.glob(L + 'b*.json'):
    try: J = json.load(open(f))
    except Exception: continue
    if isinstance(J, dict):
        for so in J.get('solids', []) or []:
            if so.get('layer') == 'L0' and so.get('outline'): fillw(so['outline'])
for k, b in json.load(open(os.path.expanduser('~/Downloads/CG/sites/310/live/site/campus_bldg/outlines.json')))['buildings'].items():
    for so in b.get('solids', []):
        if so.get('outline'): fillw(so['outline'])
ent = os.path.expanduser('~/Downloads/CG/native/data/b310_entrances.json')
if os.path.exists(ent):
    try:
        for e in json.load(open(ent)).get('items', json.load(open(ent)) if isinstance(json.load(open(ent)), list) else []):
            if isinstance(e, dict) and e.get('poly'): fillw(e['poly'])
    except Exception: pass
for g in json.load(open(os.path.expanduser('~/Downloads/CG/sites/310/live/site/surround_layer/mesh.json')))['groups']:   # 둘레 층 유리 상자 (SFM.b5gbox 등)
    if g['mat'] == 'glass' and 'gbox' in g['id']:
        P = np.array(g['pos'], float).reshape(-1, 3)[:, [0, 2]]; h = cv2.convexHull(((P - [x0, z0]) * s).astype(np.float32)).astype(np.int32); cv2.fillPoly(bm, [h], 1)
# 12-02 (B18, z05_walk pm18b / pm23a 가 주차된 차 안): data/cars.json 차 발자국 (길이 / 폭 + 0.5 m) 도 뺌
for c in json.load(open(os.path.expanduser('~/Downloads/CG/native/data/cars.json')))['cars']:
    if not (x0 - 5 < c['x'] < x1 + 5 and z0 - 5 < c['z'] < z1 + 5): continue
    ca, sa = np.cos(c['yaw']), np.sin(c['yaw']); hl, hw = c['len'] / 2 + 0.5, c['wid'] / 2 + 0.5
    cs = [(c['x'] + ca * u - sa * v, c['z'] + sa * u + ca * v) for u, v in ((hl, hw), (-hl, hw), (-hl, -hw), (hl, -hw))]
    fillw(cs)
ok &= bm == 0
ok = cv2.erode(ok.astype(np.uint8), np.ones((5, 5), np.uint8)) > 0   # 가장자리 0.6 m 안 빼기
n = 0
for z in np.arange(z0 + step / 2, z1, step):
    for x in np.arange(x0 + step / 2, x1, step):
        for t in range(25):
            px, pz = x + rng.uniform(-step / 2, step / 2), z + rng.uniform(-step / 2, step / 2)
            i, j = int((px - x0) * s), int((pz - z0) * s)
            if 0 <= i < W and 0 <= j < H and ok[j, i]:
                a0 = rng.uniform(0, 90)
                for k, c in enumerate('abcd'): print(f'{pre}{n:02d}{c} {px:.1f} {pz:.1f} {int(a0 + 90 * k) % 360} 1 62')
                n += 1; break
