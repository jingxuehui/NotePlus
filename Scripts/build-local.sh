#!/usr/bin/env bash
set -euo pipefail

# 当前环境的 SwiftPM/XCBuild 在解析工程时异常（Unknown error parsing property list），
# 此脚本用 swiftc + clang 直接编译链接，产出可用于本地验收的可执行文件。
# 在正常 Xcode/SwiftPM 环境中仍推荐直接使用 swift build 或打开 Package.swift。

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${NP_BUILD_DIR:-$ROOT/.build-local}"
# 版本号：发版脚本通过 NP_VERSION 注入（如 1.1.0），本地构建默认 1.0
NP_VERSION="${NP_VERSION:-1.0}"
NP_BUILD_NUMBER="${NP_BUILD_NUMBER:-1}"
mkdir -p "$BUILD/module" "$BUILD/clang/CScintillaBridge"

cat > "$BUILD/clang/CScintillaBridge/module.modulemap" <<EOF
module CScintillaBridge {
  header "$ROOT/Sources/CScintillaBridge/include/ScintillaBridge.h"
  export *
}
EOF

cd "$ROOT"

swiftc -emit-module -module-name NotePlusCore Sources/NotePlusCore/*.swift -o "$BUILD/module/NotePlusCore.swiftmodule"
swiftc -wmo -emit-object -module-name NotePlusCore Sources/NotePlusCore/*.swift -o "$BUILD/core.o"
swiftc -wmo -emit-object -module-name NotePlusPlus -I "$BUILD/module" \
  -I "$BUILD/clang" Sources/NotePlusPlus/*.swift -o "$BUILD/app.o"
clang -x objective-c++ -std=c++17 -DNP_SCINTILLA_DISABLED \
  -I Sources/CScintillaBridge/include \
  -c Sources/CScintillaBridge/ScintillaBridge.mm -o "$BUILD/bridge.o"
swiftc "$BUILD/core.o" "$BUILD/app.o" "$BUILD/bridge.o" \
  -o "$BUILD/NotePlusPlus" -framework AppKit -framework Cocoa

# 打包成 .app：Finder / Dock / 关于面板才能正确显示应用图标。
# 裸可执行文件没有 Info.plist，图标只能靠运行时兜底，这里两条路都铺好。
APP="$BUILD/NotePlus+.app"
ICNS="$ROOT/Sources/NotePlusPlus/Resources/AppIcon.icns"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/NotePlusPlus" "$APP/Contents/MacOS/NotePlusPlus"
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"
cp "$ICNS" "$BUILD/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>NotePlusPlus</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.noteplusplus.editor</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>NotePlus+</string>
  <key>CFBundleDisplayName</key>
  <string>NotePlus+</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${NP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${NP_BUILD_NUMBER}</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

# 临时签名：裸可执行文件是 linker-signed，装进 .app 后缺少 _CodeSignature/CodeResources，
# codesign --verify 会报“code has no resources”，且跨机器首次打开更容易被 Gatekeeper 拦。
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 && \
  echo "已临时签名：$APP" || echo "警告：临时签名失败（应用仍可本机运行）"

echo "已生成：$BUILD/NotePlusPlus"
echo "已生成：$APP"

