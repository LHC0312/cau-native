# 같은 시점 사진 | 렌더 짝 만들기.
#  - VR 파노 (공식 중앙대 VR 투어, recon/vr_raw/<판>/0..5.jpg, 자세 = recon/atl/pano_poses/poses.json 또는 atl/b310_surround/vr_poses.json)
#  - 드론 B 사진 (recon/B/img, 자세 = world.json cams = 사이트 setView 그대로)
# 쓰는 법 (recon venv):
#   ~/Downloads/CG/recon/.venv/bin/python -I native/tools/pair.py vr pano11764 --az 200 --el 5 --hfov 75 --time 2025-07-28T14:00 --out native/shots/x
#   ~/Downloads/CG/recon/.venv/bin/python -I native/tools/pair.py drone B12_000612 --time ... --out ...
# 결과: <out>/<이름>_photo.jpg, <이름>_render.png, <이름>_pair.jpg (왼쪽 사진, 오른쪽 렌더). 로드뷰 / 네이버 / 드론 A 그림은 쓰지 않음 (측정 전용).
import os, sys, json, math, argparse, subprocess
ENV = dict(os.environ)   # 엔진에 넘길 환경 (CAU_CUMULUS 등)
import numpy as np, cv2
CG = os.path.expanduser('~/Downloads/CG'); NAT = CG + '/native'
sys.path.insert(0, CG + '/3D-Dev-wt/gfx/tools/check/vrtour'); import vrlib

ap = argparse.ArgumentParser()
ap.add_argument('kind', choices=['vr', 'drone']); ap.add_argument('name')
ap.add_argument('--az', type=float); ap.add_argument('--el', type=float, default=0); ap.add_argument('--hfov', type=float, default=75)
ap.add_argument('--w', type=int, default=1280); ap.add_argument('--h', type=int, default=720)
ap.add_argument('--time', default='2025-07-28T14:00'); ap.add_argument('--spp', default='256')
ap.add_argument('--out', default=NAT + '/shots/pairs'); ap.add_argument('--tag', default='')
ap.add_argument('--extra', default='', help='엔진에 더 넘길 인자')
ap.add_argument('--metered', action='store_true', help='시점마다 측광 (옛 방식). 기본은 파노 하나 = 노출 하나')
a = ap.parse_args()
os.makedirs(a.out, exist_ok=True)
tag = a.name + (('_' + a.tag) if a.tag else '')
photo_p, render_p, pair_p = f'{a.out}/{tag}_photo.jpg', f'{a.out}/{tag}_render.png', f'{a.out}/{tag}_pair.jpg'
eng = [NAT + '/bin/cau', 'shot', '--spp', a.spp, '--time', a.time, '--out', render_p] + (a.extra.split() if a.extra else [])

