#!/usr/bin/env python3
"""
Apply a single square PNG (e.g. Fox.png) as the app icon for:
  1. FoxMemory iOS (Assets.xcassets/AppIcon.appiconset)
  2. FoxMemory Android (res/mipmap-*/ic_launcher.png & ic_launcher_round.png)
  3. FoxMemory Studio Desktop (macOS .icns inside .app + .zip, Windows .ico, Web favicon)

Uses only macOS built-in `sips`, `iconutil`, `ditto`, and Python 3 stdlib.
Usage:
  python3 scripts/apply_icon.py /path/to/Fox.png
"""
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

STUDIO_ROOT = Path(__file__).resolve().parent.parent
IOS_APPICON_DIR = STUDIO_ROOT / "ios" / "FoxMemory" / "Assets.xcassets" / "AppIcon.appiconset"
ANDROID_RES_DIR = STUDIO_ROOT / "android" / "app" / "src" / "main" / "res"
ANDROID_MANIFEST = STUDIO_ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
MAC_APP = STUDIO_ROOT / "desktop" / "dist" / "FoxMemory Studio.app"
MAC_ZIP = STUDIO_ROOT / "desktop" / "dist" / "FoxMemory-Studio-macOS.zip"
PACKAGING_DIR = STUDIO_ROOT / "desktop" / "packaging"
WEB_DIR = STUDIO_ROOT / "desktop" / "web"


def sips_resize(src: Path, dst: Path, size: int) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["sips", "-s", "format", "png", "-z", str(size), str(size), str(src), "--out", str(dst)],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def build_ico_from_pngs(png_items: list[tuple[int, Path]], out_ico: Path) -> None:
    """Write a PNG-encoded multi-resolution Windows .ico file using stdlib only."""
    header = struct.pack("<HHH", 0, 1, len(png_items))
    entries = bytearray()
    payload = bytearray()
    offset = 6 + 16 * len(png_items)
    for size, p in png_items:
        data = p.read_bytes()
        dim = 0 if size >= 256 else size
        entries += struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(data), offset)
        payload += data
        offset += len(data)
    out_ico.parent.mkdir(parents=True, exist_ok=True)
    out_ico.write_bytes(header + bytes(entries) + bytes(payload))


def apply_ios(src: Path) -> None:
    if not IOS_APPICON_DIR.exists():
        print(f"[iOS] 跳过：未找到目录 {IOS_APPICON_DIR}")
        return
    dst = IOS_APPICON_DIR / "AppIcon.png"
    sips_resize(src, dst, 1024)
    contents = {
        "images": [
            {
                "filename": "AppIcon.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    }
    (IOS_APPICON_DIR / "Contents.json").write_text(
        json.dumps(contents, indent=2) + "\n", encoding="utf-8"
    )
    print(f"[iOS] 已写入 1024x1024 图标 -> {dst}")


def apply_android(src: Path) -> None:
    densities = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for folder, px in densities.items():
        sips_resize(src, ANDROID_RES_DIR / folder / "ic_launcher.png", px)
        sips_resize(src, ANDROID_RES_DIR / folder / "ic_launcher_round.png", px)

    if ANDROID_MANIFEST.is_file():
        xml = ANDROID_MANIFEST.read_text(encoding="utf-8")
        if 'android:icon=' not in xml:
            xml = xml.replace(
                'android:label="FoxMemory"',
                'android:icon="@mipmap/ic_launcher"\n        android:roundIcon="@mipmap/ic_launcher_round"\n        android:label="FoxMemory"',
                1,
            )
            ANDROID_MANIFEST.write_text(xml, encoding="utf-8")
    print(f"[Android] 已生成全部 mipmap 图标并更新 AndroidManifest.xml -> {ANDROID_RES_DIR}")


def apply_desktop(src: Path) -> None:
    PACKAGING_DIR.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        iconset = tmp / "AppIcon.iconset"
        iconset.mkdir()
        specs = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024),
        ]
        for fname, px in specs:
            sips_resize(src, iconset / fname, px)

        icns_out = PACKAGING_DIR / "AppIcon.icns"
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(icns_out)], check=True)
        print(f"[macOS] 已生成 AppIcon.icns -> {icns_out}")

        # Windows .ico
        ico_pngs = []
        for px in (16, 32, 48, 64, 128, 256):
            p = tmp / f"ico_{px}.png"
            sips_resize(src, p, px)
            ico_pngs.append((px, p))
        ico_out = PACKAGING_DIR / "AppIcon.ico"
        build_ico_from_pngs(ico_pngs, ico_out)
        print(f"[Windows] 已生成 AppIcon.ico -> {ico_out}")

        # Web favicon
        sips_resize(src, WEB_DIR / "favicon.png", 128)
        idx_html = WEB_DIR / "index.html"
        if idx_html.is_file():
            ht = idx_html.read_text(encoding="utf-8")
            if 'rel="icon"' not in ht:
                ht = ht.replace(
                    "<title>FoxMemory Studio</title>",
                    '<title>FoxMemory Studio</title>\n<link rel="icon" type="image/png" href="/favicon.png">',
                    1,
                )
                idx_html.write_text(ht, encoding="utf-8")

        # Embed into macOS .app and re-zip
        if MAC_APP.exists():
            res_dir = MAC_APP / "Contents" / "Resources"
            shutil.copy2(icns_out, res_dir / "AppIcon.icns")
            plist = MAC_APP / "Contents" / "Info.plist"
            if plist.is_file():
                pt = plist.read_text(encoding="utf-8")
                if "CFBundleIconFile" not in pt:
                    pt = pt.replace(
                        "<key>CFBundleExecutable</key>",
                        "<key>CFBundleIconFile</key>\n    <string>AppIcon</string>\n    <key>CFBundleExecutable</key>",
                        1,
                    )
                    plist.write_text(pt, encoding="utf-8")
            if MAC_ZIP.exists():
                MAC_ZIP.unlink()
            subprocess.run(
                ["ditto", "-c", "-k", "--keepParent", str(MAC_APP), str(MAC_ZIP)],
                check=True,
            )
            print(f"[macOS] 已写入 FoxMemory Studio.app 并重新打包 -> {MAC_ZIP}")


def main() -> None:
    if len(sys.argv) < 2:
        default_src = STUDIO_ROOT / "Fox.png"
        if default_src.is_file():
            src = default_src
        else:
            print("用法：python3 scripts/apply_icon.py /path/to/Fox.png")
            sys.exit(1)
    else:
        src = Path(sys.argv[1]).expanduser().resolve()

    if not src.is_file():
        print(f"错误：找不到图片文件 {src}")
        sys.exit(1)

    apply_ios(src)
    apply_android(src)
    apply_desktop(src)
    print("ALL_ICONS_APPLIED_OK")


if __name__ == "__main__":
    main()
