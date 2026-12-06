#!/usr/bin/env bash
set -euo pipefail

# 打包可分发的 .dmg 安装镜像（拖拽安装界面）。
#
# 产物：dist/NotePlusPlus-<版本>.dmg
# 内容：NotePlus+.app + 「应用程序」替身 + 660×420 拖拽提示背景
#
# 实现说明：窗口布局（.DS_Store）由 dmgbuild 直接写入，不走 Finder 的 AppleScript
# —— 本机终端没有 Finder 自动化授权（TCC -10004），osascript 方案会静默失败。

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${NP_BUILD_DIR:-$ROOT/.build-local}"
APP="$BUILD/NotePlus+.app"
BG="$BUILD/dmg-background.png"

if [ ! -d "$APP" ]; then
  echo "未找到 $APP，请先运行 Scripts/build-local.sh" >&2
  exit 1
fi

if [ ! -f "$BG" ]; then
  swift "$ROOT/Scripts/make-dmg-background.swift"
fi

NP_BUILD_DIR="$BUILD" python3 "$ROOT/Scripts/make-dmg.py" "$@"

DMG="$(ls -t "$ROOT"/dist/NotePlusPlus-*.dmg | head -1)"
echo "==> 校验镜像"
hdiutil verify "$DMG" >/dev/null
echo "SHA256：$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
