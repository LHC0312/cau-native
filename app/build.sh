#!/bin/zsh
# 빌드: Xcode 없이 명령줄 도구의 swiftc 로. 셰이더는 실행할 때 컴파일 (app/shaders).
#  ../bin/cau.new 로 빌드한 뒤 성공하면 한 번에 바꿈 (돌고 있는 bin/cau play 가 반쯤 쓴 파일을 보지 않게)
set -e
cd "$(dirname "$0")"
mkdir -p ../bin
# 12-06 물리: Jolt (third_party/jolt, MIT) 정적 라이브러리 + C 다리 (physics/jolt_c.*). 바뀐 파일만 다시 컴파일
physics/build_jolt.sh
swiftc -O -wmo -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macosx26.0 \
  -framework Metal -framework MetalFX -framework AppKit -framework QuartzCore -framework ImageIO \
  -import-objc-header physics/jolt_c.h -L ../build/jolt -lcaujolt -lc++ \
  src/*.swift physics/*.swift -o ../bin/cau.new.$$
mv -f ../bin/cau.new.$$ ../bin/cau
echo "빌드 끝: ../bin/cau"
