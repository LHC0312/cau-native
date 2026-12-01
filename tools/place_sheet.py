# 장소 한 판 (11-22, 사용자 "한번에 함께 고쳐서 조화가 될때까지"): 장소 기준 문서 (docs/standards/<장소>.json) 의 고정 시점 전부를
#  같은 노출로 짝 (사진 | 렌더) 을 만들어 한 장 판으로. 고칠 때마다 판 전체를 다시 보고 함께 고침 (한 시점만 보고 좌표 고치기 금지)
#  ~/Downloads/CG/recon/.venv/bin/python -I native/tools/place_sheet.py pond_garden [태그]
#  기준 json: {"pano": "pano11838", "ev": 12.3, "views": [[az, el, hfov], ...]}
import os, sys, json, subprocess, numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'
place = sys.argv[1]; tag = sys.argv[2] if len(sys.argv) > 2 else 'now'
S = json.load(open(f'{NAT}/docs/standards/{place}.json'))
out = f'{NAT}/shots/sheets/{place}'; os.makedirs(out, exist_ok=True)
rows = []
for az, el, hf in S['views']:
    t = f'{tag}_{int(az)}'
    subprocess.run([CG + '/recon/.venv/bin/python', '-I', NAT + '/tools/pair.py', 'vr', S['pano'], '--az', str(az), '--el', str(el), '--hfov', str(hf),
                    '--tag', t, '--spp', str(S.get('spp', 96)), '--extra', f"--ev {S['ev']}", '--out', out], check=True, capture_output=True)
    ph = cv2.imread(f"{out}/{S['pano']}_{t}_photo.jpg"); rd = cv2.imread(f"{out}/{S['pano']}_{t}_render.png")
    ph, rd = cv2.resize(ph, (640, 360)), cv2.resize(rd, (640, 360))
    cv2.putText(ph, f'photo az{int(az)}', (8, 22), 0, 0.6, (255, 255, 255), 2); cv2.putText(rd, f'render {tag}', (8, 22), 0, 0.6, (255, 255, 255), 2)
    rows.append(np.hstack([ph, rd]))
cols = 2; grid = []
for i in range(0, len(rows), cols):
    r = rows[i:i + cols]
    while len(r) < cols: r.append(np.zeros_like(rows[0]))
    grid.append(np.hstack([np.pad(x, ((4, 4), (4, 4), (0, 0))) for x in r]))
cv2.imwrite(f'{out}/sheet_{tag}.jpg', np.vstack(grid), [cv2.IMWRITE_JPEG_QUALITY, 82])
print(f'{out}/sheet_{tag}.jpg')
