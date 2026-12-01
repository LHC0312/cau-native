# 차도 면 한 장으로 다시 짓기 (11-24, 사용자: "덮어씌운다고 해결되는게 아니잖아", "애초에 원이여야지", "경계 확실하고 주변요소와 이어지게")
#  둘레 층 GP.road.xodr (차로마다 따로 근사한 libOpenDRIVE 띠 + 갈림 안 메움 조각) 는 이웃 띠 경계가 다른 점이라 굽은 곳 바늘 틈, 갈림 안은 두 겹 / 접힘.
#  -> 차도 발자국 (그 삼각형 합집합, 1~3 cm 틈은 닫음) 에서 캠퍼스 타일 (차도 아닌 면) 과 사진 주차장 판 (VR.lot*) 을 빼고,
#     1 m 격자로 나눈 조각마다 제약 들로네 삼각분할 -> 조각끼리 같은 꼭짓점을 나눠 쓰는 빈틈 없는 한 장. 높이 = 그 자리 차도 윗면 (겹치면 위 겹)
#     차도 끝은 타일 경계 / 원래 차로 경계 (호를 eps 0.05 로 근사한 선) 를 그대로 따름
#  출력 data/road_surface.json {tris: [x,y,z]*3 ...}. Surround.swift 가 GP.road.xodr 대신 씀
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/road_surface.py
import os, sys, json, numpy as np, shapely
from shapely.geometry import Polygon, box
from shapely.ops import unary_union
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'
sys.path.insert(0, NAT + '/tools/survey'); import tiles
m = json.load(open(CG + '/sites/310/live/site/surround_layer/mesh.json'))
R = np.array([g for g in m['groups'] if g['id'] == 'GP.road.xodr'][0]['pos'], float).reshape(-1, 3, 3)
_n = np.cross(R[:, 1] - R[:, 0], R[:, 2] - R[:, 0]); _l = np.linalg.norm(_n, axis=1)
R = R[(_l > 1e-9) & (np.abs(_n[:, 1]) > 0.94 * np.maximum(_l, 1e-12))]   # 가파른 조각 (둑 / 옆면 쪽으로 기운 띠, 20 도 넘게) 은 차도 면이 아님: 높이 칸에서 둑을 타고 오르는 회색 세모가 됐음
lots = [np.array(g['pos'], float).reshape(-1, 3, 3) for g in m['groups'] if g['id'].startswith('VR.lot') and g['mat'] == 'asphalt']
def polys(T):
    P = shapely.polygons(T[:, :, [0, 2]]); return P[shapely.area(P) > 1e-6]
road = shapely.union_all(polys(R)).buffer(0.03, join_style='mitre').buffer(-0.03, join_style='mitre')
print('차도 발자국', round(road.area), 'm2')
# 캠퍼스 타일 중 차도 아닌 윗면 (Surround.load 의 dropRoad 와 같은 판단: 재질 이름에 asphalt / road / mark / drive 없음, 높이 0.6 m 안)
x0, z0, x1, z1 = road.union(shapely.union_all([Polygon(q['poly']) for q in json.load(open(NAT + '/data/ground_marks.json'))['patches'] if q.get('into_road')])).union(shapely.union_all([shapely.union_all(polys(L)) for L in lots])).bounds
T = [(mt, tr) for cls, mt, tr in tiles.load((x0, z0, x1, z1))]
keep = []
for mt, tr in T:
    if any(k in mt for k in ('asphalt', 'road', 'mark', 'drive')): continue
    n = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0]); fl = np.abs(n[:, 1]) > 0.5 * np.linalg.norm(n, axis=1)
    if fl.any(): keep.append(tr[fl])
