#!/usr/bin/env python3
"""把 NotePlus+.app 打包成带拖拽安装界面的 .dmg。

使用 dmgbuild 直接写入 .DS_Store（窗口大小、背景图、图标位置），
不依赖 Finder 的 AppleScript 自动化授权 —— 在无法授权 Finder 控制的环境里也能得到完整排版。

用法：Scripts/make-dmg.py [--app <path>] [--background <png>] [--out <dmg>]
"""

from __future__ import annotations

import argparse
import os
import plistlib
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = Path(os.environ.get("NP_BUILD_DIR", ROOT / ".build-local"))
PYLIBS = BUILD / "pylibs"


def ensure_dmgbuild() -> None:
    try:
        import dmgbuild  # noqa: F401
        return
    except ModuleNotFoundError:
        pass

    PYLIBS.mkdir(parents=True, exist_ok=True)
    print("==> 安装 dmgbuild 到", PYLIBS)
    base = [
        sys.executable, "-m", "pip", "install", "--quiet", "--disable-pip-version-check",
        "--target", str(PYLIBS),
    ]
    try:
        subprocess.check_call(base + ["dmgbuild"])
    except subprocess.CalledProcessError:
        # 默认源不可用（代理 / 网络受限）时退回清华镜像
        print("==> 默认 PyPI 源不可用，改用清华镜像")
        subprocess.check_call(base + ["-i", "https://pypi.tuna.tsinghua.edu.cn/simple", "dmgbuild"])
    sys.path.insert(0, str(PYLIBS))


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", default=str(BUILD / "NotePlus+.app"))
    parser.add_argument("--background", default=str(BUILD / "dmg-background.png"))
    parser.add_argument("--out", default=None)
    args = parser.parse_args()

    app = Path(args.app)
    background = Path(args.background)
    if not app.is_dir():
        print(f"未找到应用：{app}，请先运行 Scripts/build-local.sh", file=sys.stderr)
        return 1
    if not background.is_file():
        print(f"未找到背景图：{background}，请先运行 Scripts/make-dmg-background.swift", file=sys.stderr)
        return 1

    with open(app / "Contents/Info.plist", "rb") as fh:
        version = plistlib.load(fh).get("CFBundleShortVersionString", "1.0")

    out = Path(args.out) if args.out else ROOT / "dist" / f"NotePlusPlus-{version}.dmg"
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists():
        out.unlink()

    ensure_dmgbuild()
    import dmgbuild

    settings = {
        "filename": str(out),
        "volume_name": "NotePlus+",
        "format": "UDZO",
        "filesystem": "HFS+",
        "background": str(background),
        "window_rect": ((220, 180), (660, 420)),
        "default_view": "icon-view",
        "icon_size": 120,
        "text_size": 13,
        "show_toolbar": False,
        "show_status_bar": False,
        "show_path_bar": False,
        "show_sidebar": False,
        "icon_locations": {
            "NotePlus+.app": (170, 210),
            "Applications": (490, 210),
        },
        "symlinks": {"Applications": "/Applications"},
        "files": [str(app)],
    }

    print(f"==> 生成 {out.name}")
    # lookForHiDPI=False：背景只给 1x，避免 dmgbuild 自动合成双页 TIFF（Finder 会按像素尺寸放大）
    dmgbuild.build_dmg(str(out), "NotePlus+", settings=settings, lookForHiDPI=False)

    size = subprocess.check_output(["du", "-h", str(out)], text=True).split("\t")[0]
    print(f"已生成：{out}（{size}）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