if a.kind == 'vr':
    P = {}
    for f in (CG + '/recon/atl/b310_surround/vr_poses.json', CG + '/recon/atl/pano_poses/poses.json'):
        if os.path.exists(f): P.update(json.load(open(f)))
    p = dict(P[a.name]); C = np.array(p['C'], float)
    if '--time' not in sys.argv and os.path.exists(NAT + '/data/vr_sun.json'):   # VR 촬영 시각 (하늘 세션이 해 원반으로 잰 값)
        vs = json.load(open(NAT + '/data/vr_sun.json')).get(a.name, {})
        if vs.get('time'): eng[eng.index('--time') + 1] = vs['time']
        if vs.get('vis_km') and '--vis' not in a.extra: eng += ['--vis', str(vs['vis_km'])]   # 파노 날 가시거리 (하늘 세션, 해 반대쪽 맑은 하늘 색)
        if vs.get('cumulus') is not None:   # 낮은 갠날 적운 덮임 (하늘 세션 11-18): 엔진은 CAU_CUMULUS 로 받음, 맑은 날 (0) 은 --clouds 0 도
            ENV['CAU_CUMULUS'] = str(vs['cumulus'])
            if float(vs['cumulus']) == 0 and '--clouds' not in a.extra: eng += ['--clouds', '0']
    FX = json.load(open(NAT + '/data/pose_fix.json')).get(a.name, {}) if os.path.exists(NAT + '/data/pose_fix.json') else {}   # 네이티브 자세 보정 (방위 / 땅 위 높이)
    p['A0'] = p['A0'] + FX.get('dA0', 0.0)
    if 'C' in FX: C = np.array(FX['C'], float)   # 자리 보정 (pose_fix C = 맵 틀 카메라 x y z)
    if 'eye' in FX: eng += ['--eye', str(FX['eye'])]
    p['tx'] = FX.get('tx', p.get('tx', 0)); p['ty'] = FX.get('ty', p.get('ty', 0))   # 기울기 보정
    Rm = vrlib.rot_local_to_world(p['A0'], p.get('tx', 0), p.get('ty', 0))
    pano = vrlib.Pano(CG + '/recon/vr_raw/' + a.name)
    az = a.az if a.az is not None else p['A0']
    img, _ = pano.persp(Rm, az, a.el, a.hfov, a.w, a.h)
    cv2.imwrite(photo_p, img, [cv2.IMWRITE_JPEG_QUALITY, 92])
    cx, cz = 0.0, 0.0   # 엔진 = 맵 틀
    fovy = math.degrees(2 * math.atan(math.tan(math.radians(a.hfov) / 2) * a.h / a.w))
    pose = f"{C[0]-cx:.3f},{C[1]:.3f},{C[2]-cz:.3f},{math.radians(az):.5f},{math.radians(a.el):.5f},{fovy:.3f}"
    eng += ['--pose', pose, '--w', str(a.w), '--h', str(a.h)]
    # 노출: 파노는 한 장 노출이라 짝도 파노마다 EV 하나 (하늘 세션 11-18 밤 제안: 하늘이 많은 시점이 시점별 측광으로 약 3 배 어두웠음).
    #  기준 시점 = 파노 앞 (A0) 고도 0 화각 90 을 작게 측광해 data/pair_ev.json 에 (파노, 시각, 눈높이) 별로 둠
    if not a.metered and '--ev' not in eng:
        evp = NAT + '/data/pair_ev.json'; EV = json.load(open(evp)) if os.path.exists(evp) else {}
        tt = eng[eng.index('--time') + 1]   # 렌더 시각 (vr_sun) 으로 측광: 옛날엔 a.time (기본 07-28 14:00) 으로 재서 시각이 어긋났음
        cl = (['--clouds', '0'] if '--clouds' in eng and eng[eng.index('--clouds') + 1] == '0' else [])
        key = f"{a.name}|{tt}|{FX.get('eye', '')}|{FX.get('dA0', 0)}|{FX.get('C', '')}|cu{ENV.get('CAU_CUMULUS', '')}{'|c0' if cl else ''}"
        if key not in EV:
            fy = math.degrees(2 * math.atan(math.tan(math.radians(45)) * 270 / 480))
            ref = [NAT + '/bin/cau', 'shot', '--spp', '16', '--time', tt] + cl + (['--vis', eng[eng.index('--vis') + 1]] if '--vis' in eng else []) + [ '--out', '/dev/null', '--w', '480', '--h', '270',
                   '--pose', f"{C[0]:.3f},{C[1]:.3f},{C[2]:.3f},{math.radians(p['A0']):.5f},0,{fy:.3f}"] + (['--eye', str(FX['eye'])] if 'eye' in FX else [])
            r_ = subprocess.run(ref, capture_output=True, text=True, env=ENV); out = r_.stdout + r_.stderr
            import re; m = re.search(r'측광 EV100 ([-0-9.]+)', out)
            if m: EV[key] = float(m.group(1)); json.dump(EV, open(evp, 'w'), ensure_ascii=False, indent=1)
        if key in EV: eng += ['--ev', str(EV[key])]
else:
    if '--time' not in sys.argv:   # 드론 B 촬영 시각 어림 (data/drone_sun.json)
        DS = json.load(open(NAT + '/data/drone_sun.json')); tt = DS.get(a.name, DS['default'])['time']
        eng[eng.index('--time') + 1] = tt
    img = cv2.imread(CG + '/recon/B/img/' + a.name + '.jpg')
    if img is None: sys.exit('사진 없음 (드론 B 만 씀)')
    h0, w0 = img.shape[:2]; img = cv2.resize(img, (a.w, int(a.w * h0 / w0)), interpolation=cv2.INTER_AREA)
    cv2.imwrite(photo_p, img, [cv2.IMWRITE_JPEG_QUALITY, 92])
    CJ = json.load(open(CG + '/sites/310/live/site/cams.json'))   # 드론 B 자세 (맵 틀 p, dir, up, fov_v)
    c = CJ[a.name] if a.name in CJ else json.load(open(CG + '/sites/310/live/site/cams_joint.json'))[a.name]   # 12-02: 없으면 공동 최적화 자세 (왜곡 k 무시 -> 가장자리 어긋남)
    d = np.array(c['dir']); yaw = math.atan2(d[0], -d[2]); pitch = math.asin(max(-1, min(1, d[1])))
    eng += ['--pose', f"{c['p'][0]:.3f},{c['p'][1]:.3f},{c['p'][2]:.3f},{yaw:.5f},{pitch:.5f},{c['fov_v']:.3f}", '--w', str(img.shape[1]), '--h', str(img.shape[0])]
print((f"CAU_CUMULUS={ENV['CAU_CUMULUS']} " if 'CAU_CUMULUS' in ENV else '') + ' '.join(eng), flush=True)
subprocess.run(eng, check=True, env=ENV)
r = cv2.imread(render_p); ph = cv2.imread(photo_p)
r = cv2.resize(r, (ph.shape[1], ph.shape[0]))
pair = np.concatenate([ph, np.full((ph.shape[0], 8, 3), 255, np.uint8), r], 1)
for txt, x in (('photo ' + a.name, 12), ('render (native path tracer)', ph.shape[1] + 20)):
    cv2.putText(pair, txt, (x, 30), cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 0, 0), 4, cv2.LINE_AA); cv2.putText(pair, txt, (x, 30), cv2.FONT_HERSHEY_SIMPLEX, 0.8, (255, 255, 255), 1, cv2.LINE_AA)
cv2.imwrite(pair_p, pair, [cv2.IMWRITE_JPEG_QUALITY, 90])
print(pair_p)
