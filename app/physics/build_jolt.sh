#!/bin/zsh
# 12-06 Jolt Physics (MIT, third_party/jolt, v5.7.0) 정적 라이브러리 + C 래퍼 (jolt_c.cpp) 를 clang++ 로 빌드 (cmake 없음).
#  결과: native/build/jolt/libcaujolt.a. 바뀐 .cpp 만 다시 컴파일 (목적 파일이 소스 / 머리 파일보다 새로우면 건너뜀).
#  CPU 부담: 동시 4 개, nice (사용자 기기 / 다른 세션과 같이 쓰는 맥). JOLT_JOBS 로 바꿈
set -e
NAT=${0:A:h:h:h}; J=$NAT/third_party/jolt; O=$NAT/build/jolt; mkdir -p $O/obj
# Jolt 와 래퍼가 꼭 같은 정의로 (Jolt 가 RegisterTypes 에서 설정 문자열을 맞춰 봄)
FLAGS=(-std=c++17 -O2 -DNDEBUG -arch arm64 -mmacosx-version-min=26.0 -ffp-contract=off -fno-fast-math -I$J -Wno-deprecated-declarations)
echo "$FLAGS" > $O/flags.new; if ! cmp -s $O/flags.new $O/flags.txt; then rm -f $O/obj/*.o(N); mv $O/flags.new $O/flags.txt; else rm -f $O/flags.new; fi
SRCS=(${(f)"$(cd $J && find Jolt -name '*.cpp' -not -path 'Jolt/Compute/DX12/*' -not -path 'Jolt/Compute/VK/*' -not -path 'Jolt/Compute/MTL/*' | sort)"})
NEWEST_H=$(find $J/Jolt -name '*.h' -newer $O/stamp 2>/dev/null | head -1)
[ -f $O/stamp ] || NEWEST_H=x
todo=()
for s in $SRCS; do o=$O/obj/${${s//\//_}%.cpp}.o; if [ -n "$NEWEST_H" ] || [ ! -f $o ] || [ $J/$s -nt $o ]; then todo+=("$J/$s|$o"); fi; done
W=$NAT/app/physics/jolt_c.cpp; WO=$O/obj/cau_jolt_c.o
if [ -n "$NEWEST_H" ] || [ ! -f $WO ] || [ $W -nt $WO ] || [ $NAT/app/physics/jolt_c.h -nt $WO ]; then todo+=("$W|$WO"); fi
if (( ${#todo} )); then
  echo "Jolt: ${#todo} 파일 컴파일 (동시 ${JOLT_JOBS:-4})"
  print -l -- $FLAGS > $O/flags.rsp
  printf '%s\n' $todo | nice -n 10 xargs -P ${JOLT_JOBS:-4} -n 1 zsh -c 'clang++ @'$O'/flags.rsp -c "${1%%|*}" -o "${1##*|}"' _
  rm -f $O/libcaujolt.a; libtool -static -o $O/libcaujolt.a $O/obj/*.o 2>&1 | grep -v 'has no symbols' || true
  touch $O/stamp
fi
[ -f $O/libcaujolt.a ] || { rm -f $O/libcaujolt.a; libtool -static -o $O/libcaujolt.a $O/obj/*.o; }
