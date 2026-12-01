# 막돌 쌓기 벽 질감 (자체 생성, 이음 없는 타일): 영신관 (101) 막돌 벽 (드론 B03_000134: 회갈색 막돌 15~35 cm + 밝은 줄눈 2~3 cm)
#  보로노이 돌 (원환 위 흔든 격자 점, 돌 크기 섞임) -> 줄눈 = 가장 가까운 두 점 거리 차가 작은 곳, 돌 = 돌마다 밝기 / 색조 흔들림 + 화강 알갱이, 높이 = 돌 가운데 볼록
#  출력 data/tex_gen/Rubble/{Rubble_Color.png, Rubble_NormalGL.png, Rubble_Roughness.png}. tile 2.4 m (재질 표)
import os, numpy as np, cv2
from scipy.spatial import cKDTree
N = 2048; TILE = 2.4; rng = np.random.default_rng(101)
out = os.path.expanduser('~/Downloads/CG/native/data/tex_gen/Rubble'); os.makedirs(out, exist_ok=True)
pts = []
g = 0.32   # 평균 돌 지름 (m) (짝 r32: 0.24 는 사진보다 잘아 결이 묻힘)
for i in np.arange(0, TILE, g):
    for j in np.arange(0, TILE, g * 0.8):
        pts.append([i + rng.uniform(-0.45, 0.45) * g, j + rng.uniform(-0.45, 0.45) * g * 0.8])
pts = np.mod(np.array(pts), TILE)
# 원환: 3x3 복사
P = np.concatenate([pts + [dx * TILE, dz * TILE] for dx in (-1, 0, 1) for dz in (-1, 0, 1)])
idx = np.tile(np.arange(len(pts)), 9)
tree = cKDTree(P)
yy, xx = np.mgrid[0:N, 0:N]; q = np.stack([xx.ravel(), yy.ravel()], 1) * (TILE / N)
d, k = tree.query(q, k=2)
d1, d2 = d[:, 0].reshape(N, N), d[:, 1].reshape(N, N); sid = idx[k[:, 0]].reshape(N, N)
edge = d2 - d1                                   # 줄눈까지 (m 쯤)
mortar = np.clip(1 - (edge - 0.018) / 0.012, 0, 1)   # 줄눈 폭 약 3.5 cm
# 돌마다 색: 밝기 0.75~1.2, 색조 따뜻 / 차가움
nst = len(pts); b = rng.uniform(0.5, 1.05, nst); warm = rng.uniform(-0.06, 0.08, nst)
base = np.stack([b * (1 + warm), b, b * (1 - warm * 1.3)], -1)[sid]   # RGB
grain = cv2.GaussianBlur(rng.normal(0, 1, (N, N)).astype(np.float32), (0, 0), 1.2); grain2 = cv2.GaussianBlur(rng.normal(0, 1, (N, N)).astype(np.float32), (0, 0), 6)
stone = base * (1 + 0.10 * grain[..., None] + 0.08 * grain2[..., None])
mcol = np.array([1.75, 1.7, 1.6])   # 줄눈: 돌보다 밝은 회백 (사진)
col = stone * (1 - mortar[..., None]) + mcol * mortar[..., None]
col = np.clip(col * 0.42, 0, 1)   # 평균 약 0.45 (선형), 엔진은 질감 / 평균 결만 씀
srgb = np.where(col <= 0.0031308, col * 12.92, 1.055 * col ** (1 / 2.4) - 0.055)
cv2.imwrite(out + '/Rubble_Color.png', (srgb[..., ::-1] * 255).astype(np.uint8))
# 높이: 돌 볼록 (가운데 높음), 줄눈 움푹 -> 법선 (GL: +Y 위)
h = np.clip(edge / 0.06, 0, 1) ** 0.6 * 0.018 + grain * 0.0006 - mortar * 0.004
hp = np.pad(h, 1, mode='wrap'); px = TILE / N
dx = (hp[1:-1, 2:] - hp[1:-1, :-2]) / (2 * px); dy = (hp[2:, 1:-1] - hp[:-2, 1:-1]) / (2 * px)
n = np.stack([-dx, dy, np.ones_like(dx)], -1); n /= np.linalg.norm(n, axis=-1, keepdims=True)
cv2.imwrite(out + '/Rubble_NormalGL.png', ((n * 0.5 + 0.5)[..., ::-1] * 255).astype(np.uint8))
rough = np.clip(0.82 + 0.1 * mortar + 0.04 * grain, 0, 1)
cv2.imwrite(out + '/Rubble_Roughness.png', (rough * 255).astype(np.uint8))
print('돌', nst, '줄눈 비 %.2f' % mortar.mean())
