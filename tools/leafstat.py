# 짝 사진 / 렌더의 잎 화소 색도와 밝기 (선형): R/G, B/G 가운데값, 잎 / 밝은 포장 밝기 비, p90 / p50 대비
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/leafstat.py shots/pairs/r19/pano11764_az120bed
import sys, cv2, numpy as np
for pre in sys.argv[1:]:
    for k, f in (('photo', pre + '_photo.jpg'), ('render', pre + '_render.png')):
        im = cv2.imread(f).astype(np.float32)[:, :, ::-1] / 255
        lin = np.where(im <= 0.04045, im / 12.92, ((im + 0.055) / 1.055) ** 2.4); R, G, B = lin[..., 0], lin[..., 1], lin[..., 2]
        lum = 0.2126 * R + 0.7152 * G + 0.0722 * B
        m = (G > 0.9 * R) & (G > 1.4 * B) & (G > 0.004)   # 노란 연두까지
        pv = (np.abs(R - G) < 0.03) & (np.abs(B - G) < 0.04) & (lum > 0.15)
        lm = lum[m]
        print(pre.split('/')[-1], k, 'n %d R/G %.2f B/G %.2f leaf/pave %.2f p90/p50 %.1f' % (m.sum(), np.median(R[m] / G[m]), np.median(B[m] / G[m]), np.median(lm) / np.median(lum[pv]), np.percentile(lm, 90) / np.median(lm)))
