# 캠퍼스 타일 메시 자체 고치기 (11-24, 사용자 "덮어씌운다고 해결되는게 아니잖아"): 판을 위에 덮지 않고 타일 삼각형을 빼고 / 구멍을 같은 꼭짓점으로 다시 메움
#  항목 (data/campus/tile_edits.json "items"): name, poly (작업 구역), mat (메움 재질, 없으면 둘레 평평한 타일 중 가장 많은 것), src
#   1) 구역 안 'wall' 삼각형 중 양쪽 0.4 m 가 같은 높이 (5 cm 안) 평평한 포장인 것 = 포장 한가운데 선 턱 -> 뺌 (drop 목록: 삼각형 무게중심)
#   2) 남은 평평한 타일 합집합의 구멍 (안쪽 고리) 중 구역 안 것 = 타일 없는 칸 -> 그 고리 꼭짓점 (= 둘레 타일 꼭짓점) 그대로 제약 들로네, 높이 = 둘레 타일 높이 (꼭짓점마다 가장 가까운 타일 꼭짓점)
#   엔진 (CampusGround.load) 은 drop 무게중심과 같은 삼각형을 빼고 add 삼각형을 그 재질 묶음에 넣음 -> 둘레 타일과 같은 꼭짓점, 같은 재질 / 결
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/tile_edit.py
import os, sys, json, numpy as np, shapely
from shapely.geometry import Polygon
from scipy.spatial import cKDTree
NAT = os.path.expanduser('~/Downloads/CG/native'); sys.path.insert(0, NAT + '/tools/survey'); import tiles
F = NAT + '/data/campus/tile_edits.json'; J = json.load(open(F))
# "slits": 캠퍼스 전체 포장 타일 사이 가는 틈 (폭 < 0.6 m 구멍) 을 둘레 꼭짓점 그대로 메움 (덮는 판 대신, 11-24)
def slits(box_, width=0.6):
    x0, z0, x1, z1 = box_; out = []
    T = tiles.load((x0, z0, x1, z1)); flat, flatm = [], []
    soft = ('lawn', 'forest', 'soil', 'bed', 'topiary', 'planter', 'water', 'wall', 'rock')
    for cls, m, tr in T:
        if any(k in m for k in soft): continue
        n = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0]); fl = np.abs(n[:, 1]) > 0.7 * np.linalg.norm(n, axis=1)
        flat += list(tr[fl]); flatm += [m] * int(fl.sum())
    if not flat: return out
    flat = np.array(flat); FP = shapely.polygons(flat[:, :, [0, 2]]); ok = shapely.area(FP) > 1e-7
    U = shapely.union_all(FP[ok]); V = flat.reshape(-1, 3); kd = cKDTree(V[:, [0, 2]]); mk = np.repeat(np.array(flatm), 3)
    # 다른 타일 (화단 / 잔디 / 벽 등) 이 덮은 곳은 틈이 아님
    other = [t for cls, m, tr in T if any(k in m for k in soft) for t in tr]
    OU = shapely.union_all(shapely.polygons(np.array(other)[:, :, [0, 2]])) if other else Polygon()
    # 틈 = 포장 합집합을 폭/2 로 닫은 것 - 포장 - 다른 타일 (끝이 나무 구덩이 / 화단으로 트인 가는 금도 잡힘)
    gaps = U.buffer(width / 2, join_style='mitre').buffer(-width / 2, join_style='mitre').difference(U).difference(OU)
    for h in getattr(gaps, 'geoms', [gaps]):
        if True:
            if h.geom_type != 'Polygon' or h.area < 0.01 or not h.buffer(-width / 2).is_empty: continue
            hv = []
            for x, z in list(h.exterior.coords)[:-1]:
                d, i = kd.query([x, z]); hv.append((d, V[i, 1], mk[i]))
            ys = [y for d, y, m in hv]
            if max(ys) - min(ys) > 0.08: continue   # 둘레 높이가 다르면 (턱 / 단) 틈이 아님
            from collections import Counter
            mat = Counter(m for d, y, m in hv).most_common(1)[0][0]; add = []
            for t in shapely.constrained_delaunay_triangles(h).geoms:
                cs = np.array(t.exterior.coords)[:3]
                if Polygon(cs).area < 1e-8: continue
                v = [[float(x), float(V[kd.query([x, z])[1], 1]), float(z)] for x, z in cs]
                if np.cross(np.subtract(v[1], v[0]), np.subtract(v[2], v[0]))[1] < 0: v = v[::-1]
                add += [round(c, 4) for p in v for c in p]
            out.append((mat, add, h.area))
    return out
