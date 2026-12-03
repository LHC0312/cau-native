# 움직일 때 자글거림 재기 (12-03): bin/cau rtcap --yawrate 로 제자리 회전한 연속 프레임 (f###.png).
#  제자리 회전은 시차가 없어 이웃 프레임이 호모그래피 H = K R K^-1 로 정확히 겹침 -> 앞 프레임을 돌려 맞춘 뒤 차 = 깜빡임 + 끓음 (8 비트).
#   python -I tools/rt_flicker.py <폴더> <세로 fov 도> <도/프레임> [피치 도]
import sys, glob, numpy as np, cv2
fs = sorted(glob.glob(sys.argv[1] + '/f*.png')); fov = float(sys.argv[2]); dy = np.radians(float(sys.argv[3])); pt = np.radians(float(sys.argv[4]) if len(sys.argv) > 4 else 0)
I = [cv2.cvtColor(cv2.imread(f), cv2.COLOR_BGR2GRAY).astype(np.float32) for f in fs]
h, w = I[0].shape; f = h / 2 / np.tan(np.radians(fov) / 2); K = np.array([[f, 0, w / 2], [0, f, h / 2], [0, 0, 1]])
def Rx(a): c, s = np.cos(a), np.sin(a); return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
def Ry(a): c, s = np.cos(a), np.sin(a); return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
best = None
for sg in (1, -1):
    R = Rx(-pt) @ Ry(sg * dy) @ Rx(pt); H = K @ R @ np.linalg.inv(K)
    E = []
    for a, b in zip(I[:-1], I[1:]):
        wa = cv2.warpPerspective(a, H, (w, h), flags=cv2.INTER_LINEAR); m = cv2.warpPerspective(np.ones_like(a), H, (w, h)) > 0.99
        m[:8] = m[-8:] = False; m[:, :8] = m[:, -8:] = False; E.append(np.where(m, np.abs(wa - b), 0))
    E = np.stack(E); v = E[E > 0] if (E > 0).any() else E.ravel(); s = E.mean()
    if best is None or s < best[0]: best = (s, E)
E = best[1]; M = E.mean(0)
print(f'pairs {len(E)}  flicker {E.mean():.2f}  p99 {np.percentile(M, 99):.1f}  p999 {np.percentile(M, 99.9):.1f}')
import os
if os.environ.get('ROI'):   # 12-04: 화면 일부 (비율 x0,y0,x1,y1) 만의 깜빡임 (예: 도서관 핀 면)
    x0, y0, x1, y1 = [float(v) for v in os.environ['ROI'].split(',')]; R = E[:, int(y0 * h):int(y1 * h), int(x0 * w):int(x1 * w)]
    print(f'ROI flicker {R.mean():.2f}  p99 {np.percentile(R.mean(0), 99):.1f}')
cv2.imwrite(sys.argv[1] + '_flicker.jpg', cv2.applyColorMap(np.clip(cv2.resize(M, None, fx=0.5, fy=0.5) * 8, 0, 255).astype(np.uint8), cv2.COLORMAP_INFERNO))