TT = np.concatenate(keep)
# 차도 높이와 0.6 m 안인 타일만 (다리 밑 / 위 다른 층은 남김): 타일 무게중심에서 차도 높이
from scipy.spatial import cKDTree
Rc = R.mean(1); kd = cKDTree(Rc[:, [0, 2]])
d, ii = kd.query(TT.mean(1)[:, [0, 2]])
near = (d < 3) & (TT.mean(1)[:, 1] - Rc[ii, 1] > -0.6)   # 차도보다 높거나 비슷한 타일 (둑 / 광장) 은 모두 뺌 (그 밑 차도는 안 보이고, 남기면 옆 무른 땅 올리기가 둑 발치를 끌어올렸음). 0.6 m 넘게 낮은 타일 (다리 밑) 은 둠
tileU = shapely.union_all(polys(TT[near])).buffer(0.02, join_style='mitre').buffer(-0.02, join_style='mitre')
lotU = shapely.union_all([shapely.union_all(polys(L)) for L in lots]) if lots else Polygon()
# 차도 끝과 옆 타일 (보도 / 화단 / 판석) 사이 1 m 안 빈 틈은 차도가 채움 -> 차도 끝 = 이웃 타일 경계 (이음 선 하나)
F = road.union(tileU).buffer(0.5, join_style='mitre').buffer(-0.5, join_style='mitre').difference(tileU).intersection(road.buffer(1.0))
for ex in json.load(open(NAT + '/data/road_extend.json'))['items']:   # 사진 근거로 차도 끝을 옆 타일 (연석) 까지
    bx = box(*ex['box']); r_ = ex['r']
    F = F.union(road.union(tileU).buffer(r_, join_style='mitre').buffer(-r_, join_style='mitre').difference(tileU).intersection(bx))
# 사진에서 잰 찻길 판 (ground_marks patches mat asphalt, into_road) 도 같은 한 장에 (높이는 그 판 y 우선): 따로 그리면 차도 끝과 판 사이 단 / 겹
GMp = [q for q in json.load(open(NAT + '/data/ground_marks.json'))['patches'] if q.get('into_road')]
for q in GMp: F = F.union(Polygon(q['poly']))
F = F.union(lotU).buffer(0.15, join_style='mitre').buffer(-0.15, join_style='mitre').difference(tileU)   # 주차장 판과 차도 사이 가는 틈 (따로 잰 두 면) 도 닫음 # 사진에서 잰 주차장 판 (VR.lot*) 도 같은 한 장에 (높이는 주차장 판이 우선) -> 차도와 주차장 사이 이음 줄 없음
# 고원식 건널목 등 차도 위 물체 판 (GP.xodr.obj.*) 자리는 비움 (그 판이 차도에 구멍을 내고 채움)
objs = [np.array(g['pos'], float).reshape(-1, 3, 3) for g in m['groups'] if g['id'].startswith('GP.xodr.obj')]
# 단, 엔진이 지우는 물체 판 (땅 판 cut_tiles 안 48.5 밑) 자리는 비우지 않음: 비우면 구멍 (11-24 b310_roofpark az240 / az300 검은 네모)
_cut = shapely.union_all([Polygon(q['poly']) for q in json.load(open(NAT + '/data/ground_marks.json'))['patches'] if q.get('cut_tiles')])   # road_y surface 판 안 고원식 건널목도 구멍 없이 (엔진이 표시를 차도에 덮음)
if objs:
    OB = shapely.union_all([shapely.union_all(polys(o)) for o in objs]).difference(_cut.buffer(0.05))
    F = F.difference(OB)
F = F.buffer(-0.04, join_style='mitre').buffer(0.04, join_style='mitre')   # 4 cm 보다 가는 조각 / 바늘 뺌
F = shapely.simplify(F, 0.005)
print('다시 짓는 차도 면', round(F.area), 'm2 (뺀 타일', round(road.area - road.difference(tileU).area), ', 주차장', round(road.difference(tileU).area - road.difference(tileU).difference(lotU).area), ')')
# 높이: 0.25 m 칸 차도 윗면 가장 높은 값 (겹친 두 겹은 위 겹) -> 꼭짓점은 그 칸들 쌍선형
rd = 0.25
gx0, gz0 = np.floor(x0) - 3, np.floor(z0) - 3; nx, nz = int((x1 + 3 - gx0) / rd) + 3, int((z1 + 3 - gz0) / rd) + 3
H = np.full((nz, nx), np.nan)
for t in R:
    a, b, c = t; det = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
    if abs(det) < 1e-9: continue
    i0, i1 = int((t[:, 0].min() - gx0) / rd), int((t[:, 0].max() - gx0) / rd); j0, j1 = int((t[:, 2].min() - gz0) / rd), int((t[:, 2].max() - gz0) / rd)
    I, J = np.meshgrid(np.arange(i0, i1 + 1), np.arange(j0, j1 + 1)); px = gx0 + (I + .5) * rd; pz = gz0 + (J + .5) * rd
    w0 = ((b[2] - c[2]) * (px - c[0]) + (c[0] - b[0]) * (pz - c[2])) / det; w1 = ((c[2] - a[2]) * (px - c[0]) + (a[0] - c[0]) * (pz - c[2])) / det; w2 = 1 - w0 - w1
    ok = (w0 > -0.05) & (w1 > -0.05) & (w2 > -0.05)
    y = w0 * a[1] + w1 * b[1] + w2 * c[1]
    cur = H[J[ok], I[ok]]; H[J[ok], I[ok]] = np.where(np.isnan(cur) | (y[ok] > cur), y[ok], cur)
