# 보도 화강 블록 결 (12-02): 실사 화강 결 (tex_dl Granite002A, 사진 PBR) 위에 사진에서 잰 블록 짜임을 얹음.
#  pano11757 땅 정사 (photo_ground 47.52, 섬 앞 보도 x -190.5~-187.5): 블록 약 0.4 x 0.2 m 엇갈림 (긴 변 = 연석 방향), 줄눈 짙은 가는 선,
#  블록마다 밝기 조금 다름. 사진 결을 그대로 쓰지 못한 까닭: 파노에서 5 m 넘게 떨어진 비스듬한 면이라 정사 그림이 방사 방향으로 번짐 (2.8 cm/화소)
#  walk_tex.py 이름 블록가로m 블록세로m 타일m [밝기흔들림 0.06] [줄눈m 0.006] [줄 어긋남 비 0.5 (0 = 바둑판 판석)]
#  출력 data/tex_gen/<이름>/<이름>_{Color,NormalGL,Roughness}.png
import os, sys, numpy as np, cv2
NAT = os.path.expanduser('~/Downloads/CG/native')
name = sys.argv[1]; bw, bh, tile = map(float, sys.argv[2:5]); var = float(sys.argv[5]) if len(sys.argv) > 5 else 0.06; jw = float(sys.argv[6]) if len(sys.argv) > 6 else 0.006; bond = float(sys.argv[7]) if len(sys.argv) > 7 else 0.5
G = NAT + '/data/tex_dl/Granite002A/'
def rd(suf, flag=cv2.IMREAD_COLOR): f = [x for x in os.listdir(G) if suf in x and x.endswith(('.png', '.jpg'))][0]; return cv2.imread(G + f, flag)
N = 2048; ppm = N / tile
gc = rd('_Color').astype(np.float32) / 255; gn = rd('_NormalGL').astype(np.float32) / 255; gr = rd('_Roughness', cv2.IMREAD_GRAYSCALE).astype(np.float32) / 255
# 화강 결 크기: 원본 타일 1.5 m (materials.json) -> 이 타일 m 에 맞게 되풀이
rep = 4   # 화강 결 원본 1.5 m 의 알갱이 (약 2 cm) 가 사진 보도 화강 (G603 류, 3~8 mm) 보다 커서 4 번 되풀이 (알갱이 1/4)
def fit(a): a = np.tile(a, (rep, rep, 1) if a.ndim == 3 else (rep, rep)); return cv2.resize(a, (N, N), interpolation=cv2.INTER_AREA)
gc, gn, gr = fit(gc), fit(gn), fit(gr)
lin = np.where(gc <= 0.04045, gc / 12.92, ((gc + 0.055) / 1.055) ** 2.4); lin = lin / lin.mean((0, 1))   # 결 비율만 (색은 재질 알베도)
lin = 1 + (lin - 1) * 0.55   # 화강 알갱이 대비: 사진 보도는 멀리서 고른 연회색
Y, X = np.mgrid[0:N, 0:N] / ppm   # m
row = np.floor(Y / bh).astype(int); off = (row % 2) * bw * bond; col = np.floor((X + off) / bw).astype(int)
rng = np.random.default_rng(7); B = rng.normal(0, var, (row.max() + 1, col.max() + 2)); B[rng.random(B.shape) < 0.06] *= 2.2   # 가끔 더 다른 블록
shade = 1 + B[row, col % (col.max() + 1)]
du = np.minimum((X + off) % bw, bw - (X + off) % bw); dv = np.minimum(Y % bh, bh - Y % bh); d = np.minimum(du, dv)   # 줄눈까지 거리 m
joint = np.clip(d / jw, 0, 1); cham = np.clip(d / (jw * 3), 0, 1)
col_ = lin * shade[..., None] * (0.55 + 0.45 * joint[..., None]) * (0.9 + 0.1 * cham[..., None])
srgb = np.where(col_ <= 0.0031308, col_ * 12.92, 1.055 * np.power(np.clip(col_ / col_.max(), 0, 1) * col_.max(), 1 / 2.4) - 0.055)
srgb = np.clip(srgb / np.percentile(srgb, 99.5) * 0.85, 0, 1)
out = NAT + f'/data/tex_gen/{name}'; os.makedirs(out, exist_ok=True)
cv2.imwrite(f'{out}/{name}_Color.png', (srgb * 255).astype(np.uint8))
# 법선: 화강 결 법선 + 줄눈 홈 (모서리 깎임)
h = cv2.GaussianBlur(cham, (0, 0), 1.0)
gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * 6; gy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * 6
n0 = gn * 2 - 1; n0 = n0[..., ::-1]   # BGR -> xyz
n = np.dstack([n0[..., 0] - gx, n0[..., 1] + gy, n0[..., 2]]); n /= np.linalg.norm(n, axis=2, keepdims=True)
cv2.imwrite(f'{out}/{name}_NormalGL.png', ((n * 0.5 + 0.5)[..., ::-1] * 255).astype(np.uint8))
r = np.clip(gr * 0.9 + (1 - joint) * 0.1, 0.5, 0.98); cv2.imwrite(f'{out}/{name}_Roughness.png', (r * 255).astype(np.uint8))
print(name, '타일', tile, 'm, 블록', bw, 'x', bh, '->', out)
