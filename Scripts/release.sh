#!/usr/bin/env bash
set -euo pipefail

# 发版脚本：构建 → 打包 DMG → 校验和 → 发版说明 → 更新 CHANGELOG →（可选）打 tag。
#
# 用法：
#   Scripts/release.sh <版本号>                 # 例如 Scripts/release.sh 1.1.0
#   Scripts/release.sh <版本号> --tag           # 额外创建 git 标签 vX.Y.Z（不推送）
#   Scripts/release.sh <版本号> --no-changelog  # 不更新 CHANGELOG.md
#   Scripts/release.sh <版本号> --build-number N  # 指定 CFBundleVersion（默认 1）
#
# 产物（dist/ 目录）：
#   NotePlusPlus-<版本>.dmg            可分发安装镜像
#   NotePlusPlus-<版本>.dmg.sha256     SHA256 校验和
#   release-notes-<版本>.md            发版说明（取自 CHANGELOG 的 Unreleased 段）

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION=""
BUILD_NUMBER="1"
DO_TAG=false
UPDATE_CHANGELOG=true

while [ $# -gt 0 ]; do
  case "$1" in
    --tag) DO_TAG=true ;;
    --no-changelog) UPDATE_CHANGELOG=false ;;
    --build-number)
      shift
      [ $# -gt 0 ] || { echo "错误：--build-number 需要参数" >&2; exit 1; }
      BUILD_NUMBER="$1"
      ;;
    -h|--help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      echo "错误：未知选项 $1" >&2
      exit 1
      ;;
    *)
      if [ -n "$VERSION" ]; then
        echo "错误：版本号只能出现一次（已有 ${VERSION}，又收到 $1）" >&2
        exit 1
      fi
      VERSION="$1"
      ;;
  esac
  shift
done

if [ -z "$VERSION" ]; then
  echo "用法: Scripts/release.sh <版本号> [--tag] [--no-changelog] [--build-number N]" >&2
  exit 1
fi
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$ ]]; then
  echo "错误：版本号须为语义化版本（如 1.1.0），收到：$VERSION" >&2
  exit 1
fi

TAG="v$VERSION"
if [ "$DO_TAG" = true ]; then
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "错误：--tag 需要仓库，但当前目录不是 git 仓库" >&2
    exit 1
  fi
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "错误：标签 $TAG 已存在" >&2
    exit 1
  fi
fi

DMG="dist/NotePlusPlus-$VERSION.dmg"
if [ -e "$DMG" ]; then
  echo "错误：$DMG 已存在，如需重新打包请先删除" >&2
  exit 1
fi

echo "==> 发版版本：${VERSION}（CFBundleVersion：${BUILD_NUMBER}）"

echo "==> [1/5] 构建应用"
NP_VERSION="$VERSION" NP_BUILD_NUMBER="$BUILD_NUMBER" bash Scripts/build-local.sh

echo "==> [2/5] 打包安装镜像"
bash Scripts/make-dmg.sh

if [ ! -f "$DMG" ]; then
  echo "错误：未找到预期的镜像 $DMG" >&2
  exit 1
fi

echo "==> [3/5] 生成校验和"
(cd dist && shasum -a 256 "NotePlusPlus-$VERSION.dmg" > "NotePlusPlus-$VERSION.dmg.sha256")
cat "dist/NotePlusPlus-$VERSION.dmg.sha256"

echo "==> [4/5] 更新 CHANGELOG 与发版说明"
if [ "$UPDATE_CHANGELOG" = true ] && [ -f CHANGELOG.md ]; then
  python3 - "$VERSION" <<'PY'
import datetime, re, sys

version, today = sys.argv[1], datetime.date.today().isoformat()
path = "CHANGELOG.md"
text = open(path, encoding="utf-8").read()

if f"[{version}]" in text:
    print(f"CHANGELOG 已包含 [{version}]，跳过更新")
    sys.exit(0)

if "## [Unreleased]" not in text:
    print("警告：CHANGELOG.md 中没有 [Unreleased] 段，未做更新")
    sys.exit(0)

# 把 Unreleased 的内容归档为正式版本，并留出新的空 Unreleased 段
text = text.replace(
    "## [Unreleased]",
    "## [Unreleased]\n\n（暂无）\n\n## [" + version + "] - " + today,
    1,
)
open(path, "w", encoding="utf-8").write(text)
print(f"CHANGELOG.md：[Unreleased] 已归档为 [{version}] - {today}")
PY
else
  echo "跳过 CHANGELOG 更新"
fi

# 从归档后的 CHANGELOG 提取本次版本的说明
awk -v v="$VERSION" '
  $0 ~ "^## \\[" v "\\]" {flag=1; print; next}
  flag && /^## \[/ {exit}
  flag {print}
' CHANGELOG.md > "dist/release-notes-$VERSION.md"
echo "发版说明：dist/release-notes-$VERSION.md"

echo "==> [5/5] 完成，产物清单："
ls -lh "dist/NotePlusPlus-$VERSION.dmg" \
       "dist/NotePlusPlus-$VERSION.dmg.sha256" \
       "dist/release-notes-$VERSION.md"

if [ "$DO_TAG" = true ]; then
  git add CHANGELOG.md dist/NotePlusPlus-"$VERSION".dmg.sha256 dist/release-notes-"$VERSION".md 2>/dev/null || true
  git commit -m "Release $VERSION" --no-verify >/dev/null 2>&1 || echo "提示：没有可提交的改动或提交失败，跳过 commit"
  git tag -a "$TAG" -m "NotePlus+ $VERSION"
  echo "已创建标签：$TAG（推送请执行 git push origin $TAG）"
fi