# 주차장 판 높이가 우선 (사진에서 잰 면)
for L in lots:
    for t in L:
        a, b, c = t; det = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
        if abs(det) < 1e-9: continue
        i0, i1 = int((t[:, 0].min() - gx0) / rd), int((t[:, 0].max() - gx0) / rd); j0, j1 = int((t[:, 2].min() - gz0) / rd), int((t[:, 2].max() - gz0) / rd)
        I, J = np.meshgrid(np.arange(i0, i1 + 1), np.arange(j0, j1 + 1)); px = gx0 + (I + .5) * rd; pz = gz0 + (J + .5) * rd
        w0 = ((b[2] - c[2]) * (px - c[0]) + (c[0] - b[0]) * (pz - c[2])) / det; w1 = ((c[2] - a[2]) * (px - c[0]) + (a[0] - c[0]) * (pz - c[2])) / det; w2 = 1 - w0 - w1
        ok = (w0 > -0.02) & (w1 > -0.02) & (w2 > -0.02)
        H[J[ok], I[ok]] = (w0 * a[1] + w1 * b[1] + w2 * c[1])[ok]
for q in GMp:   # 찻길 판 높이 우선 (0.25 m 칸 가운데가 다각형 안)
    pq = Polygon(q['poly']); bx0, bz0, bx1, bz1 = pq.bounds
    I, J = np.meshgrid(np.arange(int((bx0 - gx0) / rd), int((bx1 - gx0) / rd) + 1), np.arange(int((bz0 - gz0) / rd), int((bz1 - gz0) / rd) + 1))
    inside = shapely.contains_xy(pq, gx0 + (I + .5) * rd, gz0 + (J + .5) * rd)
    if q.get('road_y') == 'surface':   # 11-25: 판은 발자국만, 높이는 차도 (xodr) 기울기 그대로 (판 y 로 평평하게 하면 판 끝에 단). 차도 없는 칸은 판 안 차도 칸의 평면 맞춤
        Ji, Ii = J[inside], I[inside]; hv = H[Ji, Ii]; ok = ~np.isnan(hv)
        A_ = np.c_[gx0 + (Ii[ok] + .5) * rd, gz0 + (Ji[ok] + .5) * rd, np.ones(ok.sum())]; cf = np.linalg.lstsq(A_, hv[ok], rcond=None)[0]
        H[Ji[~ok], Ii[~ok]] = cf[0] * (gx0 + (Ii[~ok] + .5) * rd) + cf[1] * (gz0 + (Ji[~ok] + .5) * rd) + cf[2]
        continue
    if q.get('road_y') == 'edge':   # 12-02: 차도 끝에서 잰 가장자리 (edge 선, 높이 edge_y) 까지 곧게 기우는 판 (pano11757 진입로 끝 -> 옥상 주차장 데크 끝, 사진은 단 없이 이어짐)
        Ji, Ii = J[inside], I[inside]; px_, pz_ = gx0 + (Ii + .5) * rd, gz0 + (Ji + .5) * rd
        rr = ~np.isnan(H); rr[Ji, Ii] = False; RJ, RI = np.nonzero(rr); kd_r = cKDTree(np.c_[gx0 + (RI + .5) * rd, gz0 + (RJ + .5) * rd])
        dr, ir = kd_r.query(np.c_[px_, pz_]); hr = H[RJ[ir], RI[ir]]
        el = shapely.LineString(q['edge']); de = shapely.distance(shapely.points(px_, pz_), el)
        H[Ji, Ii] = (hr * de + q['edge_y'] * dr) / np.maximum(dr + de, 1e-6)
        continue
    H[J[inside], I[inside]] = q['y']
# 빈 칸은 이웃 평균으로 몇 번 메움 (발자국 가장자리)
for _ in range(6):
    nanm = np.isnan(H)
    if not nanm.any(): break
    P = np.pad(H, 1, constant_values=np.nan); S = np.zeros_like(H); C = np.zeros_like(H)
    for dj in (-1, 0, 1):
        for di in (-1, 0, 1):
            v = P[1 + dj:1 + dj + nz, 1 + di:1 + di + nx]; ok = ~np.isnan(v); S[ok] += v[ok]; C[ok] += 1
    H[nanm & (C > 0)] = (S / np.maximum(C, 1))[nanm & (C > 0)]
