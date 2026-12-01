# 드론 B 촬영 시각 어림: 같은 자세 작은 렌더를 여러 시각으로 찍어 사진과 밝기 무늬 (그늘 / 해 받음) 상관이 가장 큰 시각을 고름.
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/drone_sun.py B03_000134 B12_000612 --date 2025-07-28 --from 7 --to 18 --step 0.5
import os, sys, json, math, argparse, subprocess
import numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'
ap = argparse.ArgumentParser(); ap.add_argument('names', nargs='+'); ap.add_argument('--date', default='2025-07-28'); ap.add_argument('--from', dest='h0', type=float, default=7); ap.add_argument('--to', dest='h1', type=float, default=18); ap.add_argument('--step', type=float, default=0.5)
ap.add_argument('--out', default='/tmp/drone_sun')
a = ap.parse_args(); os.makedirs(a.out, exist_ok=True)
C = json.load(open(CG + '/sites/310/live/site/cams.json'))
W = 320
res = {}
for nm in a.names:
    img = cv2.imread(CG + '/recon/B/img/' + nm + '.jpg'); h0, w0 = img.shape[:2]; H = int(W * h0 / w0)
    ph = cv2.resize(img, (W, H), interpolation=cv2.INTER_AREA).astype(np.float32)
    c = C[nm]; d = np.array(c['dir']); yaw = math.atan2(d[0], -d[2]); pitch = math.asin(max(-1, min(1, d[1])))
    pose = f"{c['p'][0]:.3f},{c['p'][1]:.3f},{c['p'][2]:.3f},{yaw:.5f},{pitch:.5f},{c['fov_v']:.3f}"
    def lum(x): return np.log(0.02 + (0.2126 * x[..., 2] + 0.7152 * x[..., 1] + 0.0722 * x[..., 0]) / 255)
    lp = lum(ph); sky = (ph[..., 0] > ph[..., 2] * 1.1) & (np.arange(H)[:, None] < H * 0.4)   # 하늘 뺌 (위쪽 푸른 칸)
    m = ~sky
    hh = a.h0
    while hh <= a.h1 + 1e-6:
        t = f"{a.date}T{int(hh):02d}:{int(round((hh % 1) * 60)):02d}"
        o = f"{a.out}/{nm}_{int(hh * 100)}.png"
        if not os.path.exists(o): subprocess.run([NAT + '/bin/cau', 'shot', '--pose', pose, '--w', str(W), '--h', str(H), '--spp', '24', '--time', t, '--out', o], capture_output=True)
        r = cv2.imread(o).astype(np.float32); lr = lum(r)
        x = lp[m] - lp[m].mean(); y = lr[m] - lr[m].mean(); cc = float((x * y).sum() / math.sqrt((x * x).sum() * (y * y).sum()))
        res.setdefault(t, []).append(cc)
        hh += a.step
for t in sorted(res): print(t, ' '.join('%.3f' % v for v in res[t]), 'mean %.3f' % np.mean(res[t]))
best = max(res, key=lambda k: np.mean(res[k])); print('best', best, '%.3f' % np.mean(res[best]))
