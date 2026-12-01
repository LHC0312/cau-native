# 310 동쪽 광장 실외기 마당 (B11, 드론 B21_001161): data/facade_overlay.json 에 tag "b11_acyard" 상자 / 담을 다시 씀
#  자리 = S-Map 2025 정사 (0.25 m, 흐림: 어림 1 m): 마당 긴 변은 310 틀 b (-0.468, 0.884) 쪽 12 m, 짧은 변 a (0.883, 0.469) 쪽 5 m
#  (둘레 층 SFM.acfloor 9 x 6.5 m 판은 긴 변이 a 쪽이라 정사 / 드론과 어긋남 -> 위에 판을 덮음)
#  배치 = 드론 사진 (카메라 오른쪽 = +b, 먼 쪽 = +a): 먼 벽 앞 4 대, 오른쪽 무리 6 + 위로 부는 2, 앞 2, 초록 관 난간
#  바닥 37.2 = SFM.acfloor / B310 L0 덩이 윗면 (잼). 실외기 크기 1.0 x 0.4 x 0.9 (가정, 흔한 VRF 실외기 꼴)
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/ac_yard.py
import json, os
NAT = os.path.expanduser('~/Downloads/CG/native'); F = NAT + '/data/facade_overlay.json'
Y0 = (-197.0, 256.3); A = (0.883, 0.469); B = (-0.468, 0.884); L, W, Y = 12.0, 5.0, 37.2
def P(u, v): return [round(Y0[0] + u * B[0] + v * A[0], 3), round(Y0[1] + u * B[1] + v * A[1], 3)]
def rect(u0, u1, v0, v1): return [P(u0, v0), P(u1, v0), P(u1, v1), P(u0, v1)]
SRC = 'B11 실외기 마당 (11-19 낮, 드론 B21_001161 + S-Map 2025 정사): '
items = []
def box(poly, y0, y1, alb, why, tex=None, rough=0.8):
    it = {'type': 'box', 'tag': 'b11_acyard', 'poly': poly, 'y0': round(y0, 3), 'y1': round(y1, 3), 'albedo': alb, 'rough': rough, 'src': SRC + why}
    if tex: it['tex'] = tex
    items.append(it)
def rail(p, q, y0, y1, th, why):
    items.append({'type': 'wall', 'tag': 'b11_acyard', 'pts': [p, q], 'b': [y0, y0], 't': [y1, y1], 'thick': th, 'albedo': GREEN, 'rough': 0.45, 'src': SRC + why})
GREEN = [0.05, 0.16, 0.07]   # 초록 칠 관 (드론 사진 색, 어림)
box(rect(0, L, 0, W), Y, Y + 0.05, [0.24, 0.22, 0.19], '바닥 (흙 섞인 콘크리트, 사진 밝은 황갈)', 'concrete', 0.9)
# 앞 (−a) 변 / 왼쪽 (u 0) 끝 콘크리트 턱 + 난간 (사진: 턱 위 초록 관 난간, 높이 1.0 가정)
box(rect(0, L, -0.2, 0), Y - 0.1, Y + 0.2, [0.3, 0.29, 0.27], '앞 턱', 'concrete')
box(rect(-0.2, 0, -0.2, W), Y - 0.1, Y + 0.2, [0.3, 0.29, 0.27], '왼쪽 끝 턱', 'concrete')
for (p, q) in ((P(0, -0.1), P(L, -0.1)), (P(-0.1, -0.1), P(-0.1, W))):
    rail(p, q, Y + 1.15, Y + 1.2, 0.05, '난간 윗 관')
    rail(p, q, Y + 0.62, Y + 0.66, 0.04, '난간 가운데 관')
for k in range(0, 9):
    u = k * L / 8; box(rect(u - 0.025, u + 0.025, -0.125, -0.075), Y + 0.2, Y + 1.2, GREEN, '난간 기둥 (1.5 m 간격, 가정)', rough=0.45)
for k in range(1, 4):
    v = k * W / 3; box(rect(-0.125, -0.075, v - 0.025, v + 0.025), Y + 0.2, Y + 1.2, GREEN, '난간 기둥', rough=0.45)
BODY, GRILLE = [0.55, 0.55, 0.52], [0.035, 0.035, 0.035]
def unit(uc, vc, face, w=1.0, d=0.4, h=0.9, why=''):
    # face: 앞 (거무스름한 팬 망) 이 보는 쪽 '-u' / '-v'
    if face == '-v': box(rect(uc - w / 2, uc + w / 2, vc - d / 2, vc + d / 2), Y + 0.05, Y + 0.05 + h, BODY, '실외기 몸 ' + why, rough=0.5); box(rect(uc - w / 2 + 0.08, uc + w / 2 - 0.08, vc - d / 2 - 0.012, vc - d / 2), Y + 0.15, Y + h - 0.05, GRILLE, '실외기 팬 망')
    else: box(rect(uc - d / 2, uc + d / 2, vc - w / 2, vc + w / 2), Y + 0.05, Y + 0.05 + h, BODY, '실외기 몸 ' + why, rough=0.5); box(rect(uc - d / 2 - 0.012, uc - d / 2, vc - w / 2 + 0.08, vc + w / 2 - 0.08), Y + 0.15, Y + h - 0.05, GRILLE, '실외기 팬 망')
for uc in (4.1, 5.43, 6.77, 8.1): unit(uc, W - 0.4, '-v', why='(먼 벽 앞 줄 4, 사진 화소 비율로 u 3.6~8.6)')
for uc in (9.6, 10.9):
    for vc in (1.6, 2.8, 4.0): unit(uc, vc, '-u', why='(오른쪽 무리, 팬이 왼쪽을 봄)')
for vc in (2.0, 3.2):   # 위로 부는 실외기 (사진: 윗면 둥근 팬)
    box(rect(11.1, 11.9, vc - 0.4, vc + 0.4), Y + 0.05, Y + 0.9, BODY, '위로 부는 실외기 몸', rough=0.5)
    box(rect(11.25, 11.75, vc - 0.25, vc + 0.25), Y + 0.9, Y + 0.912, GRILLE, '위 팬 망')
for uc in (8.3, 9.55): unit(uc, 0.45, '-v', why='(앞 2, 난간 바로 안)')
J = json.load(open(F)); n0 = len(J['items'])
J['items'] = [i for i in J['items'] if i.get('tag') != 'b11_acyard'] + items
json.dump(J, open(F, 'w'), ensure_ascii=False, indent=1)
print('b11_acyard', len(items), '항목 (전체', n0, '->', len(J['items']), ')')
