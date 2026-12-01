# OSM 건물 (Overpass, 중앙대 반경 3 km, 2026-11-18 받음, © OpenStreetMap 기여자 ODbL 1.0) → 맵 틀 윤곽 + 높이 (native/data/osm/bld_3km_map.json)
# 위경도 → 맵 틀: 원래 앱 vrlib.xz 와 같은 식 (LAT0 37.50672, LON0 126.95852, KX = 111320 cos LAT0, KZ = 110940). 높이: height 태그 > building:levels x 3 m > 종류 규칙 (가정)
import json, math, random, os
LAT0, LON0 = 37.50672, 126.95852; KX = 111320 * math.cos(math.radians(LAT0)); KZ = 110940
d = json.load(open(os.path.expanduser('~/Downloads/CG/native/data/osm/bld_3km.json')))
random.seed(7); out = []
rule = {'house': (3, 5), 'yes': (3, 5), 'residential': (4, 6), 'apartments': (15, 25), 'commercial': (4, 10), 'retail': (2, 5), 'school': (4, 5), 'university': (4, 8), 'public': (3, 6), 'church': (2, 4), 'office': (6, 15), 'hospital': (6, 12)}
for e in d['elements']:
    g = e.get('geometry'); t = e.get('tags', {})
    if not g or len(g) < 4: continue
    pts = [[round((p['lon'] - LON0) * KX, 2), round(-(p['lat'] - LAT0) * KZ, 2)] for p in g]
    if pts[0] == pts[-1]: pts = pts[:-1]
    k = t.get('building', 'yes'); h = None; src = 'rule'
    try:
        if 'height' in t: h = float(str(t['height']).replace('m', '').strip()); src = 'height'
        elif 'building:levels' in t: h = float(t['building:levels']) * 3.0 + 1.0; src = 'levels'
    except ValueError: h = None
    if h is None: lo, hi = rule.get(k, (3, 5)); h = random.randint(lo, hi) * 3.0 + 1.0
    out.append(dict(p=pts, h=round(min(h, 200), 1), k=k, src=src))
json.dump(dict(note='OSM 건물 (ODbL), 맵 틀. h src = height / levels / rule(가정)', buildings=out), open(os.path.expanduser('~/Downloads/CG/native/data/osm/bld_3km_map.json'), 'w'))
print(len(out))
