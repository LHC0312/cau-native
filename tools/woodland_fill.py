# 숲 짜임 (11-20, 사용자 "막 배치한 느낌"): 정사에서 닫힌 수관 (빈틈 없는 숲) 인 곳을 수관이 맞닿는 나무로 채워 data/gardens.json 의 woodland 정원으로 씀.
#  옛 자료 (P5 도서관 둘레 34 그루, 간격 5.5 m 이상, 수관 반지름 중앙 2.8 m, 크기 assumed) 는 띄엄띄엄 선 작은 나무라 정사 / pano11838 az90 의 닫힌 숲과 다름.
#  수관 화소 = S-Map 2025 (0.25 m) 초록 + 결 (canopy_fill.py 와 같은 문턱) + 그늘 쪽 어두운 수관 (밝기 < 70, 결 있음) — 숲 속 그늘은 초록 문턱에 안 걸림
#  자리 = 덮이지 않은 수관 화소 중 가장자리에서 먼 곳부터 (거리 변환 최댓값) 놓기: 수관 반지름 = 거리 + 0.8 (3~6.5 m), 덮은 칸 = 반지름 x 0.85 (이웃과 겹침)
#  키 = 수관 지름 / 0.62 (넓은잎 수관 폭 / 키 비 어림, 문헌 0.5~0.7) 흔들림 0.85~1.15, 8~18 m. 소나무 12 % (정사 숲에 짙은 뾰족 수관 몇, pano11838 az90 큰 소나무, 어림)
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/woodland_fill.py
import os, json, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'; L = CG + '/3D-Dev-wt/lite/assets/lite/'
sm = cv2.imread(L + 'smap.jpg'); S = sm.astype(np.int16); B, G, R = S[..., 0], S[..., 1], S[..., 2]
gray = cv2.cvtColor(sm, cv2.COLOR_BGR2GRAY).astype(np.float32)
mu = cv2.blur(gray, (8, 8)); sd = np.sqrt(np.maximum(cv2.blur(gray * gray, (8, 8)) - mu * mu, 0))
def px(x, z): return int((x + 560) / 0.25), int((z + 230) / 0.25)
can = ((G > R + 6) & (G > B + 4) & (G < 150) & (sd > 7)) | ((gray < 70) & (G >= R) & (sd > 5))
can = cv2.morphologyEx(can.astype(np.uint8), cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
can = cv2.morphologyEx(can, cv2.MORPH_CLOSE, np.ones((9, 9), np.uint8))
GJ = json.load(open(NAT + '/data/gardens.json'))
WOODS = [g for g in GJ['gardens'] if g.get('kind') == 'woodland']
rng = np.random.default_rng(1120)
for g in WOODS:
    pm = np.zeros(can.shape, np.uint8); cv2.fillPoly(pm, [np.array([px(*p) for p in g['poly']], np.int32)], 1)
    free = (can & pm).astype(np.uint8)
    trees = []
    while True:
        d = cv2.distanceTransform(free, cv2.DIST_L2, 5) * 0.25
        k = int(np.argmax(d)); y, x = divmod(k, d.shape[1])
        if d[y, x] < 1.2: break
        cr = float(np.clip(d[y, x] + 0.8, 3.0, 6.5) * rng.uniform(0.9, 1.05))
        X = -560 + (x + 0.5) * 0.25; Z = -230 + (y + 0.5) * 0.25
        h = float(np.clip(2 * cr / 0.62 * rng.uniform(0.85, 1.15), 8, 18))
        t = {'x': round(X, 2), 'z': round(Z, 2), 'h': round(h, 1), 'cr': round(cr, 2)}
        if rng.random() < 0.12: t['sp'] = 'pine'
        trees.append(t)
        cv2.circle(free, (x, y), int(cr * 0.85 / 0.25), 0, -1)
    cover = (can & pm).sum() * 0.0625
    g['trees'] = trees
    # 하층 (11-21 짝 r50 o135: 사진 숲은 큰 나무 밑이 관목 / 작은 나무로 차 있음, 렌더는 줄기 밑이 풀뿐이라 막대 사탕 나무로 보였음):
    #  넓은잎 나무의 65 % 밑에 관목 덩이 (반지름 = 수관 x 0.55~0.8, 키 1.3~2.4, 짙은 / 보통 색), 가운데는 줄기에서 0~1.5 m 비킴 (어림)
    U = []
    for t in trees:
        if t.get('sp') == 'pine' or rng.random() > 0.65: continue
        a = rng.uniform(0, 6.283); o = rng.uniform(0, 1.5)
        U.append({'c': [round(t['x'] + o * np.cos(a), 2), round(t['z'] + o * np.sin(a), 2)], 'r': round(t['cr'] * rng.uniform(0.55, 0.8), 2),
                  'h': round(rng.uniform(1.3, 2.4), 2), 'tint': 'dark' if rng.random() < 0.6 else 'mid', 'form': 'natural'})
    g['masses'] = U
    g['note'] = f'tools/woodland_fill.py: 정사 수관 {cover:.0f} m2 를 맞닿는 수관 {len(trees)} 그루로 (자리 = 정사, 키 = 수관 폭 비 어림)'
    print(g['id'], 'understory', len(U), 'canopy m2', round(cover), 'trees', len(trees), 'cr med', np.median([t['cr'] for t in trees]).round(2), 'h med', np.median([t['h'] for t in trees]).round(1))
json.dump(GJ, open(NAT + '/data/gardens.json', 'w'), ensure_ascii=False, indent=1)
