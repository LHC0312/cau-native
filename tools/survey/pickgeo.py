# CAU_DBG=7 그림 (묶음 번호) 에서 화소 -> 캠퍼스 타일 재질 이름 (geolist). pickgeo.py geolist id7dir 이름 x,y ...
import sys, numpy as np
from PIL import Image
g = {int(l.split()[2]): l.split()[3] for l in open(sys.argv[1]) if l.startswith('GEO campus')}
a = np.asarray(Image.open(f'{sys.argv[2]}/{sys.argv[3]}.png').convert('RGB')).astype(float) / 255
v = np.rint(a * a * 15).astype(int); ids = v[..., 0] | (v[..., 1] << 4) | (v[..., 2] << 8)
for xy in sys.argv[4:]:
    x, y = [int(t) for t in xy.split(',')]; print(xy, ids[y, x], g.get(int(ids[y, x])))
