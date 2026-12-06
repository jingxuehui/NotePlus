#!/usr/bin/env bash
set -euo pipefail

# 按窗口 ID 截取 NotePlus+ 窗口，避免被其他窗口遮挡导致验收误判。
# 用法：Scripts/capture-window.sh [输出路径]，默认 /tmp/noteplus-window.png
#
# 说明：用 `screencapture -R` 固定屏幕区域截图时，目标窗口可能不在最前，
# 截到的是别的窗口内容；`screencapture -l <wid>` 只截取目标窗口自身，结果可靠。

OUT="${1:-/tmp/noteplus-window.png}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${NP_BUILD_DIR:-$ROOT/.build-local}"
TOOL="$BUILD/wininfo"

mkdir -p "$BUILD"

if [ ! -x "$TOOL" ]; then
  cat > "$BUILD/wininfo.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { exit(1) }
var found = false
for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    if owner.contains("NotePlus") {
        let num = w[kCGWindowNumber as String] as? Int ?? 0
        print(num)
        found = true
    }
}
if !found { fputs("未找到 NotePlus+ 窗口，请先启动应用\n", stderr); exit(1) }
SWIFT
  swiftc "$BUILD/wininfo.swift" -o "$TOOL"
fi

WID="$($TOOL | head -1)"
screencapture -x -l "$WID" "$OUT"
echo "已截取窗口 $WID -> $OUT"
