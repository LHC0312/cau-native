#!/bin/zsh
# 12-04 시험 기기 (사용자 M1 맥북) 에서 짧게 재기: 스왑 여유를 1 초마다 보고 150 MB 밑이면 바로 끔, 끝나면 프로세스 정리.
#  쓰기 (M1 에서): m1_run.sh <로그> <cau 인자...>    예: m1_run.sh rt_raster.log rtcap --raster 1 --pipe 1 --w 2560 --h 1600 --scale 0.5 --display 1 --frames 300 --save 0 --yawrate 30
cd ~/cau_dbg/r
LOG=$1; shift
free=$(sysctl -n vm.swapusage | sed -E 's/.*free = ([0-9.]+)M.*/\1/')
echo "시작 전 스왑 여유 ${free} MB" | tee $LOG
if (( ${free%.*} < 400 )); then echo "스왑 여유 부족 -> 안 돌림" | tee -a $LOG; exit 1; fi
MallocLargeCache=0 ./CAU.app/Contents/MacOS/cau "$@" >> $LOG 2>&1 &
P=$!
minfree=99999
while kill -0 $P 2>/dev/null; do
  f=$(sysctl -n vm.swapusage | sed -E 's/.*free = ([0-9.]+)M.*/\1/'); f=${f%.*}
  (( f < minfree )) && minfree=$f
  if (( f < 150 )); then echo "스왑 여유 ${f} MB < 150 -> 끔" | tee -a $LOG; kill -9 $P; break; fi
  sleep 1
done
wait $P 2>/dev/null
echo "끝: 최소 스왑 여유 ${minfree} MB" | tee -a $LOG
pkill -9 -f "CAU.app/Contents/MacOS/cau" 2>/dev/null; true
