#!/usr/bin/env python3
# 12-06 같은 시점 짝을 숫자로: ꟻLIP (Andersson et al., HPG 2020, NVIDIA, BSD-3; pip flip-evaluator) 평균 오차, 경로 추적 = 기준.
#  ppd = 화면 폭 화소 / 가로 시야각 (게임 화면을 그 시야로 보는 사람 기준). 경로 추적 256 spp 의 남은 알갱이도 오차에 들어가므로 같은 기준끼리 (전 / 뒤) 비교만 뜻 있음
#  쓰기: flip_pair.py <기준.png> <시험.png ...> [--fov 60] [--crop x0,y0,x1,y1 ...] [--map 출력.jpg]   (crop 은 1280x720 기준)
import argparse, math
import numpy as np
from PIL import Image
import flip_evaluator as flip
ap = argparse.ArgumentParser(); ap.add_argument('ref'); ap.add_argument('tests', nargs='+'); ap.add_argument('--fov', type=float, default=60)
ap.add_argument('--crop', action='append', default=[]); ap.add_argument('--map', default=None)
a = ap.parse_args()
def ld(p): return np.asarray(Image.open(p).convert('RGB').resize((1280, 720), Image.LANCZOS)).astype(np.float32) / 255
R = ld(a.ref); hf = 2 * math.degrees(math.atan(math.tan(math.radians(a.fov / 2)) * 1280 / 720)); ppd = 1280 / hf
maps = []
for t in a.tests:
    E, m, _ = flip.evaluate(R, ld(t), 'LDR', applyMagma=False, parameters={'ppd': ppd})
    E = np.asarray(E).reshape(720, 1280, -1)[..., 0]
    cs = [E[int(c.split(',')[1]):int(c.split(',')[3]), int(c.split(',')[0]):int(c.split(',')[2])].mean() for c in a.crop]
    print(f'{t}: ꟻLIP 평균 {E.mean():.4f}' + ''.join(f', 잘라 {k} {v:.4f}' for k, v in enumerate(cs)))
    maps.append(E)
if a.map:
    S = np.concatenate([np.clip(e, 0, 1) for e in maps], 1); Image.fromarray((S * 255).astype(np.uint8)).save(a.map, quality=90)
