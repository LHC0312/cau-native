#!/bin/zsh
# 화소 -> 첫 면 맵 자리 (x y z, 약 1 cm). pos.sh 장소 "시점이름 x,y x,y ..."   (eye.txt 의 시점, 960x540)
#  CAU_DBG 8 (±60 m 굵게) + 9 (2 m 주기 끝자리) 를 합침 (12-02)
N=$1; shift; ARGS=("$@"); D=~/Downloads/CG/native/shots/places/$N; cd ~/Downloads/CG/native
P=~/Downloads/CG/recon/.venv/bin/python
: > $D/pos.txt; for a in "${ARGS[@]}"; do w=(${=a}); grep "^${w[1]} " $D/eye.txt >> $D/pos.txt; done
for k in 8 9; do CAU_DBG=$k CAU_LIN=1 bin/cau survey --poses $D/pos.txt --outdir $D/p$k --spp 1 --w 960 --h 540 --ext png 2>&1 | grep '^[a-z0-9_]* (' > $D/pos_cam.txt; done
for a in "${ARGS[@]}"; do w=(${=a}); $P -I - $D $w <<'PY'
import sys, re, numpy as np
from PIL import Image
D, n, pts = sys.argv[1], sys.argv[2], sys.argv[3:]
cam = None
for l in open(D + '/pos_cam.txt'):
    if l.startswith(n + ' '): cam = np.array([float(v) for v in re.findall(r'-?\d+\.?\d*', l.split('(', 1)[1])])
rd = lambda k: (np.asarray(Image.open(f'{D}/p{k}/{n}.png').convert('RGB')).astype(float) / 255) ** 2
a8, a9 = rd(8), rd(9)
for xy in pts:
    x, y = [int(v) for v in xy.split(',')]
    c = (a8[y, x] - 0.5) * 120; f = a9[y, x] * 2
    d = f + 2 * np.round((c - f) / 2)
    print(xy, 'xyz %.2f %.3f %.2f' % tuple(cam + d))
PY
done
