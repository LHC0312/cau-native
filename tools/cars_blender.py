# 주차된 차 원형 생성기 (Blender, 12-02). 실행:
#   blender -b --factory-startup -t 6 -P native/tools/cars_blender.py -- <출력 폴더> [미리보기 png 접두 | -] [원형1,원형2]
# 결과: <출력>/<원형>_l0.glb (세부 전부), _l1.glb (작은 세부 뺀 뒤 줄임 0.35, 엔진 간접광 대용), _l2.glb (0.1, 먼 거리용 예비)
#
# 근거 (제원 = 제조사 표, 나머지 어림):
#  compact = 경차 (모닝 급, 기아 제원 3595 x 1595 x 1485, 축간 2400, 175/50R15)
#  sedan   = 준중형 (아반떼 CN7 급, 현대 제원 4650 x 1825 x 1420, 축간 2720, 225/45R17)
#  large   = 준대형 (그랜저 GN7 급 5035 x 1880 x 1460, 축간 2895, 245/45R18)
#  suv     = 중형 SUV (투싼 NX4 급 4630 x 1865 x 1665, 축간 2755, 235/60R18)
#  suv_l   = 큰 SUV (쏘렌토 급 4810 x 1900 x 1700, 축간 2815, 235/55R19)
#  꼴: 특정 차 복제가 아니라 그 급의 흔한 비례 (보닛 / 앞유리 기울기 / 지붕 / 트렁크 자리, 텀블홈, 바퀴 집 틈) 를 어림으로 맞춘 일반형.
#
# 짓는 법:
#  - 아래 몸: 길이 방향 단면 쓸기 (단면 = 고정 점 수 Catmull-Rom: 문턱 둥긂 -> 옆면 -> 어깨 -> 윗면), 끝은 둥글게 줄인 뒤 막음.
#    바퀴 집 = 원기둥 불리언 (주머니 깊이 0.3 m, 잘린 면 = 검은 내장재), 그릴 / 아래 흡기 = 앞에서 판 각기둥 불리언 + 안에 가로살.
#  - 유리 지붕 (캐빈): 높이별 평면 고리 쌓기. 고리는 마디마다 점 수가 같아 (앞유리 / A 기둥 / 앞문 창 / B 기둥 / 뒷문 창 / C 기둥 / 뒷유리)
#    재질 경계가 늘 격자선 위 -> 창 둘레 톱니 없음 (옛 엔진 생성기는 면 가운데로 갈라 톱니가 났음). 지붕은 같은 고리를 비례로 줄이며 위로.
#  - 등 / 문틈 / 손잡이 / 보닛 / 트렁크 선 / 클래딩 = 몸 BVH 에 광선으로 투영한 얇은 판 (몸 꼴을 그대로 따름).
#  - 바퀴: 타이어 = 단면 회전 (트레드 홈 4 줄, 옆면 부풂), 휠 = 테 + 오목한 스포크 + 허브 / 너트 + 브레이크 원판 / 캘리퍼.
import bpy, bmesh, math, sys, os
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
OUT = argv[0] if len(argv) > 0 else os.path.expanduser('~/Downloads/CG/native/data/cars')
PREV = argv[1] if len(argv) > 1 and argv[1] != '-' else None
ONLY = argv[2].split(',') if len(argv) > 2 else None
os.makedirs(OUT, exist_ok=True)

def clamp(v, a=0.0, b=1.0): return max(a, min(b, v))
def lerp(a, b, t): return a + (b - a) * t
def sstep(t): t = clamp(t); return t * t * (3 - 2 * t)
def qcirc(t): t = clamp(t); return math.sqrt(max(0.0, 1 - (1 - t) ** 2))   # 0 -> 1 사분원

