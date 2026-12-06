#!/usr/bin/env python3
# 12-06 선형 HDR 짝 (raster_pair.py --lin: 화소 = sqrt(c / 16)) 의 영역 빛 세기 비 (시험 / 기준)
#  쓰기: lin_regions.py <기준_lin.png> <시험_lin.png ...> --r 이름:x0,y0,x1,y1 ...   (1280x720 기준)
import argparse
import numpy as np
from PIL import Image
ap = argparse.ArgumentParser(); ap.add_argument('ref'); ap.add_argument('tests', nargs='+'); ap.add_argument('--r', action='append', default=[])
a = ap.parse_args()
def ld(p): v = np.asarray(Image.open(p).convert('RGB').resize((1280, 720))).astype(np.float64) / 255; return (v * v * 16) @ np.array([0.2126, 0.7152, 0.0722])
R = ld(a.ref)
for t in a.tests:
    T = ld(t); out = []
    for r in a.r:
        n, b = r.split(':'); x0, y0, x1, y1 = map(int, b.split(','))
        out.append(f'{n} {T[y0:y1, x0:x1].mean() / max(R[y0:y1, x0:x1].mean(), 1e-9):.3f}')
    print(t.split('/')[-1] + ': ' + ', '.join(out))