if J.get('slits'):
    J['slit_fill'] = []
    import json as _j
    idx = _j.load(open(tiles.D + '/index.json'))['tiles']
    bx = [min(t['box'][0] for t in idx), min(t['box'][1] for t in idx), max(t['box'][2] for t in idx), max(t['box'][3] for t in idx)]
    n = 0; area = 0
    for gx in np.arange(bx[0], bx[2], 60):
        for gz in np.arange(bx[1], bx[3], 60):
            for mat, add, a in slits((gx, gz, gx + 60, gz + 60)):
                J['slit_fill'].append({'add_mat': mat, 'add': add}); n += 1; area += a
    print('포장 사이 가는 틈 메움', n, '곳', round(area, 1), 'm2')
# 11-25 "surface": {"over": "road", "dy": 0.17} 항목 = 타일이 없는 (또는 다른 판이 덮던) 다각형에 새 면 (차도 면 + dy 높이, 1 m 격자 조각 제약 들로네). 보도처럼 차도를 따라 기우는 면
_RS = None
_HU = None
def hump_dh(x, z):   # 12-02: 차도 돋움 (road_surface humps) 은 보도 / 화단 높이에 안 넣음
    global _HU
    if _HU is None: _HU = json.load(open(NAT + '/data/road_surface.json')).get('humps', [])
    d = 0.0
    for h in _HU:
        u, v = (x, z) if h['axis'] == 'x' else (z, x)
        if h['a0'] <= v <= h['a1'] and h['lo'] <= u <= h['hi']: d = max(d, h['dh'] * min(1.0, (u - h['lo']) / h['ramp'], (h['hi'] - u) / h['ramp']))
    return d
def road_y(x, z): return road_y0(x, z) - hump_dh(x, z)
def road_y0(x, z):
    global _RS
    if _RS is None:
        T_ = np.array(json.load(open(NAT + '/data/road_surface.json'))['tris']).reshape(-1, 3, 3); _RS = (T_, cKDTree(T_.mean(1)[:, [0, 2]]))
    T_, kd_ = _RS; best = None
    for i in kd_.query([x, z], k=24)[1]:
        a, b, c = T_[i]; det = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
        if abs(det) < 1e-12: continue
        w0 = ((b[2] - c[2]) * (x - c[0]) + (c[0] - b[0]) * (z - c[2])) / det; w1 = ((c[2] - a[2]) * (x - c[0]) + (a[0] - c[0]) * (z - c[2])) / det; w2 = 1 - w0 - w1
        if min(w0, w1, w2) >= -1e-3: return w0 * a[1] + w1 * b[1] + w2 * c[1]
        d = -min(w0, w1, w2)
        # 12-02: 차도 밖은 그 삼각형 안 가장 가까운 점 높이 (음수 무게 0 으로 자르고 다시 맞춤). 전엔 삼각형 평면을 연장해 차도에서 몇 m 떨어진
        #  화단 섬 (pano11757) 이 47.02~48.07 로 1 m 출렁 (구덩이 + 솟음)
        ww = np.maximum([w0, w1, w2], 0); ww = ww / ww.sum()
        if best is None or d < best[0]: best = (d, ww[0] * a[1] + ww[1] * b[1] + ww[2] * c[1])
    return best[1]
_RU = None
def road_union():
    global _RU
    if _RU is None:
        T_ = np.array(json.load(open(NAT + '/data/road_surface.json'))['tris']).reshape(-1, 3, 3)
        _RU = shapely.union_all(shapely.polygons(T_[:, :, [0, 2]])).buffer(0.02).buffer(-0.02)
    return _RU
