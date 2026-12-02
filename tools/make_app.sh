#!/bin/zsh
# CAU.app + .dmg 만들기 (12-03). 쓰기: tools/make_app.sh <출력 폴더> [판 이름]
#  1) 엔진이 실제로 여는 파일을 open() 가로채기로 추적 (짧은 촬영 한 번) -> 그 파일만 CAU.app/Contents/Resources/CG/ 에 원래 짜임 그대로
#  2) 실행 파일 Contents/MacOS/cau, Info.plist, 아이콘 (대표 렌더에서), 임시 서명 (ad-hoc; 개발자 인증서가 없어 공증은 못 함)
#  3) CAU.app + 응용 프로그램 바로가기를 담은 압축 dmg
#  엔진은 Bundle.main.resourcePath/CG 를 자료 뿌리로 씀 (Campus.swift CG_ROOT)
set -e
OUT=${1:?출력 폴더}; VER=${2:-$(date +%Y.%m.%d)}
NAT=${0:A:h:h}; CG=${NAT:h}
mkdir -p $OUT; T=$(mktemp -d $OUT/build.XXXX)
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
  CAU_TRACE_OUT=$T/paths.txt CAU_TRACE_ROOT=$CG/ DYLD_INSERT_LIBRARIES=$T/tr.dylib $NAT/bin/cau shot --treedensity $d --spp 1 --w 64 --h 36 --out $T/t.png > $T/trace_$d.log 2>&1
done
sort -u $T/paths.txt | sed 's#/$##' > $T/u.txt
APP=$OUT/CAU.app; rm -rf $APP; R=$APP/Contents/Resources/CG; mkdir -p $APP/Contents/MacOS $R
n=0; while read p; do [ -f "$p" ] || continue; r=${p#$CG/}; case "$r" in native/bin/*) continue;; esac; mkdir -p "$R/${r:h}"; cp "$p" "$R/$r"; n=$((n+1)); done < $T/u.txt
mkdir -p $R/native/app/shaders && cp $NAT/app/shaders/* $R/native/app/shaders/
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
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
</dict></plist>
EOF
cp $NAT/../native/data/app/ATTRIBUTION.md $APP/Contents/Resources/ 2>/dev/null || true
codesign --force --deep --sign - $APP
# 3) dmg
D=$T/dmg; mkdir -p $D; cp -R $APP $D/; ln -s /Applications $D/Applications
cp $NAT/data/app/README.txt $D/"읽어 주세요.txt" 2>/dev/null || true
rm -f $OUT/CAU-native-macos.dmg
hdiutil create -volname "중앙대 실사 캠퍼스" -srcfolder $D -ov -format UDZO -fs HFS+ $OUT/CAU-native-macos.dmg >/dev/null
rm -rf $T
ls -la $OUT/CAU-native-macos.dmg; shasum -a 256 $OUT/CAU-native-macos.dmg
