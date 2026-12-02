# 드론 B 사진에서 땅 정사 그림 (12-02): 땅 평면 y 위 (x, z) 칸마다 드론 카메라로 투영해 사진 색 (측정용, 칠 / 칸 자리 재기)
#  drone_ground.py 이름 gy x0,z0,x1,z1 px_per_m out.png   (자세 = sites/310/live/site/cams.json, 사진 = recon/B/img)
import os, sys, json, math, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG')
n, gy = sys.argv[1], float(sys.argv[2]); x0, z0, x1, z1 = map(float, sys.argv[3].split(',')); ppm = float(sys.argv[4]); out = sys.argv[5]
CJ = json.load(open(CG + '/sites/310/live/site/cams.json')); c = CJ[n] if n in CJ else json.load(open(CG + '/sites/310/live/site/cams_joint.json'))[n]   # 12-02: cams.json 에 없으면 공동 최적화 자세 (왜곡 k 는 무시, 가장자리 어긋남)
img = cv2.imread(CG + '/recon/B/img/' + n + '.jpg'); H, W = img.shape[:2]
p = np.array(c['p'], float); d = np.array(c['dir'], float); d /= np.linalg.norm(d); up = np.array(c.get('up', [0, 1, 0]), float)
r = np.cross(d, up); r /= np.linalg.norm(r); u = np.cross(r, d); f = (H / 2) / math.tan(math.radians(c['fov_v']) / 2)
X, Z = np.meshgrid(x0 + (np.arange(int((x1 - x0) * ppm)) + .5) / ppm, z0 + (np.arange(int((z1 - z0) * ppm)) + .5) / ppm)
V = np.stack([X - p[0], np.full_like(X, gy - p[1]), Z - p[2]], -1); zc = V @ d
mx = (W / 2 + f * (V @ r) / zc).astype(np.float32); my = (H / 2 - f * (V @ u) / zc).astype(np.float32)
cv2.imwrite(out, cv2.remap(img, mx, my, cv2.INTER_LINEAR)); print(n, '->', out, X.shape)
