#!/bin/zsh
# 장소 한 곳 점검: place.sh 이름 접두 간격 x0 x1 z0 z1 "파노번호들"
# -> shots/places/<이름>/vr_faces.jpg, eye.txt, eye0/, eye0s/
set -e
N=$1; PRE=$2; ST=$3; X0=$4; X1=$5; Z0=$6; Z1=$7; PANOS=$8
D=~/Downloads/CG/native/shots/places/$N; mkdir -p $D; cd ~/Downloads/CG/native
P=~/Downloads/CG/recon/.venv/bin/python
if [ -n "$PANOS" ]; then
$P -I - $D/vr_faces.jpg ${=PANOS} <<'PY'
import sys
from PIL import Image, ImageDraw
out, ps = sys.argv[1], sys.argv[2:]
S = Image.new('RGB', (4 * 400, len(ps) * 400))
for r, p in enumerate(ps):
    for k in range(4):
        im = Image.open(f'/Users/haechan/Downloads/CG/recon/vr_raw/pano{p}/{k}.jpg').resize((400, 400)); D = ImageDraw.Draw(im)
        D.rectangle((0, 0, 170, 16), fill=(0, 0, 0)); D.text((3, 2), f'{p} f{k}', fill=(255, 255, 0)); S.paste(im, (k * 400, r * 400))
S.save(out, quality=85)
PY
fi
$P -I tools/survey/make_poses_campus.py $PRE $ST $X0 $X1 $Z0 $Z1 7 > $D/eye.txt
wc -l < $D/eye.txt
bin/cau survey --poses $D/eye.txt --outdir $D/eye0 --spp 32 --w 960 --h 540 --time 2025-08-11T11:35 > $D/eye0.log 2>&1
rm -rf $D/eye0s; $P -I tools/survey/sheet4.py $D/eye0 $D/eye0s; ls $D/eye0s | wc -l
