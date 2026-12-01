# 서울 30 m DEM (recon/refs/dem5000/seoul30m.npz, 맵 틀, x0 = z0 = -16000, 1066 x 1066) → native/data/far/seoul30m.f32 + .json (엔진이 직접 읽음)
import numpy as np, json, os
d = np.load(os.path.expanduser('~/Downloads/CG/recon/refs/dem5000/seoul30m.npz'))
H = d['H'].astype('<f4'); H.tofile(os.path.expanduser('~/Downloads/CG/native/data/far/seoul30m.f32'))
json.dump(dict(x0=float(d['x0']), z0=float(d['z0']), d=float(d['d']), nx=int(H.shape[1]), nz=int(H.shape[0]), src='recon/refs/dem5000/seoul30m.npz', note='행 = z, 열 = x (가정: lite 와 같은 순서, 렌더로 확인)'), open(os.path.expanduser('~/Downloads/CG/native/data/far/seoul30m.json'), 'w'))
print(H.shape, H.min(), H.max(), H[533, 533])
