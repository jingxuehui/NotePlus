#!/usr/bin/env bash
set -euo pipefail

# 将 Scintilla / Lexilla 源码放入 Vendor 目录后，工程即可切换到真实内核。
# 由于网络环境可能限制 GitHub 访问，脚本同时支持本地目录与源码 URL。

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
mkdir -p "$VENDOR"

fetch() {
  local name="$1" url="$2"
  if [ -d "$VENDOR/$name" ]; then
    echo "$name 已存在，跳过"
    return
  fi
  if [ -d "${SCINTILLA_LOCAL_DIR:-}/$name" ]; then
    cp -R "${SCINTILLA_LOCAL_DIR}/$name" "$VENDOR/$name"
  else
    echo "下载 $name ..."
    curl -fL "$url" -o "$VENDOR/$name.tar.gz"
    tar -xzf "$VENDOR/$name.tar.gz" -C "$VENDOR"
    mv "$VENDOR"/"$name"-* "$VENDOR/$name"
    rm "$VENDOR/$name.tar.gz"
  fi
}

fetch scintilla "${SCINTILLA_URL:-https://github.com/scintilla/scintilla/archive/refs/tags/v5.5.4.tar.gz}"
fetch lexilla "${LEXILLA_URL:-https://github.com/scintilla/lexilla/archive/refs/tags/v5.5.4.tar.gz}"

echo "源码已就绪：$VENDOR"
echo "下一步：在 Package.swift 中移除 NP_SCINTILLA_DISABLED 定义，并实现 ScintillaBridge.mm 中的 NP_SCINTILLA_ENABLED 分支。"
