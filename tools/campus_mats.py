# 캠퍼스 땅 타일 (sites/310 site/campus, recon/tools/campus_ground.py 출력) 재질 이름 -> 네이티브 재질 값 표.
#  반사율 순서: site spec/params.json GROUND.<이름>.albedo / <이름>_albedo / 특수 (stripe, pave, stair_slab, conc_lot) > index.json colors (면적 평균 sRGB, 자리 채움 #8a8a86 은 뺌) > 아래 FALLBACK (가정)
#  쓰는 법: python3 native/tools/campus_mats.py  -> native/data/campus/mats.json
import json, os
CG = os.path.expanduser('~/Downloads/CG'); S = CG + '/sites/310/live/site'
P = json.load(open(S + '/spec/params.json')).get('GROUND', {}); IDX = json.load(open(S + '/campus/index.json'))
names = sorted({k.split('|')[1] for k in IDX['caps']})
v = lambda x: x['v'] if isinstance(x, dict) and 'v' in x else x
def lin(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return [round(((x + 0.055) / 1.055) ** 2.4 if x > 0.04045 else x / 12.92, 4) for x in c]
# 재질 꼴 (질감 이름, 거칠기, kind): kind 1 = 절차 보도블록 줄눈
LOOK = {'asphalt': ('asphalt', 0.9, 0), 'kerb': ('granite', 0.6, 0), 'stone_wall': ('granite', 0.75, 0), 'granite_wall': ('granite', 0.7, 0), 'granite_slab_light': ('granite_slab', 0.7, 0),   # 12-02: 결 PavingStones128 (작은 여러 색 돌) -> 실사 화강 판석 (pano11757 az180 경사로), 알베도는 11-15 잰 값 그대로
        'paving': ('pavers', 0.85, 1), 'brick_walk': ('pavers', 0.85, 1), 'brick_plaza': ('brick', 0.85, 1), 'brick_pink': ('brick', 0.85, 1), 'paver_grey': ('pavers', 0.85, 1), 'paving_beige': ('pavers', 0.85, 1),
        'red_pave': ('brick', 0.85, 1), 'stripe_z01': ('concrete_slab', 0.8, 0), 'stripe_z03': ('concrete_slab', 0.8, 0), 'stripe_z08_boul': ('concrete_slab', 0.8, 0), 'stripe_z08_fc302': ('concrete_slab', 0.8, 0),
        'conc_lot': ('concrete', 0.9, 0), 'mass_conc': ('concrete', 0.9, 0), 'concrete_wall': ('concrete', 0.85, 0), 'wall': ('concrete', 0.85, 0), 'wedge_light': ('concrete_slab', 0.8, 0), 'ramp_green': ('concrete', 0.8, 0),
        'lawn': ('grass', 0.95, 0), 'forest_floor': ('soil', 0.95, 0), 'bare_soil': ('soil', 0.95, 0), 'soil': ('soil', 0.95, 0), 'shrub_bed': ('soil', 0.95, 0), 'topiary': ('grass', 0.9, 0),
        'planter_brick': ('brick', 0.85, 0), 'planter_stone': ('granite', 0.75, 0), 'rock': ('granite', 0.8, 0), 'stair': ('granite', 0.65, 0), 'deck_dark': ('track', 0.7, 0), 'black_iron': ('metal', 0.45, 0),
        'mark_white': ('concrete', 0.55, 0), 'mark_yellow': ('concrete', 0.55, 0), 'mark_tactile': ('concrete', 0.6, 0), 'water': ('', 0.02, 0)}
FALLBACK = {'lawn': [0.08, 0.125, 0.035], 'granite_slab_light': [0.36, 0.35, 0.33], 'mark_tactile': [0.45, 0.32, 0.04], 'soil': [0.2, 0.14, 0.1], 'concrete_wall': [0.3, 0.29, 0.27], 'ramp_green': [0.12, 0.2, 0.12], 'conc_lot': [0.29, 0.255, 0.2], 'bare_soil': [0.261, 0.1529, 0.1046]}
# site shaders/ground_mats.js SCAN_KIND 고정 색 (11-15 photo 세션이 VR pano11764 / 11742 등으로 맞춘 선형 값). params 다음, colors 보다 먼저
FIXED = {'paving': [0.094, 0.092, 0.087], 'paver_grey': [0.153, 0.144, 0.122], 'paving_beige': [0.28, 0.23, 0.19], 'conc_lot': [0.33, 0.3, 0.255],
         'granite_slab_light': [0.34, 0.33, 0.305], 'rock': [0.159, 0.147, 0.117], 'soil': [0.075, 0.1, 0.04]}
# 사진에서 잰 색조 (밝기 = 기존 값 유지, 색 비만 사진): 11-25 red_pave 는 index.json 면적 평균 #8d6564 라 분홍 (b/r 0.48). VR pano11764 az5 / 50 / 335 해 받은 벽돌 화소 선형 비 g/r 0.62 / 0.62 / 0.64, b/r 0.37 / 0.37 / 0.39 (잼) -> (1, 0.62, 0.38)
HUE = {'red_pave': (1.0, 0.62, 0.38)}
out = {}
for n in names:
    a, src = None, ''
    g = P.get(n)
    if isinstance(g, dict) and 'albedo' in g: a, src = v(g['albedo']), f'params GROUND.{n}.albedo'
    elif n + '_albedo' in P: a, src = v(P[n + '_albedo']), f'params GROUND.{n}_albedo'
    elif n.startswith('stripe_') and 'stripe_block' in P: sb = v(P['stripe_block']); a, src = [round((x + y) / 2, 4) for x, y in zip(sb['light'], sb['dark'])], 'params stripe_block 밝음 / 어두움 평균'
    elif n == 'stair' and 'stair_slab' in P: a, src = v(P['stair_slab'])['rgb'], 'params stair_slab.rgb'
    elif n == 'conc_lot' and 'conc_lot' in P: a, src = v(P['conc_lot'])['rgb'], 'params conc_lot.rgb'
    if a is None and n in FIXED: a, src = FIXED[n], 'site ground_mats.js SCAN_KIND 고정 색 (11-15 photo)'
    if n == 'water': a, src = v(P['water']['albedo']), 'params GROUND.water.albedo'
    if not (isinstance(a, list) and len(a) >= 3): a = None
    if a is None:
        h = IDX['colors'].get(n, '#8a8a86')
        if h.lower() != '#8a8a86': a, src = lin(h), f'index.json colors {h} (면적 평균 sRGB)'
        elif n in FALLBACK: a, src = FALLBACK[n], '가정 (자리 채움 색만 있음)'
        else: a, src = [0.3, 0.3, 0.29], '가정 (값 없음)'
    if n == 'shrub_bed' and isinstance(P.get('shrub_bed'), dict): ff = v(P['forest_floor']['albedo']); k = v(P['shrub_bed']['scale']); a, src = [round(x * k, 4) for x in ff], 'params forest_floor.albedo x shrub_bed.scale'
    if n in HUE:
        Y = 0.2126 * a[0] + 0.7152 * a[1] + 0.0722 * a[2]; h = HUE[n]; k = Y / (0.2126 * h[0] + 0.7152 * h[1] + 0.0722 * h[2])
        a = [k * c for c in h]; src += ' / 색 비 = 사진 (pano11764 해 받은 벽돌, 11-25), 밝기 그대로'
    t, r, kd = LOOK.get(n, ('concrete', 0.85, 0))
    out[n] = {'albedo': [round(float(x), 4) for x in a[:3]], 'rough': r, 'tex': t, 'kind': kd, 'src': src}
# 줄무늬 포장 (stripe_z*): 띠 기하 = params GROUND.<이름> (땅 세션이 구역마다 잼), 색 = 정문형 (주기 > 4 m) stripe_z01_albedo, 그 밖 stripe_block. z08 도 블록 띠 (11-19 Z08: 분홍 / 크림 벽돌 바둑판 (kind 7, pano11739 2018) 은 옛 포장. 드론 B19_000998 / B18_000900 + S-Map 2025 는 회색 / 밝은 회색 긴 띠 + 노란 점자 줄 -> 새 것이 이김, kind 6)
import math
for n in out:
    if not n.startswith('stripe_z'): continue
    g = v(P.get(n)) if P.get(n) else v(P['stripe_z01'])
    th = math.radians(g['theta_deg']); vls = g.get('v_light_start', 0)
    ox, oz = g['origin'][0] - vls * math.sin(th), g['origin'][1] + vls * math.cos(th)   # 시작 v 를 원점에 접어 넣음
    A = v(P['stripe_z01_albedo']) if g['period'] > 4 else v(P['stripe_block'])
    # 위상 고침 (11-19 Z08): S-Map 2025 정사를 셰이더와 같은 v 틀로 펴서 위상별 밝기 중앙값을 보니 밝은 띠가 v mod P = 1.5~3.1 (밝기 169 vs 145, 면 안 20584 화소, 잼).
    #  셰이더는 [0, light_w) 를 밝게 칠해 반대였음 -> 원점을 법선 방향으로 옮김. fc302 는 나무 그늘로 대비가 약해 (76~96) 못 잼, 그대로
    sh = {'stripe_z08_boul': 1.5}.get(n, 0.0)
    ox, oz = ox - sh * math.sin(th), oz + sh * math.cos(th)
    out[n].update({'stripe': {'origin': [round(ox, 4), round(oz, 4)], 'theta': round(th, 6), 'period': g['period'], 'light_w': g['light_w'], 'light': A['light'], 'dark': A['dark'], 'mosaic': n.startswith('stripe_z08')},   # z08 (302 앞 / 후문 길) = 벽돌 바둑판 (셰이더 kind 7, GROUND.brick_mosaic, 사진 pano11739). 11-19 다시 만들며 False 로 덮여 회색 띠로 보였음
                   'albedo': A['light'], 'src': f'params GROUND.{n} (띠 기하) + ' + ('stripe_z01_albedo' if g['period'] > 4 else 'stripe_block') + ''})
# 점자 블록: SCAN.units.tactile_rgb (11-15 photo)
U = json.load(open(S + '/spec/params.json'))['SCAN']['units']
if 'mark_tactile' in out: out['mark_tactile'].update({'albedo': v(U['tactile_rgb']), 'src': 'params SCAN.units.tactile_rgb (11-15 photo)'})
# 네이티브만 쓰는 이름 (tile_edits 가 넣는 재질, 사이트 타일에 없음)
EXTRA = {'granite_walk': {'albedo': [0.434, 0.466, 0.483], 'rough': 0.8, 'tex': 'granite_walk', 'kind': 0,
         'src': '12-02 pano11757 섬 앞 보도 (사진 해 받은 보도 / 아스팔트 선형 밝기 비: az0 원근 2.42, 정사 47.52 3.4 -> 가운데 2.9 어림, 색 비는 아스팔트 대비 (0.95, 1.02, 1.05)) x 렌더 아스팔트 #6f6e6c (0.159). 결 = tools/walk_tex.py GraniteWalk (0.4 x 0.2 m 엇갈림, 실사 화강 Granite002A)'}}
EXTRA['gutter_conc'] = {'albedo': [0.564, 0.557, 0.517], 'rough': 0.85, 'tex': 'concrete', 'kind': 0,
    'src': '12-02 pano11757 정사 (photo_ground 47.52) 연석 앞 베이지 콘크리트 도랑 띠: 보도 대비 밝기 1.22 (잼), 색 비 아스팔트 대비 (1.03, 1.01, 0.94) -> 보도 0.456 x 1.22 (어림)'}
EXTRA['lot_grassblock'] = {'albedo': [0.09, 0.105, 0.092], 'rough': 0.9, 'tex': '', 'kind': 9,
    'src': '12-02 정밀 데크 잔디블록과 같은 값 (Precise.swift lot: 드론 B10_000548 선형 가운데의 옆 포장 약 0.3 배, 어림), 셰이더 kind 9'}
EXTRA['mark_blue'] = {'albedo': [0.035, 0.16, 0.42], 'rough': 0.6, 'tex': 'concrete', 'kind': 0,
    'src': '12-02 장애인 주차 칸 파란 칠: 드론 B10_000548 / 파노 pano11757 az0 의 맑은 파랑 (선형 어림, 도료 색표 근처)'}
EXTRA['mark_blue_faded'] = {'albedo': [0.38, 0.5, 0.58], 'rough': 0.7, 'tex': 'concrete', 'kind': 0,
    'src': '12-02 302 정문 앞 바랜 장애인 칸 칠 (pano11739 az15: 칠 / 옆 포장 선형 비 1.10 1.53 2.11 x 포장 평균 알베도 약 0.32 0.31 0.28, 흰 줄 섞임)'}
for n, m_ in EXTRA.items(): out.setdefault(n, m_)
json.dump({'note': 'tools/campus_mats.py 가 만듦 (손으로 고치지 말 것)', 'mats': out}, open(CG + '/native/data/campus/mats.json', 'w'), ensure_ascii=False, indent=1)
for n, m in out.items(): print(n, m['albedo'], m['tex'], m['src'][:50])