# 재질: 이름이 엔진 재질 표 (Cars.swift) 의 열쇠. 값은 glb 미리보기 / 다른 프로그램용 (선형 색, 거칠기, 금속)
MATS = {
  'paint': ((0.55, 0.56, 0.58), 0.35, 0.4),
  'glass_front': ((0.03, 0.035, 0.04), 0.03, 0.0), 'glass_side': ((0.012, 0.013, 0.015), 0.03, 0.0), 'glass_rear': ((0.012, 0.013, 0.015), 0.03, 0.0),
  'frit': ((0.015, 0.015, 0.015), 0.3, 0.0), 'cowl': ((0.025, 0.025, 0.025), 0.6, 0.0),
  'trim_black': ((0.012, 0.012, 0.013), 0.1, 0.0), 'plastic_black': ((0.03, 0.03, 0.031), 0.65, 0.0),
  'chrome': ((0.8, 0.8, 0.8), 0.08, 1.0), 'grille': ((0.03, 0.03, 0.032), 0.3, 0.3), 'grille_back': ((0.008, 0.008, 0.008), 0.8, 0.0),
  'rubber': ((0.032, 0.032, 0.032), 0.85, 0.0), 'rim': ((0.62, 0.62, 0.63), 0.3, 1.0), 'rim_dark': ((0.12, 0.12, 0.13), 0.35, 0.8),
  'rim_inner': ((0.08, 0.08, 0.08), 0.6, 0.5), 'brake': ((0.3, 0.3, 0.3), 0.45, 1.0), 'caliper': ((0.04, 0.04, 0.045), 0.5, 0.0),
  'lamp_head': ((0.75, 0.76, 0.78), 0.12, 1.0), 'lamp_drl': ((0.8, 0.8, 0.8), 0.25, 0.0), 'lamp_amber': ((0.55, 0.22, 0.02), 0.1, 0.0),
  'lamp_tail': ((0.28, 0.01, 0.012), 0.06, 0.0), 'plate': ((0.78, 0.78, 0.76), 0.35, 0.0), 'plate_text': ((0.015, 0.015, 0.015), 0.5, 0.0),
  'mirror_glass': ((0.85, 0.86, 0.88), 0.02, 1.0), 'liner': ((0.02, 0.02, 0.02), 0.9, 0.0), 'under': ((0.03, 0.03, 0.03), 0.9, 0.0),
  'seam': ((0.006, 0.006, 0.006), 0.9, 0.0),
}
MAT = {}
def mat(name):
  if name in MAT: return MAT[name]
  c, r, m = MATS[name]
  M = bpy.data.materials.new(name); M.diffuse_color = (*c, 1); M.roughness = r; M.metallic = m
  try:
    nt = M.node_tree
    if nt is None: M.use_nodes = True; nt = M.node_tree
    bs = next((n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED'), None)
    if bs:
      bs.inputs['Base Color'].default_value = (*c, 1); bs.inputs['Roughness'].default_value = r; bs.inputs['Metallic'].default_value = m
  except Exception as e: print('mat node', name, e)
  MAT[name] = M; return M

# 제원 (m). xf = 앞 끝에서 잰 길이 위치. hood = 보닛 앞 가장자리 높이, belt = 창 아래 선, ws / rf / rr / bl = 앞유리 밑, 지붕 앞, 지붕 뒤, 뒷유리 밑 xf
SPECS = {
  'compact': dict(L=3.595, W=1.595, Hb=1.485, WB=2.40, FO=0.70, tD=0.556, tW=0.175, rim=15, clear=0.15, hood=0.80, hood_x=0.32, nose_drop=0.10, nose_bot=0.30, tail_bot=0.36,
                  belt=0.93, ws=1.02, rf=1.85, rr=3.30, bl=3.47, tail='hatch', tumble=0.15, crown=0.03, rr_edge=0.08, rc=0.16, xB=2.00, cpw=0.20, rpf=0.48, rpr=0.34,
                  arch=0.035, wheel='cap', grille=(0.30, 0.66, 0.70), intake=(0.55, 0.08, 0.20), lamp='hatch', molding='trim_black', frame='trim_black', handle='paint'),
  'sedan': dict(L=4.65, W=1.825, Hb=1.42, WB=2.72, FO=0.895, tD=0.634, tW=0.225, rim=17, clear=0.15, hood=0.81, hood_x=0.38, nose_drop=0.10, nose_bot=0.30, tail_bot=0.38,
                belt=0.95, ws=1.55, rf=2.45, rr=3.30, bl=4.12, tail='sedan', deck=1.02, tumble=0.18, crown=0.035, rr_edge=0.085, rc=0.14, xB=2.62, cpw=0.24, rpf=0.62, rpr=0.48,
                arch=0.04, wheel='alloy5x2', grille=(0.55, 0.40, 0.86), intake=None, lamp='sedan', molding='trim_black', frame='trim_black', handle='paint'),
  'large': dict(L=5.035, W=1.88, Hb=1.46, WB=2.895, FO=0.97, tD=0.677, tW=0.245, rim=18, clear=0.15, hood=0.84, hood_x=0.40, nose_drop=0.10, nose_bot=0.31, tail_bot=0.39,
                belt=0.99, ws=1.66, rf=2.62, rr=3.66, bl=4.48, tail='sedan', deck=1.06, tumble=0.18, crown=0.035, rr_edge=0.085, rc=0.15, xB=2.82, cpw=0.26, rpf=0.64, rpr=0.50,
                arch=0.04, wheel='alloy10', grille=(0.62, 0.36, 0.88), intake=None, lamp='sedan', molding='chrome', frame='chrome', handle='chrome'),
  'suv': dict(L=4.63, W=1.865, Hb=1.625, WB=2.755, FO=0.92, tD=0.739, tW=0.235, rim=18, clear=0.18, hood=0.98, hood_x=0.38, nose_drop=0.10, nose_bot=0.40, tail_bot=0.46,
              belt=1.09, ws=1.50, rf=2.22, rr=4.32, bl=4.52, tail='suv', tumble=0.15, crown=0.03, rr_edge=0.08, rc=0.12, xB=2.55, xC=3.47, dpw=0.20, rpf=0.56, rpr=0.36,
              arch=0.055, wheel='alloy5s', grille=(0.42, 0.42, 0.93), intake=(0.48, 0.10, 0.24), lamp='suv', molding='trim_black', frame='trim_black', handle='paint', rails=True, clad=True),
  'suv_l': dict(L=4.81, W=1.90, Hb=1.655, WB=2.815, FO=0.94, tD=0.741, tW=0.235, rim=19, clear=0.18, hood=1.01, hood_x=0.39, nose_drop=0.10, nose_bot=0.41, tail_bot=0.47,
                belt=1.12, ws=1.56, rf=2.32, rr=4.50, bl=4.71, tail='suv', tumble=0.15, crown=0.03, rr_edge=0.08, rc=0.12, xB=2.64, xC=3.60, dpw=0.21, rpf=0.58, rpr=0.36,
                arch=0.055, wheel='alloy10', grille=(0.46, 0.40, 0.93), intake=(0.50, 0.10, 0.24), lamp='suv', molding='chrome', frame='trim_black', handle='paint', rails=True, clad=True),
}

class Acc:   # 메시 모음: 꼭짓점 + (면, 재질 이름)
  def __init__(s): s.V = []; s.F = []
  def v(s, p): s.V.append(Vector(p)); return len(s.V) - 1
  def f(s, idx, m): s.F.append((tuple(idx), m))
  def obj(s, name, lod=2, sharp=35, recalc=False):
    me = bpy.data.meshes.new(name); mats = []
    for _, m in s.F:
      if m not in mats: mats.append(m)
    me.from_pydata([tuple(v) for v in s.V], [], [f for f, _ in s.F]); me.update()
    for m in mats: me.materials.append(mat(m))
    for i, (_, m) in enumerate(s.F): me.polygons[i].material_index = mats.index(m)
    if recalc:
      bm = bmesh.new(); bm.from_mesh(me); bmesh.ops.recalc_face_normals(bm, faces=bm.faces); bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new(name, me); bpy.context.collection.objects.link(o); o['lod'] = lod; o['sharp'] = sharp
    return o

def finish(o):
  me = o.data
  me.shade_smooth()
  try: me.set_sharp_from_angle(angle=math.radians(o.get('sharp', 35)))
  except Exception as e: print('sharp', e)

def apply_mods(o):
  dg = bpy.context.evaluated_depsgraph_get(); ev = o.evaluated_get(dg)
  me = bpy.data.meshes.new_from_object(ev); old = o.data
  o.modifiers.clear(); o.data = me; bpy.data.meshes.remove(old)

def bvh_of(objs):
  V, P = [], []
  for o in objs:
    b = len(V); V += [o.matrix_world @ v.co for v in o.data.vertices]; P += [[b + i for i in p.vertices] for p in o.data.polygons]
  return BVHTree.FromPolygons(V, P)

def catmull(pts, k):
  out = []; n = len(pts)
  for i in range(n - 1):
    p0, p1, p2, p3 = pts[max(i - 1, 0)], pts[i], pts[i + 1], pts[min(i + 2, n - 1)]
    for s in range(k):
      t = s / k; t2 = t * t; t3 = t2 * t
      out.append(tuple(0.5 * (2 * p1[c] + (-p0[c] + p2[c]) * t + (2 * p0[c] - 5 * p1[c] + 4 * p2[c] - p3[c]) * t2 + (-p0[c] + 3 * p1[c] - 3 * p2[c] + p3[c]) * t3) for c in range(2)))
  out.append(pts[-1]); return out

# 몸 단면 (u = y / 반폭, v = (z - 바닥) / (위 - 바닥)): 문턱 둥긂 -> 곧은 옆 -> 옆 캐릭터 선 (v 0.74 살짝 꺾임) -> 어깨 -> 왕관진 윗면
PROF = [(0, 0), (0.55, 0), (0.88, 0.012), (0.972, 0.06), (0.99, 0.16), (0.985, 0.24), (1.0, 0.42), (0.996, 0.64), (1.0, 0.715), (0.975, 0.75), (0.952, 0.84), (0.89, 0.92), (0.74, 0.975), (0.40, 0.996), (0, 1.0)]
HALF = catmull(PROF, 3)
RING = HALF + [(-u, v) for (u, v) in reversed(HALF[1:-1])]

def build(name):
  P = dict(SPECS[name]); L, W = P['L'], P['W']; P['RO'] = L - P['FO'] - P['WB']
  R = P['tD'] / 2; Rr = P['rim'] * 0.0254 / 2; hwt = P['tW'] / 2
  xa = [P['FO'], P['FO'] + P['WB']]; Ra = R + P['arch']; zac = R - 0.012 + 0.02   # 바퀴 집 반지름 / 가운데 높이
  belt, hood, ws = P['belt'], P['hood'], P['ws']
  objs = []

  def hw(xf):   # 평면 반폭 (앞 / 뒤 모서리 둥긂)
    pf = 0.80 + 0.20 * qcirc(xf / P['rpf']); pr = 0.83 + 0.17 * qcirc((L - xf) / P['rpr'])
    return W / 2 * min(pf, pr)
  def zt(xf):   # 아래 몸 윗선 (범퍼 -> 보닛 -> 창 아래 선 -> 트렁크 / 뒷문)
    hx = P['hood_x']
    if xf < hx: z = lerp(hood - P['nose_drop'], hood, math.sin(0.5 * math.pi * xf / hx))
    elif xf < ws: z = hood + (belt - hood) * ((xf - hx) / (ws - hx)) ** 1.3
    elif P['tail'] == 'sedan':
      b0 = P['bl'] - 0.4
      if xf < b0: z = belt
      elif xf < P['bl'] + 0.05: z = lerp(belt, P['deck'], sstep((xf - b0) / (P['bl'] + 0.05 - b0)))
      else: z = P['deck'] + 0.02 * sstep((xf - P['bl']) / (L - P['bl']))
      e = L - xf
      if e < 0.16: z -= 0.11 * (1 - qcirc(e / 0.16))
    else:
      z = belt + 0.01; e = L - xf
      if e < 0.12: z -= 0.09 * (1 - qcirc(e / 0.12))
    return z
  def zb(xf):
    c = P['clear']; f = sstep(xf / (P['FO'] * 0.85)); r = sstep((L - xf) / (P['RO'] * 0.85))
    return c + (P['nose_bot'] - c) * (1 - f) + (P['tail_bot'] - c) * (1 - r)

  # ---- 아래 몸 ----
  A = Acc(); N = 130; M = len(RING); rings = []
  for i in range(N + 1):
    xf = L * (0.5 - 0.5 * math.cos(math.pi * i / N))
    e = min(xf, L - xf); re_ = 0.13; s = qcirc(e / re_) if e < re_ else 1.0
    h = hw(xf) * lerp(0.84, 1, s); a, b = zb(xf), zt(xf); zc = (a + b) / 2; hh = (b - a) / 2 * lerp(0.80, 1, s); a, b = zc - hh, zc + hh
    rings.append([A.v((xf, u * h, a + v * (b - a))) for (u, v) in RING])
  for i in range(N):
    for j in range(M):
      k = (j + 1) % M; A.f((rings[i][j], rings[i + 1][j], rings[i + 1][k], rings[i][k]), 'paint')
  for i in (0, N):
    c = A.v(sum((A.V[q] for q in rings[i]), Vector()) / M)
    for j in range(M): A.f((c, rings[i][j], rings[i][(j + 1) % M]), 'paint')
  body = A.obj(name + '_body', recalc=True, sharp=50)
  # 바닥면은 '밑' 재질
  for p in body.data.polygons:
    if p.normal.z < -0.6 and p.center.z < 0.45: p.material_index = len(body.data.materials)
  body.data.materials.append(mat('under'))

  # 바퀴 집 불리언
  def cutter(acc, name_):
    o = acc.obj(name_, recalc=True); return o
  for x in xa:
    for sg in (1, -1):
      C = Acc(); n = 56; hwx = W / 2; y0, y1 = sg * (hwx - 0.30), sg * (hwx + 0.3)
      ring0 = [C.v((x + Ra * math.cos(2 * math.pi * k / n), y0, zac + Ra * math.sin(2 * math.pi * k / n))) for k in range(n)]
      ring1 = [C.v((x + Ra * math.cos(2 * math.pi * k / n), y1, zac + Ra * math.sin(2 * math.pi * k / n))) for k in range(n)]
      for k in range(n): C.f((ring0[k], ring0[(k + 1) % n], ring1[(k + 1) % n], ring1[k]), 'liner')
      C.f(tuple(ring0), 'liner'); C.f(tuple(reversed(ring1)), 'liner')
      co = cutter(C, 'cut'); md = body.modifiers.new('arch', 'BOOLEAN'); md.operation = 'DIFFERENCE'; md.object = co
      try: md.solver = 'EXACT'
      except Exception: pass
      try: md.material_mode = 'TRANSFER'
      except Exception: pass
      apply_mods(body); bpy.data.objects.remove(co)

  # ---- 그릴 / 아래 흡기 (앞에서 판 구멍 + 안에 가로살) ----
  bv0 = bvh_of([body])
  def front_x(y, z):
    h = bv0.ray_cast(Vector((-1, y, z)), Vector((1, 0, 0)), 5)
    return h[0].x if h[0] is not None else 0.0
  def rrect(gw, z0, z1, r, n=6, taper=0.0):
    pts = []
    for (cy, cz, a0) in ((gw - r, z1 - r, 0), (-gw + r, z1 - r, 90), (-gw + r * (1 + taper), z0 + r, 180), (gw - r * (1 + taper), z0 + r, 270)):
      for k in range(n + 1):
        a = math.radians(a0 + 90 * k / n); pts.append((cy + r * math.cos(a), cz + r * math.sin(a)))
    return pts
  details = Acc(); lamps = Acc(); trims = Acc()
  def slot(gw, z0, z1, bar_step, mt_bar):
    pts = rrect(gw, z0, z1, min(0.035, (z1 - z0) * 0.3))
    xc = max(front_x(0, (z0 + z1) / 2), front_x(gw * 0.95, (z0 + z1) / 2), front_x(gw * 0.95, z0 + 0.01), front_x(gw * 0.95, z1 - 0.01))
    xd = xc + 0.05
    C = Acc(); a = [C.v((-0.6, y, z)) for (y, z) in pts]; b = [C.v((xd, y, z)) for (y, z) in pts]; n = len(pts)
    for k in range(n): C.f((a[k], a[(k + 1) % n], b[(k + 1) % n], b[k]), 'grille_back')
    C.f(tuple(reversed(a)), 'grille_back'); C.f(tuple(b), 'grille_back')
    co = cutter(C, 'gcut'); md = body.modifiers.new('g', 'BOOLEAN'); md.operation = 'DIFFERENCE'; md.object = co
    try: md.solver = 'EXACT'
    except Exception: pass
    try: md.material_mode = 'TRANSFER'
    except Exception: pass
    apply_mods(body); bpy.data.objects.remove(co)
    z = z0 + bar_step * 0.6
    while z < z1 - bar_step * 0.4:   # 가로살 (두께 1 cm, 앞면은 구멍 가장자리보다 1.2 cm 안)
      w2 = gw - 0.012; xf0, xf1 = xc + 0.012, xd - 0.006
      q = [details.v(p) for p in ((xf0, -w2, z - 0.005), (xf0, w2, z - 0.005), (xf0, w2, z + 0.005), (xf0, -w2, z + 0.005),
                                    (xf1, -w2, z - 0.005), (xf1, w2, z - 0.005), (xf1, w2, z + 0.005), (xf1, -w2, z + 0.005))]
      for f in ((0, 3, 2, 1), (0, 1, 5, 4), (3, 7, 6, 2), (0, 4, 7, 3), (1, 2, 6, 5)): details.f([q[i] for i in f], mt_bar)
      z += bar_step
    return xc
  gw, gz0r, gz1r = P['grille']; gz0 = zb(0) + gz0r * (hood - zb(0)) * 0.5 if name in ('sedan', 'large') else hood - (1 - gz0r) * 0.6
  # 그릴 높이: 세단 = 범퍼 아래부터 보닛 아래 0.16 까지 넓게, 경차 / SUV = 등 사이 높은 그릴
  zn = hood - P['nose_drop']   # 코 끝 윗선 높이
  if P['tail'] == 'sedan': gz0, gz1 = zb(0) + 0.10, zn - 0.09
  elif name == 'compact': gz0, gz1 = zn - 0.13, zn - 0.03
  else: gz0, gz1 = zn - 0.22, zn + 0.0
  xg = slot(gw * W / 2, gz0, gz1, 0.034 if P['tail'] == 'sedan' else 0.045, 'grille')
  if P['intake']:
    iw, iz0, iz1 = P['intake']; slot(iw * W / 2, zb(0) + iz0, zb(0) + iz1, 0.03, 'plastic_black')
  finish(body); objs.append(body)

  # ---- 캐빈 ----
  wb = 0.84 * W / 2; wtop = wb - P['tumble']; rre = P['rr_edge']; zedge = P['Hb'] - P['crown']; zf1 = zedge - rre; zg1 = zf1 - 0.03; zg0 = belt + 0.025
  rows = [(belt - 0.07, 0, 'buried'), (belt, 0, 'molding'), (zg0, 0, 'glass')]
  for k in range(1, 6): rows.append((zg0 + (zg1 - zg0) * k / 6, 0, 'glass'))
  rows.append((zg1, 0, 'frame')); rows.append((zf1, 0, 'roof'))
  for th in (30, 55, 75, 90): rows.append((zf1 + rre * math.sin(math.radians(th)), rre * (1 - math.cos(math.radians(th))), 'roof'))
  nk = 7
  for k in range(1, nk + 1):
    d = rre + (wtop - rre - 0.05) * (k / nk) ** 1.25
    rows.append((zedge + P['crown'] * (1 - ((wtop - d) / wtop) ** 2), d, 'roof'))
  suv = P['tail'] == 'suv'
  SIDE = [('fwin', 7), ('bpil', 1), ('rwin', 6), ('cblk', 1), ('qwin', 3), ('dpil', 2)] if suv else [('fwin', 7), ('bpil', 1), ('rwin', 6), ('cpil', 3)]
  nF, nA, nC, nR = 10, 4, 5, 10
  top_fr = None
  def half_ring(z, d):
    nonlocal top_fr
    t = clamp((z - belt) / (zedge - belt)); sh = 1 - d / wtop
    xF0, xR0 = lerp(ws, P['rf'], t ** 0.95), lerp(P['bl'], P['rr'], t)
    mid = (P['rf'] + P['rr']) / 2
    if d > 0: xF0, xR0 = mid + (P['rf'] - mid) * sh, mid + (P['rr'] - mid) * sh
    w = (wb - P['tumble'] * t ** 1.2) if d == 0 else wtop * sh
    rk = clamp(d / max(rre, 1e-3))   # 지붕으로 갈수록 평면 모서리 둥긂 크게
    ra, rc = max(lerp(0.07, 0.16, rk) * sh, 0.004), max(lerp(P['rc'], P['rc'] + 0.06, rk) * sh, 0.004)
    bowF, bowR, bowS = 0.12 * (1 - 0.35 * t) * sh, 0.09 * sh, 0.012 * sh
    pts = []   # (x, y, 이 점에서 시작하는 변의 이름)
    ycF = w - ra
    for k in range(nF + 1):
      y = ycF * k / nF; pts.append([xF0 - bowF * (1 - (y / ycF) ** 2), y, 'ws' if k < nF - 1 else 'wsfrit'])
    pts[-1][2] = 'apil'
    for k in range(1, nA + 1):
      a = math.radians(180 - 90 * k / nA); pts.append([xF0 + ra + ra * math.cos(a), w - ra + ra * math.sin(a), 'apil'])
    xs, xe = xF0 + ra, xR0 - rc
    if d == 0 and z <= zg1 + 1e-6:
      xb = P['xB'] - 0.05 * t; bw = 0.075
      bp = [xs, xb - bw / 2, xb + bw / 2] + ([P['xC'] - 0.035, P['xC'] + 0.035, xe - P['dpw']] if suv else [xe - P['cpw']]) + [xe]
      for i in range(1, len(bp)): bp[i] = max(bp[i], bp[i - 1] + 0.012)
      for i in range(len(bp) - 2, -1, -1): bp[i] = min(bp[i], bp[i + 1] - 0.012)
      fr = [(b - xs) / (xe - xs) for b in bp]
      if z >= zg1 - 1e-6: top_fr = fr
    else:
      fr = top_fr; bp = [xs + f * (xe - xs) for f in fr]
    pts[-1][2] = SIDE[0][0]
    for si, (lab, cnt) in enumerate(SIDE):
      for k in range(1, cnt + 1):
        x = lerp(bp[si], bp[si + 1], k / cnt); y = w + bowS * math.sin(math.pi * clamp((x - xs) / max(xe - xs, 1e-3)))
        nxt = lab if k < cnt else (SIDE[si + 1][0] if si + 1 < len(SIDE) else ('dpil' if suv else 'cpil'))
        pts.append([x, y, nxt])
    for k in range(1, nC + 1):
      a = math.radians(90 - 90 * k / nC); pts.append([xR0 - rc + rc * math.cos(a), w - rc + rc * math.sin(a), 'dpil' if suv else 'cpil'])
    pts[-1][2] = 'blfrit'; ycR = w - rc
    for k in range(1, nR + 1):
      y = ycR * (1 - k / nR); pts.append([xR0 + bowR * (1 - (y / ycR) ** 2), y, 'bl'])
    if z < belt + 0.03:   # 몸 안으로 (평면 모서리)
      for p in pts:
        p[0] = clamp(p[0], 0.05, L - 0.05); p[1] = min(p[1], 0.84 * hw(p[0]))
    return pts
  C = Acc(); R2 = []; labs = None
  for (z, d, band) in rows:
    hp = half_ring(z, d); n = len(hp)
    full = [(x, y) for x, y, _ in hp] + [(x, -y) for x, y, _ in reversed(hp[1:-1])]
    if labs is None:
      Lh = [lab for _, _, lab in hp[:-1]]; labs = Lh + list(reversed(Lh))
    R2.append([C.v((x, y, z)) for x, y in full])
  def cab_mat(band, lab):
    if band in ('buried', 'roof'): return 'paint'
    if band == 'molding':
      if lab in ('ws', 'wsfrit'): return 'cowl'
      if lab in ('bl', 'blfrit'): return 'frit'
      if lab in ('apil', 'cpil', 'dpil'): return 'paint'
      return P['molding']
    if band == 'glass':
      return {'ws': 'glass_front', 'wsfrit': 'frit', 'bl': 'glass_rear', 'blfrit': 'frit', 'apil': 'paint', 'cpil': 'paint', 'dpil': 'paint', 'bpil': 'trim_black',
              'cblk': 'trim_black', 'fwin': 'glass_side', 'rwin': 'glass_side', 'qwin': 'glass_side'}[lab]
    if lab in ('ws', 'wsfrit', 'bl', 'blfrit'): return 'frit'
    if lab in ('apil', 'cpil', 'dpil'): return 'paint'
    return P['frame']
  Mr = len(R2[0])
  for i in range(len(rows) - 1):
    for j in range(Mr):
      k = (j + 1) % Mr; C.f((R2[i][j], R2[i][k], R2[i + 1][k], R2[i + 1][j]), cab_mat(rows[i][2], labs[j]))
  c = C.v(sum((C.V[q] for q in R2[-1]), Vector()) / Mr)
  for j in range(Mr): C.f((R2[-1][j], R2[-1][(j + 1) % Mr], c), 'paint')
  cab = C.obj(name + '_cabin', sharp=40)
  # 바깥쪽 법선: 캐빈은 열린 껍데기라 가운데에서 바깥으로 맞춤
  cen = Vector(((P['rf'] + P['rr']) / 2, 0, belt))
  # 간단히: 한 면 (지붕 가운데 위) 법선이 아래면 전체 뒤집기
  top = max(cab.data.polygons, key=lambda p: p.center.z)
  if top.normal.z < 0:
    bm = bmesh.new(); bm.from_mesh(cab.data); bmesh.ops.reverse_faces(bm, faces=bm.faces); bm.to_mesh(cab.data); bm.free()
  finish(cab); objs.append(cab)

  bv = bvh_of([body, cab])
  # ---- 투영 판 ----
  def proj(acc, fn, nu, nv, off, m):
    G = [[None] * (nu + 1) for _ in range(nv + 1)]
    for j in range(nv + 1):
      for i in range(nu + 1):
        o, dv = fn(i / nu, j / nv); h = bv.ray_cast(Vector(o), Vector(dv).normalized(), 6)
        if h[0] is not None: G[j][i] = acc.v(h[0] + h[1] * off)
    for j in range(nv):
      for i in range(nu):
        q = (G[j][i], G[j][i + 1], G[j + 1][i + 1], G[j + 1][i])
        if None not in q: acc.f(q, m)
  def side(fn2, nu, nv, off, m, sides=(1, -1)):   # fn2(u, v) -> (x, z), 옆에서
    for sg in sides: proj(details if m == 'seam' else trims, lambda u, v, sg=sg: ((fn2(u, v)[0], sg * 3, fn2(u, v)[1]), (0, -sg, 0)), nu, nv, off, m)
  def strip(path, wdt, m, sides=(1, -1), off=0.0015, acc=None):   # 옆 선 (x, z) 목록 -> 폭 wdt 띠
    pts = catmull(path, 6) if len(path) > 2 else [path[0], path[1]]
    if len(path) == 2: pts = [(lerp(path[0][0], path[1][0], k / 8), lerp(path[0][1], path[1][1], k / 8)) for k in range(9)]
    nrm = []
    for k in range(len(pts)):
      a, b = pts[max(k - 1, 0)], pts[min(k + 1, len(pts) - 1)]; tx, tz = b[0] - a[0], b[1] - a[1]; l = math.hypot(tx, tz) or 1; nrm.append((-tz / l, tx / l))
    for sg in sides:
      def fn(u, v, sg=sg):
        k = min(int(round(v * (len(pts) - 1))), len(pts) - 1); x, z = pts[k]; nx, nz = nrm[k]; s_ = (u - 0.5) * wdt
        return (x + nx * s_, sg * 3, z + nz * s_), (0, -sg, 0)
      proj(acc or details, fn, 1, len(pts) - 1, off, m)
  zsill = P['clear'] + 0.08
  xfa = xa[0] + Ra + 0.06; xra = xa[1]
  # 문틈 (앞문 앞 / B 기둥 / 뒷문 뒤 + 뒷바퀴 집 둘레 / 문턱)
  strip([(ws + 0.03, belt - 0.01), (max(ws - 0.05, xfa + 0.12), (belt + zsill) / 2 + 0.05), (xfa + 0.03, zsill + 0.03)], 0.005, 'seam')
  xb0 = P['xB']; strip([(xb0 + 0.01, belt - 0.01), (xb0 + 0.02, zsill)], 0.005, 'seam')
  xrd = (P['xC'] if suv else (P['bl'] - P['cpw'] - (0.15 if P['tail'] == 'sedan' else 0.02)))
  Rs = Ra + 0.035; ths = math.acos(clamp((xrd - xra) / Rs, -0.9, 0.9))
  path = [(xrd, belt - 0.01), (xrd, zac + Rs * math.sin(ths) + 0.02)] + [(xra + Rs * math.cos(a), zac + Rs * math.sin(a)) for a in [lerp(ths, math.radians(178), k / 6) for k in range(7)]] + [(xra - Rs, zsill)]
  strip(path, 0.005, 'seam')
  strip([(xfa + 0.03, zsill), (xra - Rs, zsill)], 0.004, 'seam')
  # 주유구 (한쪽)
  fx, fz = xra + 0.32 if not suv else xra + 0.30, belt - 0.17; s_ = 0.085
  for (a, b) in (((fx - s_, fz - s_), (fx + s_, fz - s_)), ((fx + s_, fz - s_), (fx + s_, fz + s_)), ((fx + s_, fz + s_), (fx - s_, fz + s_)), ((fx - s_, fz + s_), (fx - s_, fz - s_))):
    strip([a, b], 0.004, 'seam', sides=(-1,))
  # 보닛 / 트렁크 / 뒷문 선 (위 / 뒤에서)
  def top_line(p0, p1, wdt=0.005):   # (x, y) 위에서
    def fn(u, v):
      x = lerp(p0[0], p1[0], v); y = lerp(p0[1], p1[1], v); dx, dy = p1[0] - p0[0], p1[1] - p0[1]; l = math.hypot(dx, dy) or 1
      s_ = (u - 0.5) * wdt; return (x - dy / l * s_, y + dx / l * s_, 3), (0, 0, -1)
    proj(details, fn, 1, 12, 0.0015, 'seam')
  hx = P['hood_x']
  for sg in (1, -1): top_line((hx * 0.55, sg * hw(hx) * 0.74), (ws - 0.13, sg * hw(ws) * 0.80))
  top_line((hx * 0.55, -hw(hx) * 0.74), (hx * 0.55, hw(hx) * 0.74))
  def back_line(p0, p1, wdt=0.005):   # 뒤에서 (y, z)
    def fn(u, v):
      y = lerp(p0[0], p1[0], v); z = lerp(p0[1], p1[1], v); dy, dz = p1[0] - p0[0], p1[1] - p0[1]; l = math.hypot(dy, dz) or 1
      s_ = (u - 0.5) * wdt; return (L + 1, y - dz / l * s_, z + dy / l * s_), (-1, 0, 0)
    proj(details, fn, 1, 12, 0.0015, 'seam')
  if P['tail'] == 'sedan':
    for sg in (1, -1): top_line((P['bl'] + 0.07, sg * hw(P['bl']) * 0.80), (L - 0.06, sg * hw(L - 0.06) * 0.80))
    top_line((P['bl'] + 0.07, -hw(P['bl']) * 0.80), (P['bl'] + 0.07, hw(P['bl']) * 0.80))
    zl = P['deck'] - 0.19; back_line((-hw(L) * 0.78, zl), (hw(L) * 0.78, zl))
  else:
    zl = zb(L) + 0.30; yl = hw(L - 0.1) * 0.74
    back_line((-yl, zl), (yl, zl))
    for sg in (1, -1): back_line((sg * yl, zl), (sg * yl * 0.97, belt + 0.02))
  # 카울 (앞유리 밑 검은 판) + 와이퍼
  def cowl_fn(u, v): return (lerp(ws - 0.13, ws + 0.01, v), lerp(-0.84, 0.84, u) * wb, 3), (0, 0, -1)
  proj(trims, cowl_fn, 16, 3, 0.004, 'cowl')
  for (y0, y1) in ((-0.62 * wb, 0.05 * wb), (0.05 * wb, 0.80 * wb)):
    p0 = bv.ray_cast(Vector((ws - 0.03, y0, 3)), Vector((0, 0, -1)), 6)[0]; p1 = bv.ray_cast(Vector((ws + 0.06, y1, 3)), Vector((0, 0, -1)), 6)[0]
    if p0 is None or p1 is None: continue
    p0 = p0 + Vector((0, 0, 0.012)); p1 = p1 + Vector((0, 0, 0.012)); ax = (p1 - p0).normalized(); up = Vector((0, 0, 1)); sd = ax.cross(up).normalized() * 0.008; uu = sd.cross(ax).normalized() * 0.009
    q = [details.v(p) for p in (p0 - sd - uu, p0 + sd - uu, p0 + sd + uu, p0 - sd + uu, p1 - sd - uu, p1 + sd - uu, p1 + sd + uu, p1 - sd + uu)]
    for f in ((0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)): details.f([q[i] for i in f], 'plastic_black')

  # ---- 등 ----
  def front_patch(y0, y1, zl0, zl1, nu, nv, off, m, v0=0.0, v1=1.0, u0=0.0, u1=1.0):
    for sg in (1, -1):
      def fn(u, v, sg=sg):
        uu = lerp(u0, u1, u); vv = lerp(v0, v1, v); y = lerp(y0, y1, uu); z = lerp(zl0(uu), zl1(uu), vv)
        return (-1, sg * y, z), (1, 0, 0)
      proj(lamps, fn, nu, nv, off, m)
  def rear_patch(y0, y1, zl0, zl1, nu, nv, off, m):
    for sg in (1, -1):
      def fn(u, v, sg=sg):
        y = lerp(y0, y1, u); z = lerp(zl0(u), zl1(u), v); return (L + 1, sg * y, z), (-1, 0, 0)
      proj(lamps, fn, nu, nv, off, m)
  hwf = W / 2
  if P['lamp'] == 'suv':   # 위 가는 주간등 + 아래 큰 등
    front_patch(0.30 * hwf, 0.95 * hwf, lambda u: zn + 0.035 + 0.02 * u, lambda u: zn + 0.065 + 0.025 * u, 20, 2, 0.004, 'lamp_drl')
    front_patch(0.52 * hwf, 0.93 * hwf, lambda u: zn - 0.19, lambda u: zn - 0.05 + 0.02 * u, 12, 6, 0.004, 'lamp_head')
    front_patch(0.52 * hwf, 0.93 * hwf, lambda u: zn - 0.19, lambda u: zn - 0.05 + 0.02 * u, 4, 2, 0.006, 'lamp_amber', v0=0.0, v1=0.25, u0=0.7, u1=1.0)
  else:
    yi = 0.40 if P['tail'] == 'sedan' else 0.36
    front_patch(yi * hwf, 0.93 * hwf, lambda u: zn - 0.085 + 0.05 * u ** 1.5, lambda u: zn + 0.05 + 0.035 * u, 18, 6, 0.004, 'lamp_head')
    front_patch(yi * hwf, 0.93 * hwf, lambda u: zn - 0.085 + 0.05 * u ** 1.5, lambda u: zn + 0.05 + 0.035 * u, 18, 1, 0.006, 'lamp_drl', v0=0.72, v1=0.86, u0=0.03, u1=0.97)
    front_patch(yi * hwf, 0.93 * hwf, lambda u: zn - 0.085 + 0.05 * u ** 1.5, lambda u: zn + 0.05 + 0.035 * u, 4, 2, 0.006, 'lamp_amber', v0=0.05, v1=0.35, u0=0.78, u1=0.97)
  if P['tail'] == 'sedan':
    dk = P['deck']; rear_patch(0.40 * hwf, 0.99 * hwf, lambda u: dk - 0.15 + 0.02 * u, lambda u: dk - 0.045, 18, 5, 0.004, 'lamp_tail')
    for sg in (1, -1): proj(lamps, lambda u, v, sg=sg: ((lerp(L - 0.30, L - 0.02, u), sg * 3, lerp(dk - 0.15, dk - 0.045, v)), (0, -sg, 0)), 8, 4, 0.004, 'lamp_tail')
  else:
    z0t, z1t = (belt - 0.22, belt + 0.10) if suv else (belt - 0.26, belt - 0.01)
    rear_patch(0.62 * hwf, 0.99 * hwf, lambda u: z0t, lambda u: z1t, 10, 8, 0.004, 'lamp_tail')
    for sg in (1, -1): proj(lamps, lambda u, v, sg=sg: ((lerp(L - 0.22, L - 0.02, u), sg * 3, lerp(z0t, z1t, v)), (0, -sg, 0)), 6, 6, 0.004, 'lamp_tail')
  rear_patch(0.72 * hwf, 0.92 * hwf, lambda u: zb(L) + 0.10, lambda u: zb(L) + 0.13, 6, 1, 0.004, 'lamp_tail')   # 범퍼 반사기
  # 앞 / 뒤 범퍼 아래 검은 띠, SUV 클래딩 + 바퀴 집 몰딩 + 은색 하부 판
  front_patch(0.0, 0.92 * hwf, lambda u: zb(0) - 0.02, lambda u: zb(0) + 0.05, 14, 2, 0.003, 'plastic_black')
  rear_patch(0.0, 0.95 * hwf, lambda u: zb(L) - 0.02, lambda u: zb(L) + 0.06, 14, 2, 0.003, 'plastic_black')
  if P.get('clad'):
    side(lambda u, v: (lerp(xa[0] + Ra * 0.8, xa[1] - Ra * 0.8, u), lerp(P['clear'] - 0.03, P['clear'] + 0.15, v)), 24, 3, 0.004, 'plastic_black')
    for x in xa:
      side(lambda u, v, x=x: (x + (Ra + lerp(-0.005, 0.07, v)) * math.cos(math.radians(lerp(-12, 192, u))), zac + (Ra + lerp(-0.005, 0.07, v)) * math.sin(math.radians(lerp(-12, 192, u)))), 30, 2, 0.006, 'plastic_black')
    front_patch(0.0, 0.40 * hwf, lambda u: zb(0) + 0.0, lambda u: zb(0) + 0.07, 8, 2, 0.006, 'rim')
  # 번호판 (520 x 110 mm) + 글자 자리
  def plate(front):
    zc = (zb(0) + 0.20 if P['tail'] == 'sedan' else zb(0) + 0.27) if front else ((P['deck'] - 0.30) if P['tail'] == 'sedan' else zb(L) + 0.43)
    xs_ = []
    for y in (-0.27, 0.27, 0.0):
      for z in (zc - 0.06, zc + 0.06):
        h = bv.ray_cast(Vector((-1 if front else L + 1, y, z)), Vector((1 if front else -1, 0, 0)), 6)[0]
        if h is not None: xs_.append(h.x)
    if not xs_: return
    x = (min(xs_) - 0.012) if front else (max(xs_) + 0.012); sgn = -1 if front else 1
    q = [details.v((x + sgn * dd, y, z)) for dd in (0, -0.01) for (y, z) in ((-0.26, zc - 0.055), (0.26, zc - 0.055), (0.26, zc + 0.055), (-0.26, zc + 0.055))]
    fr = (0, 1, 2, 3) if not front else (3, 2, 1, 0)
    details.f([q[i] for i in fr], 'plate')
    for f in ((0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)): details.f([q[i] for i in (f if front else tuple(reversed(f)))], 'plate')
    xt = x + sgn * 0.0008
    # 글자: 새 번호판 꼴 '12가 3456' (숫자 = 7 획, 획 굵기 8 mm, 글자 42 x 72 mm). 꽉 찬 상자는 멀리서 이빨처럼 보였음
    SEG = {'a': (0, 1, 1, 1), 'b': (1, 0.5, 1, 1), 'c': (1, 0, 1, 0.5), 'd': (0, 0, 1, 0), 'e': (0, 0, 0, 0.5), 'f': (0, 0.5, 0, 1), 'g': (0, 0.5, 1, 0.5)}
    DIG = {'0': 'abcdef', '1': 'bc', '2': 'abged', '3': 'abgcd', '4': 'fgbc', '5': 'afgcd', '6': 'afgedc', '7': 'abc', '8': 'abcdefg', '9': 'abfgcd'}
    num = '%02d' % (sum(map(ord, name)) % 89 + 10) + 'K' + '%04d' % ((sum(map(ord, name)) * 7919) % 9000 + 1000)
    def stroke(y0, z0, y1, z1):
      if front: y0, y1 = -y0, -y1   # 앞에서 보면 +y 가 왼쪽
      t = 0.004; ya, yb, za, zb_ = min(y0, y1) - t, max(y0, y1) + t, min(z0, z1) - t, max(z0, z1) + t
      g = [details.v((xt, yy, zz)) for (yy, zz) in ((ya, za), (yb, za), (yb, zb_), (ya, zb_))]
      details.f(g if not front else list(reversed(g)), 'plate_text')
    for k, (yy, ch) in enumerate(zip((-0.205, -0.15, -0.075, 0.0, 0.065, 0.13, 0.195), num)):
      cw, chh = 0.034, 0.064; y0c, z0c = yy - cw / 2, zc - chh / 2
      if ch == 'K':   # '가' 어림: ㄱ + ㅏ
        stroke(y0c, z0c + chh, y0c + cw * 0.5, z0c + chh); stroke(y0c + cw * 0.5, z0c + chh, y0c + cw * 0.3, z0c + chh * 0.2)
        stroke(y0c + cw * 0.85, z0c, y0c + cw * 0.85, z0c + chh); stroke(y0c + cw * 0.85, z0c + chh * 0.5, y0c + cw * 1.1, z0c + chh * 0.5)
        continue
      for sg_ in DIG[ch]:
        a0, b0, a1, b1 = SEG[sg_]; stroke(y0c + a0 * cw, z0c + b0 * chh, y0c + a1 * cw, z0c + b1 * chh)
  plate(True); plate(False)
  # 손잡이 (매끈한 알약꼴) + 거울
  def place_blob(center, nrm, sx, sy, sz, m, acc, flat_back=None):
    xax = (Vector((1, 0, 0)) - nrm * nrm.x).normalized(); zax = nrm.cross(xax).normalized()
    nu, nv = 16, 8; G = []
    for j in range(nv + 1):
      ph = math.pi * j / nv - math.pi / 2; row = []
      for i in range(nu):
        th = 2 * math.pi * i / nu; lx, ly, lz = math.cos(ph) * math.cos(th), math.cos(ph) * math.sin(th), math.sin(ph)
        if flat_back is not None and lx > flat_back: lx = flat_back
        row.append(acc.v(center + xax * (lx * sx) + nrm * (ly * sy) + zax * (lz * sz)))
      G.append(row)
    for j in range(nv):
      for i in range(nu): acc.f((G[j][i], G[j][(i + 1) % nu], G[j + 1][(i + 1) % nu], G[j + 1][i]), m)
  hand = Acc()
  for x in (xb0 - 0.32, xrd - 0.30):
    for sg in (1, -1):
      h = bv.ray_cast(Vector((x, sg * 3, belt - 0.075)), Vector((0, -sg, 0)), 6)
      if h[0] is not None: place_blob(h[0] + h[1] * 0.004, h[1], 0.12, 0.012, 0.017, P['handle'], hand)
  mirr = Acc()
  xm, zm = ws + 0.20, belt + 0.06
  for sg in (1, -1):
    h = bv.ray_cast(Vector((xm, sg * 3, belt - 0.04)), Vector((0, -sg, 0)), 6)
    if h[0] is None: continue
    yd = h[0].y; cy = yd + sg * 0.17; cen_ = Vector((xm + 0.02, cy, zm))
    # 몸 칠 껍데기: 뒤 (차 뒤쪽 = +x) 를 잘라 평평하게, 거울 유리 붙임
    nrm = Vector((0, sg, 0)); base = len(mirr.V)
    G = []; nu, nv = 18, 10
    for j in range(nv + 1):
      ph = math.pi * j / nv - math.pi / 2; row = []
      for i in range(nu):
        th = 2 * math.pi * i / nu; lx, ly, lz = math.cos(ph) * math.cos(th), math.cos(ph) * math.sin(th), math.sin(ph)
        lx = min(lx, 0.25); row.append(mirr.v(cen_ + Vector((lx * 0.085, ly * 0.125, lz * 0.07))))
      G.append(row)
    for j in range(nv):
      for i in range(nu):
        cx = (mirr.V[G[j][i]].x + mirr.V[G[j + 1][(i + 1) % nu]].x) / 2
        mirr.f((G[j][i], G[j][(i + 1) % nu], G[j + 1][(i + 1) % nu], G[j + 1][i]), 'paint')
    gc = cen_ + Vector((0.25 * 0.085 + 0.0015, 0, 0)); ring_ = [mirr.v(gc + Vector((0, 0.112 * math.cos(2 * math.pi * k / 20), 0.060 * math.sin(2 * math.pi * k / 20)))) for k in range(20)]
    cg = mirr.v(gc)
    for k in range(20): mirr.f((cg, ring_[k], ring_[(k + 1) % 20]), 'mirror_glass')
    # 팔
    y0_, y1_ = yd - sg * 0.01, cy - sg * 0.08; xa0, xa1, za0, za1 = xm - 0.01, xm + 0.05, zm - 0.045, zm - 0.01
    q = [mirr.v((xx, yy, zz)) for yy in (y0_, y1_) for (xx, zz) in ((xa0, za0), (xa1, za0), (xa1, za1), (xa0, za1))]
    for f in ((0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)): mirr.f([q[i] for i in f], 'plastic_black')
  # 지붕: 상어 지느러미 안테나, SUV 지붕 레일, 해치 / SUV 지붕 끝 날개
  roof = Acc()
  def roof_z(x, y):
    h = bv.ray_cast(Vector((x, y, 3)), Vector((0, 0, -1)), 6)[0]; return h.z if h is not None else P['Hb']
  xa_ = P['rr'] - 0.18; z0a = roof_z(xa_, 0)
  # 상어 지느러미 안테나: 길이 0.17, 키 0.065, 밑 폭 0.07 -> 위 0.012 (옆에서 둥근 등)
  nfin = 8; FR = []
  for k in range(nfin + 1):
    t = k / nfin; x = xa_ - 0.10 + 0.17 * t; hgt = 0.065 * math.sin(math.pi * min(1.0, t * 1.25) / 2) ** 0.8 * (1 - 0.15 * t)
    FR.append([roof.v((x, yy, z0a - 0.004 + zz)) for (yy, zz) in ((-0.035, 0), (-0.006, hgt), (0.006, hgt), (0.035, 0))])
  for k in range(nfin):
    for e in range(3): roof.f((FR[k][e], FR[k][e + 1], FR[k + 1][e + 1], FR[k + 1][e]), 'paint')
  roof.f(tuple(reversed(FR[0])), 'paint'); roof.f(tuple(FR[-1]), 'paint')
  if P.get('rails'):
    for sg in (1, -1):
      yr = sg * (wtop - 0.07); xs0, xs1 = P['rf'] + 0.12, P['rr'] - 0.06; n = 14; G = []
      for k in range(n + 1):
        x = lerp(xs0, xs1, k / n); z = roof_z(x, yr) + (0.045 if 0 < k < n else 0.012)
        G.append([roof.v((x, yr + a, z + b)) for (a, b) in ((-0.016, -0.012), (0.016, -0.012), (0.016, 0.012), (-0.016, 0.012))])
      for k in range(n):
        for e in range(4): roof.f((G[k][e], G[k + 1][e], G[k + 1][(e + 1) % 4], G[k][(e + 1) % 4]), 'rim_dark')
  if P['tail'] != 'sedan':
    zr = roof_z(P['rr'] - 0.05, 0); sp = [(P['rr'] - 0.10, zr - 0.005), (P['rr'] + 0.07, zr - 0.015), (P['rr'] + 0.07, zr - 0.035), (P['rr'] - 0.02, zr - 0.03)]
    q = [roof.v((x, y, z)) for y in (-(wtop - 0.04), wtop - 0.04) for (x, z) in sp]
    for f in ((0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)): roof.f([q[i] for i in f], 'paint')
    roof.f((q[0], q[1], q[2], q[3]), 'paint'); roof.f((q[7], q[6], q[5], q[4]), 'paint')
  # 앞 / 뒤 엠블럼 (크롬 타원)
  for front in (True, False):
    zc = (gz1 - 0.04) if front else ((P['deck'] - 0.10) if P['tail'] == 'sedan' else belt - 0.06)
    h = bv.ray_cast(Vector((-1 if front else L + 1, 0, zc)), Vector((1 if front else -1, 0, 0)), 6)
    if h[0] is None: continue
    x = (min(h[0].x, xg) - 0.008) if front else h[0].x + 0.006; c0 = details.v((x, 0, zc))
    rg = [details.v((x, 0.06 * math.cos(2 * math.pi * k / 16), zc + 0.03 * math.sin(2 * math.pi * k / 16))) for k in range(16)]
    for k in range(16): details.f((c0, rg[(k + 1) % 16], rg[k]) if front else (c0, rg[k], rg[(k + 1) % 16]), 'chrome')

  # ---- 바퀴 ----
  W1 = wheel(P, R, Rr, hwt)
  track = W / 2 - hwt - 0.03
  wacc = Acc()
  for x in xa:
    for sg in (1, -1):
      for (V_, F_) in (W1,):
        b = len(wacc.V)
        for v in V_:
          wacc.V.append(Vector((x + v.x * sg, sg * (track + v.y), R - 0.012 + v.z)))
        for (f, m) in F_: wacc.f([b + i for i in f], m)
  wh = wacc.obj(name + '_wheels', sharp=40); finish(wh); objs.append(wh)
  for acc, nm, lod in ((details, 'details', 0), (lamps, 'lamps', 2), (trims, 'trims', 1), (hand, 'handles', 0), (mirr, 'mirrors', 1), (roof, 'roof', 1)):
    if acc.F: o = acc.obj(name + '_' + nm, lod=lod, sharp=40); finish(o); objs.append(o)
  return P, objs

def wheel(P, R, Rr, hwt):
  # 바퀴 하나 (축 = y, 바깥 면 = +y, 가운데 원점). (꼭짓점 목록, [(면, 재질)])
  V, F = [], []
  def rev(prof, n, m, close=False):   # (r, y) 단면을 y 축 둘레로
    b = len(V)
    for k in range(n):
      a = 2 * math.pi * k / n
      for (r, y) in prof: V.append(Vector((r * math.cos(a), y, r * math.sin(a))))
    np_ = len(prof)
    for k in range(n):
      k2 = (k + 1) % n
      for i in range(np_ - 1):
        F.append(((b + k * np_ + i, b + k * np_ + i + 1, b + k2 * np_ + i + 1, b + k2 * np_ + i), m if isinstance(m, str) else m[i]))
  side = R - Rr
  sw = [(Rr + 0.004, hwt * 0.80), (Rr + 0.018, hwt * 0.93), (Rr + side * 0.35, hwt * 1.0), (Rr + side * 0.62, hwt * 0.99), (R - 0.028, hwt * 0.93), (R - 0.01, hwt * 0.84)]
  tread = []
  ys = [hwt * 0.80 - (hwt * 1.6) * k / 24 for k in range(25)]
  grooves = [hwt * g for g in (0.50, 0.17, -0.17, -0.50)]
  for y in ys:
    r = R - (0.009 if any(abs(y - g) < hwt * 0.035 for g in grooves) else 0.0); tread.append((r, y))
  prof = sw + tread + [(r, -y) for (r, y) in reversed(sw)]
  mats_ = ['rubber'] * (len(prof) - 1)
  rev(prof, 72, mats_)
  yo = hwt * 0.74   # 휠 바깥 면
  lip = [(Rr - 0.025, yo - 0.006), (Rr - 0.004, yo + 0.004), (Rr + 0.008, yo - 0.004), (Rr + 0.006, yo - 0.03), (Rr - 0.012, yo - 0.04), (Rr - 0.014, -hwt * 0.85), (Rr - 0.03, -hwt * 0.85)]
  rev(lip, 64, ['rim', 'rim', 'rim', 'rim_inner', 'rim_inner', 'rim_inner'])
  # 브레이크 원판 + 모자 + 캘리퍼
  dr = Rr - 0.045; yd = yo - 0.115
  rev([(0.09, yd + 0.035), (0.09, yd + 0.012), (dr, yd + 0.012), (dr, yd - 0.012), (0.09, yd - 0.012)], 40, ['brake', 'brake', 'brake', 'brake'])
  b = len(V); a0, a1 = math.radians(20), math.radians(75)
  for (r, y) in ((dr - 0.055, yd + 0.03), (dr + 0.012, yd + 0.03), (dr + 0.012, yd - 0.035), (dr - 0.055, yd - 0.035)):
    for k in range(7):
      a = lerp(a0, a1, k / 6); V.append(Vector((r * math.cos(a), y, r * math.sin(a))))
  for i in range(4):
    for k in range(6): F.append(((b + i * 7 + k, b + i * 7 + k + 1, b + ((i + 1) % 4) * 7 + k + 1, b + ((i + 1) % 4) * 7 + k), 'caliper'))
  # 스포크
  kind = P['wheel']
  rim_m = 'rim_dark' if kind == 'alloy5s' else 'rim'
  r0, r1 = 0.075, Rr - 0.012
  def spoke(a, wh, wr, th, m, dish=0.045):
    nseg = 5; rows = []
    for s in range(nseg + 1):
      t = s / nseg; r = lerp(r0, r1, t); w = lerp(wh, wr, t); y = yo - dish + dish * t ** 0.7 - 0.004
      c, sn = math.cos(a), math.sin(a); tx, tz = -sn, c
      rows.append([len(V) + q for q in range(4)])
      for (dw, dy) in ((-w / 2, 0), (w / 2, 0), (w / 2 * 0.8, -th), (-w / 2 * 0.8, -th)):
        V.append(Vector((r * c + tx * dw, y + dy, r * sn + tz * dw)))
    for s in range(nseg):
      for e in range(4): F.append(((rows[s][e], rows[s][(e + 1) % 4], rows[s + 1][(e + 1) % 4], rows[s + 1][e]), m))
  if kind == 'alloy5x2':
    for k in range(5):
      for d in (-1, 1): spoke(2 * math.pi * k / 5 + d * 0.11, 0.032, 0.026, 0.026, rim_m)
  elif kind == 'alloy10':
    for k in range(10): spoke(2 * math.pi * k / 10, 0.03, 0.022, 0.024, rim_m, dish=0.035)
  elif kind == 'alloy5s':
    for k in range(5): spoke(2 * math.pi * k / 5, 0.06, 0.05, 0.03, rim_m, dish=0.05)
  else:   # 철 휠 + 휠 커버 (경차): 넓은 원판 + 가는 살 12
    rev([(0.0, yo - 0.02), (Rr - 0.03, yo - 0.022), (Rr - 0.015, yo - 0.035)], 48, ['rim', 'rim'])
    for k in range(12): spoke(2 * math.pi * k / 12, 0.014, 0.018, 0.006, 'rim_inner', dish=0.012)
  # 허브 + 가운데 뚜껑 + 너트 다섯
  if kind != 'cap':
    rev([(0.0, yo - 0.035), (0.03, yo - 0.036), (0.085, yo - 0.05), (0.085, yo - 0.07)], 32, ['rim_dark', rim_m, rim_m])
    for k in range(5):
      a = 2 * math.pi * k / 5 + 0.3; cx, cz = 0.057 * math.cos(a), 0.057 * math.sin(a); b = len(V)
      for (y, rr) in ((yo - 0.05, 0.011), (yo - 0.032, 0.011), (yo - 0.030, 0.006)):
        for e in range(6): V.append(Vector((cx + rr * math.cos(e * math.pi / 3), y, cz + rr * math.sin(e * math.pi / 3))))
      for i in range(2):
        for e in range(6): F.append(((b + i * 6 + e, b + i * 6 + (e + 1) % 6, b + (i + 1) * 6 + (e + 1) % 6, b + (i + 1) * 6 + e), 'chrome'))
      F.append((tuple(b + 12 + e for e in range(6)), 'chrome'))
  # 바깥 = +y 면 기준으로 법선 맞춤은 Acc.obj 에서 하지 않음 (열린 껍데기): 재질은 양면 (엔진)
  return V, F

def export(objs, path, lod, ratio):
  sel = [o for o in objs if o.get('lod', 2) >= lod]
  bpy.ops.object.select_all(action='DESELECT'); cps = []
  for o in sel:
    c = o.copy(); c.data = o.data.copy(); bpy.context.collection.objects.link(c); cps.append(c)
  for c in cps: c.select_set(True)
  bpy.context.view_layer.objects.active = cps[0]
  bpy.ops.object.join(); j = bpy.context.view_layer.objects.active
  if ratio < 1:
    md = j.modifiers.new('dec', 'DECIMATE'); md.ratio = ratio; apply_mods(j); finish(j)
  bpy.ops.object.select_all(action='DESELECT'); j.select_set(True)
  bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_yup=True, export_apply=True)
  nt = sum(len(p.vertices) - 2 for p in j.data.polygons)
  bpy.data.objects.remove(j); return nt

bpy.ops.wm.read_factory_settings(use_empty=True)
names = ONLY or list(SPECS)
built = {}
for nm in names:
  P, objs = build(nm)
  for o in objs: o.data.transform(Matrix.Translation((-P['L'] / 2, 0, 0)))
  info = []
  for lod, ratio in ((0, 1.0), (1, 0.35), (2, 0.1)):
    info.append(export(objs, os.path.join(OUT, f'{nm}_l{lod}.glb'), lod, ratio))
  print('CAR', nm, 'tris l0/l1/l2', info)
  built[nm] = objs

if PREV:   # 작업대 미리보기 (원형을 옆으로 늘어놓고 앞 3/4, 뒤 3/4)
  sc = bpy.context.scene; off = 0.0
  for nm, objs in built.items():
    for o in objs: o.location.y = off
    off += 2.6
  sc.render.engine = 'BLENDER_WORKBENCH'; sh = sc.display.shading
  sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_shadows = True; sh.show_specular_highlight = True
  try: sh.show_cavity = True; sh.cavity_type = 'BOTH'
  except Exception: pass
  sc.render.resolution_x, sc.render.resolution_y = 1800, 700; sc.render.film_transparent = False
  w = bpy.data.worlds.new('w'); sc.world = w; w.color = (0.55, 0.6, 0.65)
  gp = bpy.data.meshes.new('g'); gp.from_pydata([(-8, -6, 0), (8, -6, 0), (8, 20, 0), (-8, 20, 0)], [], [(0, 1, 2, 3)]); g = bpy.data.objects.new('g', gp); sc.collection.objects.link(g)
  cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam; cam.data.lens = 40
  mid = Vector((0, off / 2 - 1.3, 0.7))
  for tag, pos in (('front', Vector((-7.5, -4.5, 2.2))), ('rear', Vector((7.5, -4.5, 2.2)))):
    cam.location = mid + pos; d = (mid - cam.location); cam.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    sc.render.filepath = PREV + '_' + tag + '.png'; bpy.ops.render.render(write_still=True)
  # 가까이 (세단 앞 / 옆)
  o0 = list(built.values())[min(1, len(built) - 1)]
  y0 = o0[0].location.y; mid = Vector((0, y0, 0.7))
  cam.location = mid + Vector((-3.2, -3.4, 0.9)); cam.rotation_euler = (mid - cam.location).to_track_quat('-Z', 'Y').to_euler()
  sc.render.filepath = PREV + '_close.png'; bpy.ops.render.render(write_still=True)
