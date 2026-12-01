# 사진에서 자른 실사 결 (11-25, 사용자 "텍스쳐 진짜 성의없이 만드네.. 실사 무조건 실사"): 파노 원근 그림에서 재질 면을 네 모서리로 펴서 (원근 펴기),
#  빛 기울기 (큰 흐림 밝기) 를 나눠 고르게, 가로 / 세로 이음을 겹쳐 섞어 이음 없는 타일, 밝기 고주파 -> 법선 / 거칠기.
#  photo_tex.py 이름 pano az el hfov W H "x0,y0 x1,y1 x2,y2 x3,y3" (위왼 위오 아래오 아래왼, 그 그림 화소) 폭m 높이m [가로 겹 비율 0.15]
#  출력 data/tex_photo/<이름>/<이름>_{Color,NormalGL,Roughness}.png  (재질 표 dir, tile = 폭m)
import os, sys, json, math, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); sys.path.insert(0, CG + '/3D-Dev-wt/gfx/tools/check/vrtour'); import vrlib
name, pn = sys.argv[1], sys.argv[2]; az, el, hf = map(float, sys.argv[3:6]); W, H = int(sys.argv[6]), int(sys.argv[7])
quad = np.array([[float(v) for v in q.split(',')] for q in sys.argv[8].split()], np.float32); wm, hm = float(sys.argv[9]), float(sys.argv[10])
ov = float(sys.argv[11]) if len(sys.argv) > 11 else 0.15
if os.path.isfile(pn): img = cv2.imread(pn)   # 12-02: 파노 이름 대신 그림 파일 (tools/photo_ground.py 땅 정사 그림 등, quad = 그 그림 화소, az el hfov W H 는 안 씀)
else:
    P = {}
    for f in (CG + '/recon/atl/b310_surround/vr_poses.json', CG + '/recon/atl/pano_poses/poses.json'): P.update(json.load(open(f)))
    p = P[pn]; FX = json.load(open(CG + '/native/data/pose_fix.json')).get(pn, {})
    R = vrlib.rot_local_to_world(p['A0'] + FX.get('dA0', 0), p.get('tx', 0), p.get('ty', 0))
    img, _ = vrlib.Pano(CG + '/recon/vr_raw/' + pn).persp(R, az, el, hf, W, H)
ppm = 1024 / wm; TW, TH = 1024, int(round(hm * ppm))
src = cv2.warpPerspective(img, cv2.getPerspectiveTransform(quad, np.float32([[0, 0], [TW, 0], [TW, TH], [0, TH]])), (TW, TH), flags=cv2.INTER_CUBIC).astype(np.float32) / 255
lin = np.where(src <= 0.04045, src / 12.92, ((src + 0.055) / 1.055) ** 2.4)
# 빛 고르게: 밝기 큰 흐림으로 나눔 (그늘 / 해 기울기 빼고 결만)
L = lin.mean(2); big = cv2.GaussianBlur(L, (0, 0), TW / 6) + 1e-4; lin = lin * (L.mean() / big)[..., None]
# 가로 이음 없앰: 오른쪽 끝 ov 몫을 왼쪽 끝과 섞어 잘라 붙임
def seamless(a, axis, r):
    n = a.shape[axis]; k = int(n * r); main = np.take(a, range(0, n - k), axis=axis); tail = np.take(a, range(n - k, n), axis=axis); head = np.take(main, range(0, k), axis=axis)
    w = np.linspace(0, 1, k); sh = [1] * a.ndim; sh[axis] = k; w = w.reshape(sh)
    blended = tail * (1 - w) + head * w
    rest = np.take(main, range(k, main.shape[axis]), axis=axis)
    return np.concatenate([blended, rest], axis=axis)
lin = seamless(lin, 1, ov); lin = seamless(lin, 0, ov)
lin = cv2.resize(lin, (1024, int(round(1024 * lin.shape[0] / lin.shape[1]))), interpolation=cv2.INTER_CUBIC)
# 약한 날 세우기 (파노 흐림)
bl = cv2.GaussianBlur(lin, (0, 0), 1.5); lin = np.clip(lin + 0.6 * (lin - bl), 0, 1)
out = CG + f'/native/data/tex_photo/{name}'; os.makedirs(out, exist_ok=True)
srgb = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * np.power(lin, 1 / 2.4) - 0.055)
cv2.imwrite(f'{out}/{name}_Color.png', np.clip(srgb * 255, 0, 255).astype(np.uint8))
Lh = lin.mean(2); hgt = Lh - cv2.GaussianBlur(Lh, (0, 0), 8); hgt = hgt / (hgt.std() + 1e-6)
gx = (np.roll(hgt, -1, 1) - np.roll(hgt, 1, 1)) * 0.5; gy = (np.roll(hgt, -1, 0) - np.roll(hgt, 1, 0)) * 0.5
nrm = np.dstack([-gx, gy, np.ones_like(gx) * 2.5]); nrm /= np.linalg.norm(nrm, axis=2, keepdims=True)
cv2.imwrite(f'{out}/{name}_NormalGL.png', ((nrm * 0.5 + 0.5)[..., ::-1] * 255).astype(np.uint8))
rough = np.clip(0.8 - 0.15 * (Lh / Lh.mean() - 1), 0.5, 0.95)
cv2.imwrite(f'{out}/{name}_Roughness.png', (rough * 255).astype(np.uint8))
print(name, '타일', round(wm * (1 - ov), 3), 'x', round(hm * (1 - ov), 3), 'm, 화소', lin.shape[1], lin.shape[0], '->', out)
