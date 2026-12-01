# 배치 점검 (11-25, 사용자 "배치 자체를 너무 막 하는 거 아냐? ... 길 있는데 막고, 모양 이상하고"):
#  손으로 놓은 것 (hedges_extra walls / hedges, facade_overlay box / wall, tree_fix add 줄기, surround_skip tile_beds 평판) 의 발자국이
#  걷는 면 (캠퍼스 타일 걷는 재질, 다시 지은 차도 면, 둘레 층 보도 / 광장 / 계단) 을 얼마나 덮는지 잼. 걷는 면 비율이 크면 '길 막음' 의심
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/placement_audit.py [최소비율 0.3]
import os, sys, json, numpy as np, shapely
from shapely.geometry import Polygon, LineString, Point
NAT = os.path.expanduser('~/Downloads/CG/native'); CG = os.path.dirname(NAT)
sys.path.insert(0, NAT + '/tools/survey'); import tiles
thr = float(sys.argv[1]) if len(sys.argv) > 1 else 0.3
WALK = ('paving', 'brick', 'granite_slab', 'deck', 'red_pave', 'plaza', 'stripe', 'paver', 'pave', 'tactile', 'stair', 'z08_', 'gate_tile', 'conc')
items = []
H = json.load(open(NAT + '/data/hedges_extra.json'))
for w in H.get('walls', []):
    g = LineString(w['pts']).buffer(w['thick'] / 2, cap_style='flat'); items.append(('wall', w.get('mat', ''), g, w.get('src', '')[:70]))
for h in H.get('hedges', []):
    g = LineString(h['pts']).buffer(h['width'] / 2); items.append(('hedge', '', g, h.get('src', '')[:70]))
O = json.load(open(NAT + '/data/facade_overlay.json'))
for i in O['items']:
    if i['type'] == 'box' and i.get('poly'): items.append(('box:' + str(i.get('tag')), '', Polygon(i['poly']).buffer(0), i.get('src', '')[:70]))
    if i['type'] == 'wall' and i.get('pts'): items.append(('owall:' + str(i.get('tag')), '', LineString(i['pts']).buffer(i.get('thick', 0.3) / 2, cap_style='flat'), i.get('src', '')[:70]))
for t in json.load(open(NAT + '/data/tree_fix.json'))['fix']:
    if t.get('add'): items.append(('tree', '', Point(t['x'], t['z']).buffer(0.25), t.get('src', '')[:70]))
S = json.load(open(NAT + '/data/surround_skip.json'))
for t in S.get('tile_beds', []):
    if 'y' in t: items.append(('bedplate', '', Polygon(t['poly']).buffer(0), t.get('src', '')[:70]))
# 걷는 면
out = []
m = json.load(open(CG + '/sites/310/live/site/surround_layer/mesh.json'))
SW = [np.array(g['pos'], float).reshape(-1, 3, 3) for g in m['groups'] if any(k in g['mat'] for k in ('paving', 'stripe', 'stair', 'tread', 'walk', 'court', 'brick')) and g.get('cls') in ('sur_ground', 'sur_detail', 'sur_ramp')]
RS = np.array(json.load(open(NAT + '/data/road_surface.json'))['tris']).reshape(-1, 3, 3)
for kind, mat, g, src in items:
    if g.is_empty or g.area < 1e-4: continue
    x0, z0, x1, z1 = g.buffer(0.5).bounds
    W = []
    for cls, mt, tr in tiles.load((x0, z0, x1, z1)):
        if not any(k in mt for k in WALK) or cls == 'wall': continue
        n = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0]); fl = np.abs(n[:, 1]) > 0.5 * np.linalg.norm(n, axis=1); W += list(tr[fl])
    for A in SW + [RS]:
        c = A.mean(1); s = (c[:, 0] > x0 - 3) & (c[:, 0] < x1 + 3) & (c[:, 2] > z0 - 3) & (c[:, 2] < z1 + 3); W += list(A[s])
    if not W: continue
    P = shapely.polygons(np.array(W)[:, :, [0, 2]]); P = P[shapely.area(P) > 1e-7]
    U = shapely.union_all(P[shapely.intersects(P, g)]) if len(P) else Polygon()
    r = g.intersection(U).area / g.area
    if r >= thr: out.append((round(r, 2), kind, round(g.area, 1), [round(v, 1) for v in g.centroid.coords[0]], src))
out.sort(reverse=True)
for o in out: print(o)
print(len(out), '/', len(items), '걷는 면 비율 >=', thr)
