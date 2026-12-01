#!/bin/zsh
# 화소 물체 / 타일 재질: ident.sh 장소 "시점이름 x,y x,y" ["..."]   (eye.txt 의 시점, 960x540)
N=$1; shift; ARGS=("$@"); D=~/Downloads/CG/native/shots/places/$N; cd ~/Downloads/CG/native
P=~/Downloads/CG/recon/.venv/bin/python; T=~/Downloads/CG/native/tools/survey
: > $D/id.txt; for a in "${ARGS[@]}"; do w=(${=a}); grep "^${w[1]} " $D/eye.txt >> $D/id.txt; done
CAU_INSTLIST=1 CAU_DBG=5 CAU_LIN=1 bin/cau survey --poses $D/id.txt --outdir $D/k5 --spp 1 --w 960 --h 540 --ext png 2>&1 | grep '^INST' > $D/inst.txt
CAU_DBG=6 CAU_LIN=1 bin/cau survey --poses $D/id.txt --outdir $D/k6 --spp 1 --w 960 --h 540 --ext png > /dev/null 2>&1
CAU_INSTLIST=1 CAU_DBG=7 CAU_LIN=1 bin/cau survey --poses $D/id.txt --outdir $D/k7 --spp 1 --w 960 --h 540 --ext png 2>&1 | grep '^GEO' > $D/geo.txt
cd $D; for a in "${ARGS[@]}"; do w=(${=a}); n=${w[1]}; echo "== $(grep "^$n " id.txt)"; for xy in ${w[2,-1]}; do echo "$xy $($P -I $T/pick.py inst.txt k5 k6 $n $xy | cut -d' ' -f2-) / $($P -I $T/pickgeo.py geo.txt k7 $n $xy | cut -d' ' -f3-)"; done; done
