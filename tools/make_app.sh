#!/bin/zsh
# CAU.app + .dmg 만들기 (12-03). 쓰기: tools/make_app.sh <출력 폴더> [판 이름]
#  1) 엔진이 실제로 여는 파일을 open() 가로채기로 추적 (짧은 촬영 한 번) -> 그 파일만 CAU.app/Contents/Resources/CG/ 에 원래 짜임 그대로
#  2) 실행 파일 Contents/MacOS/cau, Info.plist, 아이콘 (대표 렌더에서), 서명: 키체인에 'Developer ID Application' 이 있으면 그것 (hardened runtime + 시각 도장), 없으면 임시 (ad-hoc)
#  3) CAU.app + 응용 프로그램 바로가기를 담은 압축 dmg. 서명했고 CAU_NOTARY_KEY (.p8 경로) / CAU_NOTARY_KEY_ID / CAU_NOTARY_ISSUER 가 있으면 dmg 서명 -> 공증 (notarytool) -> 붙이기 (stapler)
#     예: CAU_NOTARY_KEY=~/Downloads/AuthKey_XXXX.p8 CAU_NOTARY_KEY_ID=XXXX CAU_NOTARY_ISSUER=<uuid> tools/make_app.sh ~/out
#  엔진은 Bundle.main.resourcePath/CG 를 자료 뿌리로 씀 (Campus.swift CG_ROOT)
set -e
OUT=${1:?출력 폴더}; VER=${2:-$(date +%Y.%m.%d)}
NAT=${0:A:h:h}; CG=${NAT:h}
mkdir -p $OUT; T=$(mktemp -d $OUT/build.XXXX)
# 0) 구운 세계 팩 (12-06 P1, data/cooked/world.pack): 번들은 소스가 없어 다시 지을 수 없으므로 먼저 굽고 꼭 넣음
$NAT/bin/cau cook > $T/cook.log 2>&1 || { echo '팩 굽기 실패'; tail -5 $T/cook.log; exit 1 }
# 0b) 12-06 물리 구운 형상 (data/cooked/physics_raster.bin / physics_pt.bin, Jolt 직렬화): 번들 안에는 쓸 수 없어 없으면 켤 때마다 지음 (M4 약 3 s)
#  -> 렌더러마다 물리 시험 (떨어뜨리기만, 창 잠깐) 을 돌려 만들고 넣음
for rr in 1 0; do CAU_PHYSTEST=drop $NAT/bin/cau play --raster $rr > $T/phys_$rr.log 2>&1 || true; grep -h '물리 (Jolt' $T/phys_$rr.log | head -1 | cut -c1-120; done
# 1) 추적
cat > $T/tr.c <<'EOF'
#include <stdio.h>
#include <fcntl.h>
#include <stdarg.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#define DYLD_INTERPOSE(_r,_o) __attribute__((used)) static struct{const void*r;const void*o;} _interpose_##_o __attribute__((section("__DATA,__interpose")))={(const void*)(unsigned long)&_r,(const void*)(unsigned long)&_o};
static void lg(const char*p){ const char*o=getenv("CAU_TRACE_OUT"); const char*r=getenv("CAU_TRACE_ROOT"); if(p&&o&&r&&strncmp(p,r,strlen(r))==0){ int fd=open(o,O_WRONLY|O_APPEND|O_CREAT,0644); if(fd>=0){write(fd,p,strlen(p));write(fd,"\n",1);close(fd);} } }
int my_open(const char*p,int f,...){ va_list a; va_start(a,f); int m=va_arg(a,int); va_end(a); lg(p); return open(p,f,m);} DYLD_INTERPOSE(my_open,open)
int my_openat(int d,const char*p,int f,...){ va_list a; va_start(a,f); int m=va_arg(a,int); va_end(a); lg(p); return openat(d,p,f,m);} DYLD_INTERPOSE(my_openat,openat)
FILE* my_fopen(const char*p,const char*m){ lg(p); return fopen(p,m);} DYLD_INTERPOSE(my_fopen,fopen)
EOF
clang -dynamiclib -o $T/tr.dylib $T/tr.c
for d in 1 0.5; do   # 큰 기기 / 작은 기기 (잎 밀도) 둘 다
  NP=0; [ $d = 1 ] && NP=1   # 12-06: 잎 밀도 1 은 팩 없이 지음 (원본 자료를 다 추적, 0.5 팩을 덮어쓰지 않게)
  CAU_NOPACK=$NP CAU_TRACE_OUT=$T/paths.txt CAU_TRACE_ROOT=$CG/ DYLD_INSERT_LIBRARIES=$T/tr.dylib $NAT/bin/cau shot --treedensity $d --spp 1 --w 64 --h 36 --out $T/t.png > $T/trace_$d.log 2>&1