GMb = [(Polygon(q['poly']).buffer(0.05), q['y']) for q in GMp if q.get('road_y') not in ('surface', 'edge')]
def hy(x, z):
    for pq_, y_ in GMb:   # 찻길 판 안 / 가장자리 꼭짓점은 그 판 높이 (칸 보간이 가장자리에서 옆 낮은 칸과 섞여 데크 옆면이 드러났음)
        if pq_.contains(shapely.Point(x, z)): return y_
    fx = (x - gx0) / rd - 0.5; fz = (z - gz0) / rd - 0.5; i = min(max(int(np.floor(fx)), 0), nx - 2); j = min(max(int(np.floor(fz)), 0), nz - 2); u = min(max(fx - i, 0), 1); v = min(max(fz - j, 0), 1)
    q = [H[j, i], H[j, i + 1], H[j + 1, i], H[j + 1, i + 1]]; w = [(1 - u) * (1 - v), u * (1 - v), (1 - u) * v, u * v]
    q = [(a, b) for a, b in zip(q, w) if not np.isnan(a)]
    return sum(a * b for a, b in q) / sum(b for a, b in q) if q else np.nan
# 12-02 돋움 (data/road_humps.json): 고원식 건널목 / 과속방지턱 = 차도 면 자체를 올림 (전엔 칠만 납작, pano11757 az262 사진 = 노랑 비탈 띠 + 흰 윗면)
#  축 (x 또는 z) 방향 [lo, hi] 안, 다른 축 [a0, a1] 안에서 높이 dh, 양 끝 ramp m 은 곧은 비탈. 꺾이는 선은 격자 나눔선에 넣어 모서리가 또렷
HUMPS = json.load(open(NAT + '/data/road_humps.json'))['items'] if os.path.exists(NAT + '/data/road_humps.json') else []
def hump(x, z):
    d = 0.0
    for h in HUMPS:
        u, v = (x, z) if h['axis'] == 'x' else (z, x)
        if h['a0'] <= v <= h['a1'] and h['lo'] <= u <= h['hi']: d = max(d, h['dh'] * min(1.0, (u - h['lo']) / h['ramp'], (h['hi'] - u) / h['ramp']))
    return d
_hy0 = hy
def hy(x, z): return _hy0(x, z) + hump(x, z)
# 1 m 격자 조각마다 제약 들로네
out = []
G = 1.0
x0, z0, x1, z1 = F.bounds
def cuts(a, b, axis):
    c = set(np.arange(np.floor(a), b + G, G).round(4))
    for h in HUMPS:
        if h['axis'] == axis: c |= {round(h['lo'], 4), round(h['lo'] + h['ramp'], 4), round(h['hi'] - h['ramp'], 4), round(h['hi'], 4)}
    c = sorted(v for v in c if a - G <= v <= b + G); return list(zip(c[:-1], c[1:]))
for gi, gi1 in cuts(x0, x1, 'x'):
    col = F.intersection(box(gi, z0 - 1, gi1, z1 + 1))
    if col.is_empty: continue
    for gj, gj1 in cuts(z0, z1, 'z'):
        cell = col.intersection(box(gi, gj, gi1, gj1))
        if cell.is_empty or cell.area < 1e-5: continue
        for pg in getattr(cell, 'geoms', [cell]):
            if pg.geom_type != 'Polygon' or pg.area < 1e-5: continue
            tri = shapely.constrained_delaunay_triangles(pg)
            for t in tri.geoms:
                cs = np.array(t.exterior.coords)[:3]
                if Polygon(cs).area < 1e-7: continue
                v = [[float(x), float(hy(x, z)), float(z)] for x, z in cs]
                if any(np.isnan(p[1]) for p in v): continue
                nrm = np.cross(np.subtract(v[1], v[0]), np.subtract(v[2], v[0]))
                if nrm[1] < 0: v = v[::-1]
                out += v
print('삼각형', len(out) // 3)
json.dump({'note': 'tools/road_surface.py 가 만듦 (GP.road.xodr 를 한 장으로 다시 지음). 꼭짓점 [x, y, z] 셋씩. humps = 올린 돋움 (tile_edit.py 는 보도 높이에서 뺌)', 'humps': HUMPS, 'tris': np.round(np.array(out), 4).ravel().tolist()}, open(NAT + '/data/road_surface.json', 'w'))
