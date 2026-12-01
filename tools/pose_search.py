# 파노 자세 찾기 (11-25): 자세 근사가 틀린 파노 (pano11635 / pano11603, 짝이 통째로 다른 자리) 를 이 엔진 세계로 맞춤.
#  후보 자리 (x, z 격자) 마다 이 엔진으로 4 방향 (화각 90) 을 낮은 해상도로 그리고, 사진 4 방향 (같은 화각, 고도 0) 과 '윤곽 (그래디언트 방향 무시한 크기)' 을
#  방위 띠 (원통, 0.5 도 / 칸) 로 펴서 둘레 방향으로 밀며 맞춤 (방위 A0 도 같이). 점수 = 정규 상관. 높이 = 땅 + 눈 (eye, 1.5 가정)
#  쓰는 법: pose_search.py pano 반경 간격 [eye]   -> 가장 좋은 (x, z, dA) 와 둘째 (3 m 넘게 떨어진) 점수
import os, sys, json, math, subprocess, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'
sys.path.insert(0, CG + '/3D-Dev-wt/gfx/tools/check/vrtour'); import vrlib
name, R, step = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]); eye = float(sys.argv[4]) if len(sys.argv) > 4 else 1.5
P = {}
for f in (CG + '/recon/atl/b310_surround/vr_poses.json', CG + '/recon/atl/pano_poses/poses.json'): P.update(json.load(open(f)))
p = dict(P[name]); C0 = np.array(p['C'], float)
if os.environ.get('CENTER'): cx_, cz_ = map(float, os.environ['CENTER'].split(',')); C0 = np.array([cx_, C0[1], cz_])
Rm = vrlib.rot_local_to_world(p['A0'], p.get('tx', 0), p.get('ty', 0))
pano = vrlib.Pano(CG + '/recon/vr_raw/' + name)
S = 192; OUT = f'/private/tmp/claude-501/-Users-haechan-Downloads-CG-native/09838065-2e83-4470-be2a-4686e1c41a9c/scratchpad/ps_{name}' + os.environ.get('TAG', ''); os.makedirs(OUT, exist_ok=True)
def strip(faces):   # faces[k] = 화각 90 정사각 (방위 90k 가운데) -> 방위 띠 (720 칸) x 고도 (-20~+30, 100 칸) 윤곽 크기
    W, Hs = 720, 100; out = np.zeros((Hs, W), np.float32); f = (S / 2) / math.tan(math.radians(45))
    az = (np.arange(W) + 0.5) * 0.5; el = 30 - (np.arange(Hs) + 0.5) * 0.5
    for k, im in enumerate(faces):
        g = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY).astype(np.float32); g = cv2.GaussianBlur(g, (3, 3), 0)
        mag = np.hypot(cv2.Sobel(g, cv2.CV_32F, 1, 0), cv2.Sobel(g, cv2.CV_32F, 0, 1)); mag = mag / (mag.mean() + 1e-6)
        da = ((az - 90 * k + 180) % 360) - 180; sel = np.abs(da) <= 45
        A, E = np.meshgrid(np.radians(da[sel]), np.radians(el))
        u = S / 2 + f * np.tan(A); v = S / 2 - f * np.tan(E) / np.cos(A)
        out[:, sel] = cv2.remap(mag, u.astype(np.float32), v.astype(np.float32), cv2.INTER_LINEAR)
    return np.log1p(out)
# 사진 띠 (방위는 지금 자세 A0 기준 세계 방위)
ph = []
for k in range(4):
    img, _ = pano.persp(Rm, 90 * k, 0, 90, S, S); ph.append(img)
PS = strip(ph); PS = (PS - PS.mean()) / (PS.std() + 1e-6)
cv2.imwrite(OUT + '/photo_strip.jpg', np.clip(PS * 40 + 128, 0, 255).astype(np.uint8))
xs = np.arange(-R, R + 1e-6, step); poses = []
for dx in xs:
    for dz in xs:
        x, z = C0[0] + dx, C0[2] + dz
        for k in range(4): poses.append(f'c_{dx:+.1f}_{dz:+.1f}_{k} {x:.2f} {z:.2f} {90 * k} 0 90 {eye}')
open(OUT + '/poses.txt', 'w').write('\n'.join(poses) + '\n')
((lambda *a, **k: None) if os.environ.get('REUSE') else subprocess.run)([NAT + '/bin/cau', 'survey', '--poses', OUT + '/poses.txt', '--outdir', OUT + '/r', '--spp', '2', '--w', str(S), '--h', str(S)], cwd=NAT, capture_output=True)
res = []
for dx in xs:
    for dz in xs:
        fs = [cv2.imread(f'{OUT}/r/c_{dx:+.1f}_{dz:+.1f}_{k}.jpg') for k in range(4)]
        if any(f is None for f in fs): continue
        RS = strip(fs); RS = (RS - RS.mean()) / (RS.std() + 1e-6)
        # 둘레 방향 밀기 (방위 -30~+30 도, 0.5 도 칸) -> 가장 좋은 상관
        best = (-9, 0)
        for sh in range(-int(os.environ.get('YAW', '30')) * 2, int(os.environ.get('YAW', '30')) * 2 + 1):
            c = float((PS * np.roll(RS, sh, axis=1)).mean())
            if c > best[0]: best = (c, sh * 0.5)
        res.append((best[0], dx, dz, best[1]))
res.sort(reverse=True)
b = res[0]; sec = next((r for r in res if math.hypot(r[1] - b[1], r[2] - b[2]) > 3), None)
print(f'{name}: 지금 C {C0[[0, 2]].round(2).tolist()} A0 {p["A0"]:.2f}')
for r in res[:8]: print(f'  score {r[0]:.3f}  x {C0[0] + r[1]:.2f} z {C0[2] + r[2]:.2f}  dA {r[3]:+.1f}  (d {r[1]:+.1f}, {r[2]:+.1f})')
print('  둘째 (3 m 밖)', sec and f'{sec[0]:.3f} d ({sec[1]:+.1f},{sec[2]:+.1f})', ' 지금 자리 점수', next((r[0] for r in res if r[1] == 0 and r[2] == 0), None))
json.dump({'pano': name, 'best': b, 'second': sec, 'top': res[:20]}, open(OUT + '/result.json', 'w'))