done
# 12-04 래스터 길 (하늘 가림 프로브 data/probes/skyvis.bin 등)
CAU_TRACE_OUT=$T/paths.txt CAU_TRACE_ROOT=$CG/ DYLD_INSERT_LIBRARIES=$T/tr.dylib $NAT/bin/cau shot --raster 1 --spp 1 --w 64 --h 36 --out $T/t.png > $T/trace_raster.log 2>&1
sort -u $T/paths.txt | sed 's#/$##' > $T/u.txt
APP=$OUT/CAU.app; rm -rf $APP; R=$APP/Contents/Resources/CG; mkdir -p $APP/Contents/MacOS $R
n=0; while read p; do [ -f "$p" ] || continue; r=${p#$CG/}; case "$r" in native/bin/*) continue;; esac; mkdir -p "$R/${r:h}"; cp "$p" "$R/$r"; n=$((n+1)); done < $T/u.txt
mkdir -p $R/native/app/shaders && cp $NAT/app/shaders/* $R/native/app/shaders/
mkdir -p $R/native/data/cooked && cp $NAT/data/cooked/world.pack $R/native/data/cooked/   # 12-06: 구운 세계 팩 (추적에 안 잡혀도)
cp $NAT/data/cooked/physics_*.bin $R/native/data/cooked/ 2>/dev/null || echo '물리 구운 형상 없음 (켤 때 지음)'   # 12-06 Jolt 형상
mkdir -p $R/native/app/physics $R/native/third_party/jolt && cp $NAT/app/physics/props.json $R/native/app/physics/ && cp $NAT/third_party/jolt/LICENSE $R/native/third_party/jolt/   # 12-06 동적 시범 물체 (안정 ID), Jolt MIT 라이선스
cp $NAT/data/tex_dl/LICENSES.md $R/native/data/tex_dl/ 2>/dev/null || true
echo "자료 $n 파일, $(du -sh $R | cut -f1)"
# 2) 실행 파일, Info.plist, 아이콘, 서명
cp $NAT/bin/cau $APP/Contents/MacOS/cau
ICON=$NAT/data/app/icon_1024.png
if [ -f $ICON ]; then
  IS=$T/CAU.iconset; mkdir -p $IS
  for s in 16 32 128 256 512; do sips -z $s $s $ICON --out $IS/icon_${s}x${s}.png >/dev/null; sips -z $((s*2)) $((s*2)) $ICON --out $IS/icon_${s}x${s}@2x.png >/dev/null; done
  iconutil -c icns $IS -o $APP/Contents/Resources/CAU.icns
fi
cat > $APP/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>CAU</string>
  <key>CFBundleDisplayName</key><string>중앙대 실사 캠퍼스</string>
  <key>CFBundleIdentifier</key><string>io.github.lhc0312.cau-native</string>
  <key>CFBundleExecutable</key><string>cau</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>CAU</string>
  <key>CFBundleShortVersionString</key><string>$VER</string>
  <key>CFBundleVersion</key><string>$VER</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSEnvironment</key><dict><key>MallocLargeCache</key><string>0</string><key>SWIFT_DETERMINISTIC_HASHING</key><string>1</string></dict>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
</dict></plist>
EOF
cp $NAT/../native/data/app/ATTRIBUTION.md $APP/Contents/Resources/ 2>/dev/null || true
SID=${CAU_SIGN_ID:-$(security find-identity -v -p codesigning | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"')}
if [ -n "$SID" ]; then echo "서명: $SID"; codesign --force --options runtime --timestamp --sign "$SID" $APP; codesign --verify --strict --verbose=1 $APP
else echo "Developer ID 인증서 없음 -> 임시 서명 (받는 사람이 처음 열 때 '그래도 열기')"; codesign --force --deep --sign - $APP; fi
# 3) dmg
D=$T/dmg; mkdir -p $D; cp -R $APP $D/; ln -s /Applications $D/Applications
cp $NAT/data/app/README.txt $D/"읽어 주세요.txt" 2>/dev/null || true
rm -f $OUT/CAU-native-macos.dmg
# -srcfolder 는 /Volumes/<이름> 에 붙여 복사하는데, 그 경로에서 서명된 앱을 실행한 적이 있으면 macOS 앱 보호가 막음 ("작업이 허용되지 않음") -> 빈 이미지를 임시 지점에 붙여 복사
MB=$(( $(du -sm $D | cut -f1) * 12 / 10 + 20 ))
hdiutil create -volname "중앙대 실사 캠퍼스" -size ${MB}m -fs HFS+ -type UDIF -ov $T/rw.dmg >/dev/null
mkdir -p $T/mnt; hdiutil attach $T/rw.dmg -mountpoint $T/mnt -nobrowse -noverify >/dev/null
ditto $D $T/mnt; hdiutil detach $T/mnt >/dev/null
hdiutil convert $T/rw.dmg -format UDZO -ov -o $OUT/CAU-native-macos.dmg >/dev/null
if [ -n "$SID" ]; then
  codesign --timestamp --sign "$SID" $OUT/CAU-native-macos.dmg
  if [ -n "$CAU_NOTARY_KEY" ] && [ -n "$CAU_NOTARY_KEY_ID" ] && [ -n "$CAU_NOTARY_ISSUER" ]; then
    xcrun notarytool submit $OUT/CAU-native-macos.dmg --key ${~CAU_NOTARY_KEY} --key-id $CAU_NOTARY_KEY_ID --issuer $CAU_NOTARY_ISSUER --wait --timeout 30m | tee $OUT/notary.log
    grep -q "status: Accepted" $OUT/notary.log || { echo "공증 실패: xcrun notarytool log <id> 로 까닭 보기"; exit 1; }
    xcrun stapler staple $OUT/CAU-native-macos.dmg && xcrun stapler validate $OUT/CAU-native-macos.dmg
    spctl -a -t open --context context:primary-signature -v $OUT/CAU-native-macos.dmg
  fi
fi
rm -rf $T
ls -la $OUT/CAU-native-macos.dmg; shasum -a 256 $OUT/CAU-native-macos.dmg
