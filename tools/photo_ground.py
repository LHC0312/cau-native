# 파노에서 땅 정사 그림 (11-25, 실사 바닥 결): 땅 평면 y 위 (x, z) 칸마다 카메라 -> 점 방향의 파노 색. 바닥 결 (판석 / 블록) 을 사진 그대로 펴서 자르는 데 씀
#  photo_ground.py pano gy x0,z0,x1,z1 px_per_m out.png   (카메라 = pose_fix C 또는 자세 C, 높이 = ground + eye)
import os, sys, json, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); sys.path.insert(0, CG + '/3D-Dev-wt/gfx/tools/check/vrtour'); import vrlib
pn, gy = sys.argv[1], float(sys.argv[2]); x0, z0, x1, z1 = map(float, sys.argv[3].split(',')); ppm = float(sys.argv[4]); out = sys.argv[5]
P = {}
for f in (CG + '/recon/atl/b310_surround/vr_poses.json', CG + '/recon/atl/pano_poses/poses.json'): P.update(json.load(open(f)))
p = P[pn]; FX = json.load(open(CG + '/native/data/pose_fix.json')).get(pn, {})
C = np.array(FX.get('C', p['C']), float)
if 'eye' in FX and FX.get('ground') is not None: C[1] = FX['ground'] + FX['eye']
R = vrlib.rot_local_to_world(p['A0'] + FX.get('dA0', 0), FX.get('tx', p.get('tx', 0)), FX.get('ty', p.get('ty', 0)))
W, H = int((x1 - x0) * ppm), int((z1 - z0) * ppm)
X, Z = np.meshgrid(x0 + (np.arange(W) + 0.5) / ppm, z0 + (np.arange(H) + 0.5) / ppm)
d = np.stack([X - C[0], np.full_like(X, gy - C[1]), Z - C[2]], -1); d /= np.linalg.norm(d, axis=-1, keepdims=True)
img = vrlib.Pano(CG + '/recon/vr_raw/' + pn).sample(d @ R)
cv2.imwrite(out, img); print('C', C.round(2), W, H, '->', out)
