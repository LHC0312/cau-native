# 길 막음 점검 (11-25, placement_audit 다음): 덮는 비율 대신 '사람이 지나갈 길을 끊는가' 를 잼.
#  창 (물건 둘레 8 m) 안 걷는 면 W - 다른 놓은 것 들 을 사람 반폭 (0.45 m) 만큼 깎은 뒤 이어진 조각 수를 셈:
#  이 물건을 넣으면 조각이 늘어남 (길이 끊김) 또는 넓은 조각 넓이가 크게 줆 -> 길 막음 의심. 걷는 면 덮은 넓이 (m2) 도 같이
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/placement_block.py
import os, sys, json, numpy as np, shapely
from shapely.geometry import Polygon, LineString, Point, box
NAT = os.path.expanduser('~/Downloads/CG/native'); CG = os.path.dirname(NAT)
sys.path.insert(0, NAT + '/tools'); sys.path.insert(0, NAT + '/tools/survey'); import tiles
H = json.load(open(NAT + '/data/hedges_extra.json')); items = []
for w in H.get('walls', []): items.append(('wall', LineString(w['pts']).buffer(w['thick'] / 2, cap_style='flat'), w.get('src', '')[:60]))
for h in H.get('hedges', []): items.append(('hedge', LineString(h['pts']).buffer(h['width'] / 2), h.get('src', '')[:60]))
O = json.load(open(NAT + '/data/facade_overlay.json'))
for i in O['items']:
    if i['type'] == 'box' and i.get('poly') and i.get('y0', 0) < 1e9:
        if i.get('y1', 99) - i.get('y0', 0) < 3.0 or 'canopy' not in str(i.get('tag')): items.append(('box:' + str(i.get('tag')), Polygon(i['poly']).buffer(0), i.get('src', '')[:60]))
    if i['type'] == 'wall' and i.get('pts'): items.append(('owall:' + str(i.get('tag')), LineString(i['pts']).buffer(i.get('thick', 0.3) / 2, cap_style='flat'), i.get('src', '')[:60]))
for t in json.load(open(NAT + '/data/tree_fix.json'))['fix']:
    if t.get('add'): items.append(('tree', Point(t['x'], t['z']).buffer(0.25), t.get('src', '')[:60]))
S = json.load(open(NAT + '/data/surround_skip.json'))
for t in S.get('tile_beds', []):
    if 'y' in t: items.append(('bedplate', Polygon(t['poly']).buffer(0), t.get('src', '')[:60]))
WALK = ('paving', 'brick', 'granite_slab', 'deck', 'red_pave', 'plaza', 'stripe', 'paver', 'pave', 'tactile', 'stair', 'z08_', 'gate_tile', 'conc')
m = json.load(open(CG + '/sites/310/live/site/surround_layer/mesh.json'))
SW = [np.array(g['pos'], float).reshape(-1, 3, 3) for g in m['groups'] if any(k in g['mat'] for k in ('paving', 'stripe', 'stair', 'tread', 'walk', 'court', 'brick')) and g.get('cls') in ('sur_ground', 'sur_detail', 'sur_ramp')]
RS = np.array(json.load(open(NAT + '/data/road_surface.json'))['tris']).reshape(-1, 3, 3)
ALL = shapely.union_all([g for k, g, s in items if k != 'tree' and g.is_valid])
half = 0.45; out = []
for idx, (kind, g, src) in enumerate(items):
    if g.is_empty or g.area < 0.05 or kind == 'tree': continue
    win = g.buffer(8).envelope; x0, z0, x1, z1 = win.bounds; W = []
    for cls, mt, tr in tiles.load((x0, z0, x1, z1)):
        if not any(k in mt for k in WALK) or cls == 'wall': continue
        n = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0]); fl = np.abs(n[:, 1]) > 0.5 * np.linalg.norm(n, axis=1); W += list(tr[fl])
    for A in SW + [RS]:
        c = A.mean(1); s = (c[:, 0] > x0) & (c[:, 0] < x1) & (c[:, 2] > z0) & (c[:, 2] < z1); W += list(A[s])
    if not W: continue
    P = shapely.polygons(np.array(W)[:, :, [0, 2]]); P = P[shapely.area(P) > 1e-7]
    U = shapely.union_all(P).buffer(0.05).buffer(-0.05).intersection(win)
    others = ALL.difference(g).intersection(win)
    base = U.difference(others).buffer(-half); withg = U.difference(others).difference(g).buffer(-half)
    comp = lambda G: [p for p in getattr(G, 'geoms', [G]) if p.area > 1.0]
    nb, nw = len(comp(base)), len(comp(withg)); cov = g.intersection(U).area
    if nw > nb or (cov > 3 and cov > 0.5 * g.area):
        out.append((nw - nb, round(cov, 1), kind, [round(v, 1) for v in g.centroid.coords[0]], src))
out.sort(key=lambda o: (-o[0], -o[1]))
for o in out: print(o)
print(len(out), '건')
