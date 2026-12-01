# VR 파노 한 장에서 점 재기: 원근 그림 + 격자 저장, 또는 픽셀 -> 땅 평면 / 수직면 교차.
#  grid:  pano_measure.py grid pano11764 --az 200 --hfov 75 --out f.jpg
#  ground: pano_measure.py ground pano11764 --az 200 --hfov 75 --gy 23.05 u,v u,v ...   (땅 높이 gy 평면과 교차한 맵 x z)
#  height: pano_measure.py height pano11764 --az .. --at x,z u,v ...                     (x z 수직선 위 높이)
import os, sys, json, math, argparse
import numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG')
sys.path.insert(0, CG + '/3D-Dev-wt/gfx/tools/check/vrtour'); import vrlib
ap = argparse.ArgumentParser(); ap.add_argument('mode'); ap.add_argument('name'); ap.add_argument('pts', nargs='*')
ap.add_argument('--az', type=float, default=0); ap.add_argument('--el', type=float, default=0); ap.add_argument('--hfov', type=float, default=75)
ap.add_argument('--w', type=int, default=1280); ap.add_argument('--h', type=int, default=720)
ap.add_argument('--gy', type=float); ap.add_argument('--at'); ap.add_argument('--out'); ap.add_argument('--crop')
a = ap.parse_args()
P = {}
for f in (CG + '/recon/atl/b310_surround/vr_poses.json', CG + '/recon/atl/pano_poses/poses.json'):
    if os.path.exists(f): P.update(json.load(open(f)))
p = dict(P[a.name]); C = np.array(p['C'], float)
FX = json.load(open(CG + '/native/data/pose_fix.json')).get(a.name, {})   # 네이티브 자세 보정 (방위, 카메라 = 땅 + eye)
p['A0'] += FX.get('dA0', 0.0)
ap2 = ap.parse_known_args()[0]
if 'eye' in FX and FX.get('ground') is not None: C[1] = FX['ground'] + FX['eye']
if 'C' in FX: C = np.array(FX['C'], float)   # 자리 보정
p['tx'] = FX.get('tx', p.get('tx', 0)); p['ty'] = FX.get('ty', p.get('ty', 0))   # 기울기 보정
Rm = vrlib.rot_local_to_world(p['A0'], p.get('tx', 0), p.get('ty', 0))
f = a.w / 2 / math.tan(math.radians(a.hfov) / 2)
Fw = vrlib.world_dir(a.az, a.el); Rw = np.array([math.cos(math.radians(a.az)), 0, math.sin(math.radians(a.az))]); Uw = np.cross(Rw, Fw)
def ray(u, v):   # persp 그림 픽셀 -> 세계 방향 (persp 는 dw 로 지역 표본을 뽑으므로 세계 방향 그대로)
    d = Fw + (u - a.w / 2) / f * Rw - (v - a.h / 2) / f * Uw; return d / np.linalg.norm(d)
if a.mode == 'grid':
    pano = vrlib.Pano(CG + '/recon/vr_raw/' + a.name)
    img, _ = pano.persp(Rm, a.az, a.el, a.hfov, a.w, a.h)
    for x in range(0, a.w, 50): cv2.line(img, (x, 0), (x, a.h), (0, 255, 255) if x % 100 == 0 else (0, 128, 128), 1)
    for y in range(0, a.h, 50): cv2.line(img, (0, y), (a.w, y), (0, 255, 255) if y % 100 == 0 else (0, 128, 128), 1)
    for x in range(0, a.w, 100): cv2.putText(img, str(x), (x + 2, 12), cv2.FONT_HERSHEY_SIMPLEX, 0.4, (0, 0, 255), 1)
    for y in range(100, a.h, 100): cv2.putText(img, str(y), (2, y - 2), cv2.FONT_HERSHEY_SIMPLEX, 0.4, (0, 0, 255), 1)
    if a.crop:
        x0, y0, x1, y1 = map(int, a.crop.split(',')); img = cv2.resize(img[y0:y1, x0:x1], None, fx=2, fy=2, interpolation=cv2.INTER_CUBIC)
    cv2.imwrite(a.out, img, [cv2.IMWRITE_JPEG_QUALITY, 92]); print(a.out, 'C', C)
elif a.mode == 'ground':
    for s in a.pts:
        u, v = map(float, s.split(',')); d = ray(u, v); t = (a.gy - C[1]) / d[1]; X = C + d * t
        print(s, 'x %.2f z %.2f  dist %.2f' % (X[0], X[2], t * math.hypot(d[0], d[2])))
elif a.mode == 'height':
    x, z = map(float, a.at.split(','))
    for s in a.pts:
        u, v = map(float, s.split(',')); d = ray(u, v); hd = math.hypot(x - C[0], z - C[2]); t = hd / math.hypot(d[0], d[2])
        print(s, 'y %.2f' % (C[1] + d[1] * t))
if a.mode == 'plane':   # 수직면 n·(x,z) = d (법선 방위 --at 'az,d') 과 교차 -> 면 좌표 a (t = (cos az, sin az)), 높이 y
    A_, D_ = map(float, a.at.split(',')); A_ = math.radians(A_); nn = np.array([math.sin(A_), -math.cos(A_)]); tt = np.array([math.cos(A_), math.sin(A_)])
    for s in a.pts:
        u, v = map(float, s.split(',')); d = ray(u, v); dh = np.array([d[0], d[2]]); t = (D_ - nn @ C[[0, 2]]) / (nn @ dh); X = C + d * t
        print(s, 'a %.2f  y %.2f  (x %.2f z %.2f)' % (tt @ X[[0, 2]], X[1], X[0], X[2]))
