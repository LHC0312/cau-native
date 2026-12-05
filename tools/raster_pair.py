#!/usr/bin/env python3
# 12-04 같은 시점 경로 추적 | 래스터 짝 (래스터 길 화질 비교). 노출은 같은 EV 로 고정 (빛 세기를 그대로 비교)
#  쓰기: raster_pair.py <이름> <x> <z> <yaw 도> <pitch 도> <fov 도> [--eye 1.6] [--ev 13.7] [--spp 256] [--out shots/raster1204] [--rargs "..."] [--skip-pt]
import argparse, os, subprocess, sys, math
from PIL import Image, ImageDraw, ImageFont

ap = argparse.ArgumentParser()
ap.add_argument('name'); ap.add_argument('x', type=float); ap.add_argument('z', type=float)
ap.add_argument('yaw', type=float); ap.add_argument('pitch', type=float); ap.add_argument('fov', type=float)
ap.add_argument('--eye', default='1.6'); ap.add_argument('--ev', default='13.7'); ap.add_argument('--spp', default='256')
ap.add_argument('--w', type=int, default=1280); ap.add_argument('--h', type=int, default=720)
ap.add_argument('--out', default=None); ap.add_argument('--rargs', default=''); ap.add_argument('--tag', default='')
ap.add_argument('--skip-pt', action='store_true'); ap.add_argument('--time', default=None)
ap.add_argument('--scale', default='0.5'); ap.add_argument('--lin', action='store_true')   # 선형 HDR (CAU_LIN: sqrt(c / 16), 톤 / 화이트 밸런스 없음) -> 영역 빛 세기 비교용
a = ap.parse_args()
nat = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out = a.out or os.path.join(nat, 'shots', 'raster1204'); os.makedirs(out, exist_ok=True)
pose = f"{a.x},0,{a.z},{math.radians(a.yaw)},{math.radians(a.pitch)},{a.fov}"
common = ['--pose', pose, '--eye', a.eye, '--ev', a.ev] + (['--time', a.time] if a.time else [])
L = '_lin' if a.lin else ''
env = dict(os.environ, **({'CAU_LIN': '1'} if a.lin else {}))
pt = os.path.join(out, f'{a.name}_pt{L}.png'); ra = os.path.join(out, f'{a.name}_raster{a.tag}{L}.png')
if not (a.skip_pt and os.path.exists(pt)):
    subprocess.run([os.path.join(nat, 'bin', 'cau'), 'shot', '--raster', '0', '--w', str(a.w), '--h', str(a.h), '--spp', a.spp, '--out', pt] + common, check=True, stderr=subprocess.DEVNULL, env=env)
tmp = os.path.join(out, '_rt'); os.makedirs(tmp, exist_ok=True)
r = subprocess.run([os.path.join(nat, 'bin', 'cau'), 'rtcap', '--raster', '1', '--w', str(a.w), '--h', str(a.h), '--scale', a.scale, '--display', '1', '--frames', '48', '--save', '1', '--outdir', tmp] + common + a.rargs.split(), capture_output=True, text=True, env=env)
for ln in r.stderr.splitlines():
    if '실시간' in ln or '래스터:' in ln: print(ln)
os.replace(os.path.join(tmp, 'f047.png'), ra)
A, B = Image.open(pt).convert('RGB'), Image.open(ra).convert('RGB').resize((a.w, a.h))
S = Image.new('RGB', (a.w * 2 + 8, a.h + 36), (20, 20, 20)); S.paste(A, (0, 36)); S.paste(B, (a.w + 8, 36))
d = ImageDraw.Draw(S)
try: f = ImageFont.truetype('/System/Library/Fonts/AppleSDGothicNeo.ttc', 22)
except Exception: f = None
d.text((10, 6), f'경로 추적 (기준, {a.spp} spp)  {a.name}', fill=(255, 255, 255), font=f)
d.text((a.w + 18, 6), f'래스터 (렌더 0.5 + MetalFX 시간 확대) {a.tag}', fill=(255, 255, 255), font=f)
sp = os.path.join(out, f'pair_{a.name}{a.tag}{L}.jpg'); S.save(sp, quality=90); print(sp)
