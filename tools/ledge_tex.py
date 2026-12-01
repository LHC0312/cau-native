# 납작 돌 쌓기 (판석 켜 쌓기) 벽 질감 (자체 생성, 이음 없는 타일, 11-25): 310 남쪽 화분 (pano11764 az295 가까이) = 두께 3~8 cm, 길이 20~60 cm 납작한 회갈색 돌을 가로로 켜켜이,
#  돌 사이 짙은 틈 (모르타르 거의 없음, 그늘), 돌마다 밝기 / 색조 흔들림 + 앞으로 튀어나옴 흔들림 (높이 -> 법선)
#  출력 data/tex_gen/Ledge/{Ledge_Color.png, Ledge_NormalGL.png, Ledge_Roughness.png}. tile 1.2 m (재질 표)
import os, numpy as np, cv2
N = 1024; TILE = 1.2; px = N / TILE; rng = np.random.default_rng(1125)
out = os.path.expanduser('~/Downloads/CG/native/data/tex_gen/Ledge'); os.makedirs(out, exist_ok=True)
col = np.zeros((N, N, 3), np.float32); hgt = np.zeros((N, N), np.float32); gap = np.ones((N, N), np.float32)
y = 0.0
while y < TILE - 1e-6:
    h = rng.uniform(0.018, 0.055)
    if TILE - y - h < 0.03: h = TILE - y
    y0, y1 = int(round(y * px)), int(round((y + h) * px)); x = rng.uniform(0, TILE)
    start = x
    while True:
        L = rng.uniform(0.12, 0.45)
        if (x + L) - start > TILE - 0.12: L = start + TILE - x
        x0, x1 = int(round(x * px)), int(round((x + L) * px))
        tone = rng.uniform(0.75, 1.2); tint = np.array([rng.uniform(0.95, 1.05), 1.0, rng.uniform(0.88, 1.0)]) * tone
        base = np.array([0.30, 0.28, 0.25]) * tint
        if rng.uniform() < 0.25: base = base * np.array([1.05, 0.95, 0.85]) * 0.8   # 녹 / 흙 묻은 짙은 돌 (사진 갈색 기)   # 회갈색 (사진 해 받은 돌 대략, 어림)
        dz = rng.uniform(-0.6, 1.0)   # 앞으로 튀어나옴
        # 위 / 아래 변을 들쭉날쭉 (돌 모서리가 깨진 꼴): 부드러운 흔들림
        nn = max(2, (x1 - x0) // 12 + 2); et = np.interp(np.arange(x1 - x0), np.linspace(0, x1 - x0, nn), rng.uniform(0, 4, nn)); eb = np.interp(np.arange(x1 - x0), np.linspace(0, x1 - x0, nn), rng.uniform(0, 4, nn))
        for i_, xx in enumerate(range(x0, x1)):
            c = xx % N; t0 = y0 + int(et[i_]); b0 = y1 - int(eb[i_])
            col[y0:y1, c] = base; hgt[y0:y1, c] = dz
            gap[y0:max(t0 + 1, y0 + 1), c] = 0.0; gap[min(b0, y1 - 2):y1, c] = 0.0   # 깨진 변 = 짙은 틈
            gap[min(b0, y1 - 2) - 2:min(b0, y1 - 2), c] *= 0.55   # 돌 밑 그늘 (튀어나온 돌)
        for e in (x0, x1 - 1):
            for k in range(-2, 2): gap[y0:y1, (e + k) % N] = 0.0
        x += L
        if x - start >= TILE - 1e-6: break
    y += h
noise = cv2.GaussianBlur(rng.normal(0, 1, (N, N)).astype(np.float32), (0, 0), 1.2)
mott = cv2.GaussianBlur(rng.normal(0, 1, (N, N)).astype(np.float32), (0, 0), 6)
col = col * (1 + 0.1 * noise[..., None] + 0.12 * mott[..., None]); col = col * (0.08 + 0.92 * gap[..., None])
hgt = cv2.GaussianBlur(hgt * gap + noise * 0.15, (0, 0), 1.0)
gx = (np.roll(hgt, -1, 1) - np.roll(hgt, 1, 1)) * 2; gy = (np.roll(hgt, -1, 0) - np.roll(hgt, 1, 0)) * 2   # 원환 (이음 없음)
n = np.dstack([-gx * 2, gy * 2, np.ones_like(gx)]); n /= np.linalg.norm(n, axis=2, keepdims=True)
srgb = np.clip(np.where(col <= 0.0031308, col * 12.92, 1.055 * np.power(np.maximum(col, 0), 1 / 2.4) - 0.055), 0, 1)
cv2.imwrite(out + '/Ledge_Color.png', (srgb[..., ::-1] * 255).astype(np.uint8))
cv2.imwrite(out + '/Ledge_NormalGL.png', ((n * 0.5 + 0.5)[..., ::-1] * 255).astype(np.uint8))
cv2.imwrite(out + '/Ledge_Roughness.png', (np.clip(0.75 + 0.2 * (1 - gap), 0, 1) * 255).astype(np.uint8))
print('ok', out)