def surface_item(it):
    poly = Polygon(it['poly']); dy = it['surface'].get('dy', 0.15); add = []
    bk = it['surface'].get('back')   # 12-02: 비탈 (둑): 앞 = 차도 + dy, 차도에서 flat m 까지 평평 (연석 뒤 흙 띠), 그 뒤 'back' 선 (x, z, y) 높이까지 거리 비로 오름
    if bk:
        BL = shapely.LineString([(p[0], p[1]) for p in bk['line']]); BY = [p[2] for p in bk['line']]
        cum = np.r_[0, np.cumsum([np.hypot(bk['line'][i + 1][0] - bk['line'][i][0], bk['line'][i + 1][1] - bk['line'][i][1]) for i in range(len(BY) - 1)])]
        flat = bk.get('flat', 0.0)
    ylin = it['surface'].get('y_lin')   # 12-02: [[z, y], ...] z 로 곧게 (차도 아닌 면, 예: 정밀 데크 높이에 맞춘 주차장 띠)
    keep = it['surface'].get('keep')   # 12-02 Z05: 재질만 바꾸는 면: 높이 = 그 자리 옛 타일 윗면 (가파른 면 / 벽 빼고, 없으면 가까운 옛 꼭짓점), 둘레와 같은 높이로 이어짐
    if keep:
        bx0, bz0, bx1, bz1 = poly.buffer(1.5).bounds; KT = []
        for cls, m, tr in tiles.load((bx0, bz0, bx1, bz1)):
            if cls == 'wall' or cls == 'mark': continue
            if isinstance(keep, dict) and keep.get('from') and cls + ':' + m not in keep['from']: continue   # 그 재질 면 높이만 (예: 골목 높이로 고른 화단)
            n = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0]); fl = np.abs(n[:, 1]) > 0.5 * np.linalg.norm(n, axis=1)
            KT += list(tr[fl])
        KT = np.array(KT); KV = KT.reshape(-1, 3); Kkd = cKDTree(KV[:, [0, 2]])
    def oldtop(x, z):
        a, b, c = KT[:, 0], KT[:, 1], KT[:, 2]
        v0 = c[:, [0, 2]] - a[:, [0, 2]]; v1 = b[:, [0, 2]] - a[:, [0, 2]]; v2 = np.array([x, z]) - a[:, [0, 2]]
        d00 = (v0 * v0).sum(1); d01 = (v0 * v1).sum(1); d11 = (v1 * v1).sum(1); d20 = (v2 * v0).sum(1); d21 = (v2 * v1).sum(1)
        den = d00 * d11 - d01 * d01; ok = np.abs(den) > 1e-12; den = np.where(ok, den, 1)
        u = (d11 * d20 - d01 * d21) / den; v = (d00 * d21 - d01 * d20) / den; ins = ok & (u >= -1e-4) & (v >= -1e-4) & (u + v <= 1 + 1e-4)
        if ins.any():
            y = a[:, 1] + u * (c[:, 1] - a[:, 1]) + v * (b[:, 1] - a[:, 1]); return float(y[ins].max())
        return float(KV[Kkd.query([x, z])[1], 1])
    def hy(x, z):
        if keep: return oldtop(x, z) + it['surface'].get('dy', 0.0)
        if ylin: return float(np.interp(z, [p[0] for p in ylin], [p[1] for p in ylin]))
        yf = road_y(x, z) + dy
        if not bk: return yf
        pt = shapely.Point(x, z); db = BL.distance(pt); df = max(0.0, road_union().distance(pt) - flat)
        yb = float(np.interp(BL.project(pt), cum, BY))
        return (yf * db + yb * df) / max(db + df, 1e-6)
    x0, z0, x1, z1 = poly.bounds
    for gi in np.arange(np.floor(x0), x1 + 1, 1.0):
        for gj in np.arange(np.floor(z0), z1 + 1, 1.0):
            cell = poly.intersection(shapely.box(gi, gj, gi + 1, gj + 1))
            for pg in getattr(cell, 'geoms', [cell]):
                if pg.geom_type != 'Polygon' or pg.area < 1e-5: continue
                for t in shapely.constrained_delaunay_triangles(pg).geoms:
                    cs = np.array(t.exterior.coords)[:3]
                    if Polygon(cs).area < 1e-7: continue
                    v = [[float(x), float(hy(x, z)), float(z)] for x, z in cs]
                    if np.cross(np.subtract(v[1], v[0]), np.subtract(v[2], v[0]))[1] < 0: v = v[::-1]
                    add += [round(c, 4) for q in v for c in q]
    # 다각형 안 옛 타일은 뺌 (무게중심)
    drop = []
    for cls, m, tr in tiles.load((x0, z0, x1, z1)):
        for t in tr:
            c = t.mean(0)
            if poly.contains(shapely.Point(c[0], c[2])): drop.append([round(float(v), 3) for v in c])
    it['drop'] = drop; it['add'] = add; it['add_mat'] = it['mat']
    print(it['name'], '새 면 (차도 +', dy, ')', len(add) // 9, '삼각형, 옛 타일 뺌', len(drop))
done_fill = Polygon()   # 앞 항목이 메운 곳 (뒤 항목 구멍에서 뺌: 화단 / 포장 겹침 없이 맞닿음)
def drop_only_item(it):   # 12-02: 다각형 안 타일 중 재질 (mats) 이 맞고 (steep 이면 가파른 면만) 인 삼각형을 뺌. 메움 없음
    poly = Polygon(it['poly']); do = it['drop_only']; mats = set(do.get('mats', [])); x0, z0, x1, z1 = poly.bounds; drop = []
    for cls, m, tr in tiles.load((x0, z0, x1, z1)):
        if mats and m not in mats: continue
        for t in tr:
            c = t.mean(0)
            if not poly.contains(shapely.Point(c[0], c[2])): continue
            if do.get('steep'):
                n = np.cross(t[1] - t[0], t[2] - t[0]); l = np.linalg.norm(n)
                if l < 1e-12 or abs(n[1]) / l > 0.7: continue
            drop.append([round(float(v), 3) for v in c])
    it['drop'] = drop; it['add'] = []; it.pop('add_mat', None)
    print(it['name'], '뺌', len(drop))
for it in J['items']:
    if it.get('drop_only'): drop_only_item(it); continue
    if it.get('surface'): surface_item(it); continue
    poly = Polygon(it['poly']); x0, z0, x1, z1 = poly.buffer(3).bounds
    T = tiles.load((x0, z0, x1, z1))
    flat, flatm, walls, rep, repT = [], [], [], [], []
    for cls, m, tr in T:
        n = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0]); fl = np.abs(n[:, 1]) > 0.7 * np.linalg.norm(n, axis=1)
        for t, f in zip(tr, fl):
            c = t.mean(0)
            if not (x0 <= c[0] <= x1 and z0 <= c[2] <= z1): continue
            if it.get('replace') and poly.contains(shapely.Point(c[0], c[2])) and (f or cls != 'wall'):   # 사진과 다른 재질 타일: 빼고 새로 메움
                rep.append([round(float(v), 3) for v in c]); repT.append(t); continue
            if it.get('drop_mats') and m in it['drop_mats'] and poly.contains(shapely.Point(c[0], c[2])):   # 이 자리 재질 통째 빼기 (다른 꼴로 다시 지음)
                rep.append([round(float(v), 3) for v in c]); continue
            if it.get('drop_steep') and not f and cls != 'wall' and poly.contains(shapely.Point(c[0], c[2])) and np.ptp(t[:, 1]) > 0.4:   # 포장 가장자리 꼭짓점이 끌려 내려간 이빨 세모
                rep.append([round(float(v), 3) for v in c]); continue
            if f: flat.append(t); flatm.append(m)
            elif cls == 'wall': walls.append(t)
    flat = np.array(flat); FP = shapely.polygons(flat[:, :, [0, 2]])
    tree = shapely.STRtree(FP)
    def flat_y(x, z):
        hits = tree.query(shapely.Point(x, z), predicate='intersects')
        ys = []
        for h in hits:
            a, b, c = flat[h]; det = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
            if abs(det) < 1e-9: continue
            w0 = ((b[2] - c[2]) * (x - c[0]) + (c[0] - b[0]) * (z - c[2])) / det; w1 = ((c[2] - a[2]) * (x - c[0]) + (a[0] - c[0]) * (z - c[2])) / det
            ys.append(w0 * a[1] + w1 * b[1] + (1 - w0 - w1) * c[1])
        return max(ys) if ys else None
    # 남은 평평한 타일의 구멍
    U = shapely.union_all(FP[shapely.area(FP) > 1e-7])
    holes = [Polygon(r) for g in getattr(U, 'geoms', [U]) for r in g.interiors]
    holes = [h for h in holes if poly.contains(h.representative_point()) and h.area > 0.01]
    if it.get('fill') is False: holes = []
    elif not holes:   # 구멍이 한쪽으로 트임: 구역 안 타일 없는 칸 (구역 변이 트인 쪽을 닫음)
        fpoly = poly.union(shapely.union_all([Polygon(t[:, [0, 2]]) for t in repT if Polygon(t[:, [0, 2]]).area > 1e-8])) if repT else poly   # 뺀 타일이 다각형 밖으로 걸친 몫도 메움
        gap = fpoly.difference(U).difference(done_fill); holes = [g for g in getattr(gap, 'geoms', [gap]) if g.geom_type == 'Polygon' and g.area > 0.05]
        print('  트인 구멍 조각', [(round(g.area, 2), [round(v, 1) for v in g.bounds]) for g in holes])
    from collections import Counter
    mat = it.get('mat') or Counter(m for m, t in zip(flatm, flat) if poly.buffer(2).contains(shapely.Point(t.mean(0)[0], t.mean(0)[2]))).most_common(1)[0][0]
    # 메움 높이 = 구멍 둘레의 포장 (화단 / 흙 아닌) 타일 높이 가운데값
    soft = ('lawn', 'forest', 'soil', 'bed', 'topiary', 'planter')
    hv = [t.mean(0)[1] for t, m in zip(flat, flatm) if not any(k in m for k in soft) and any(h.buffer(0.6).contains(shapely.Point(t.mean(0)[0], t.mean(0)[2])) for h in holes)]
    fillY = float(np.median(hv)) if hv else None
    drop = []
    for t in (walls if it.get('drop_walls', True) else []):
        c = t.mean(0)
        if not poly.contains(shapely.Point(c[0], c[2])): continue
        e = t[np.argmax([np.linalg.norm(t[i, [0, 2]] - t[(i + 1) % 3, [0, 2]]) for i in range(3)])]
        n2 = np.cross(t[1] - t[0], t[2] - t[0])[[0, 2]]; L = np.linalg.norm(n2)
        if L < 1e-9: continue
        n2 /= L; ya, yb = flat_y(c[0] + n2[0] * 0.4, c[2] + n2[1] * 0.4), flat_y(c[0] - n2[0] * 0.4, c[2] - n2[1] * 0.4)
        inh = lambda x, z: any(h.buffer(0.05).contains(shapely.Point(x, z)) for h in holes)   # 메울 구멍 안 = 옆 포장 높이로 메워짐
        if ya is None and inh(c[0] + n2[0] * 0.4, c[2] + n2[1] * 0.4): ya = fillY
        if yb is None and inh(c[0] - n2[0] * 0.4, c[2] - n2[1] * 0.4): yb = fillY
        if ya is None or yb is None or abs(ya - yb) > 0.05: continue   # 한쪽이 화단 / 낮은 땅이면 진짜 턱
        drop.append([round(float(v), 3) for v in c])
    V = flat.reshape(-1, 3); kd = cKDTree(V[:, [0, 2]])
    add = []
    for h in holes:
        for t in shapely.constrained_delaunay_triangles(h).geoms:
            cs = np.array(t.exterior.coords)[:3]
            if Polygon(cs).area < 1e-7: continue
            v = []
            for x, z in cs:
                d, i = kd.query([x, z]); v.append([float(x), float(it['y']) if 'y' in it else (float(V[i, 1]) if d < 0.02 else float(flat_y(x, z) or V[i, 1])), float(z)])
            if np.cross(np.subtract(v[1], v[0]), np.subtract(v[2], v[0]))[1] < 0: v = v[::-1]
            add += [round(c, 4) for p in v for c in p]
    it['drop'] = drop + rep; it['add'] = add; it['add_mat'] = mat
    done_fill = done_fill.union(shapely.union_all(holes)) if holes else done_fill
    print(it['name'], '턱 뺌', len(drop), '구멍', len(holes), round(sum(h.area for h in holes), 2), 'm2 ->', len(add) // 9, '삼각형', mat)
json.dump(J, open(F, 'w'), ensure_ascii=False, indent=1)
