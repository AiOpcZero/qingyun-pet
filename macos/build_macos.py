#!/usr/bin/env python3
"""Build self-contained macOS 青云宗六萌娃桌宠 .app bundle from shared core/pet_stage.html + assets/."""
import argparse
import base64
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ASSETS_DIR = ROOT / "assets"
CORE_HTML = ROOT / "core" / "pet_stage.html"
SWIFT_SRC = ROOT / "macos" / "QingyunPet.swift"

CHAR_KEYS = [
    "c1_motong", "c2_maorong", "c3_niantu", "c4_laozu", "c18_baoya", "c20_jiwo", "c99_secret",
    "s2_daotong", "s2_laozu", "s2_shimei", "s2_jianxiu", "s2_chantong", "s2_zhangfang", "s2_secret",
]
FRAME_NAMES = ["idle", "walkA", "walkB", "sideA", "sideB", "cheer", "sit"]
PROP_NAMES = [
    "cauldron_3d", "cauldron_boom_3d", "ride_sword_3d",
    "mini_dragon_3d", "milk_bottle_3d", "radish_3d", "umbrella_3d",
]
MANOR_NAMES = [
    "plot_secret",
]
MOUNTAIN_ASSETS_DIR = ROOT / "assets" / "mountain"
MOUNTAIN_ASSET_NAMES = [
    "interior_bare_shell", "interior_renovated_shell",
    "furn_wall_scroll", "furn_rug", "furn_bed", "furn_shelf",
    "furn_desk", "furn_cauldron", "furn_tea", "furn_pet_nest", "furn_lantern",
]

def compile_stage_html(out_path: Path):
    html = CORE_HTML.read_text("utf-8")
    for ck in CHAR_KEYS:
        p = ASSETS_DIR / "chars" / f"{ck}.webp"
        if p.exists():
            uri = "data:image/webp;base64," + base64.b64encode(p.read_bytes()).decode("ascii")
            html = html.replace(f"__URI_char_{ck}__", uri)
        for fn in FRAME_NAMES:
            fp = ASSETS_DIR / f"{ck}_{fn}.png"
            if fp.exists():
                uri = "data:image/png;base64," + base64.b64encode(fp.read_bytes()).decode("ascii")
                html = html.replace(f"__URI_{ck}_{fn}__", uri)
    for name in PROP_NAMES:
        p = ASSETS_DIR / f"{name}.png"
        assert p.exists(), f"Missing prop asset {p}"
        uri = "data:image/png;base64," + base64.b64encode(p.read_bytes()).decode("ascii")
        html = html.replace(f"__URI_{name}__", uri)
    for mname in MANOR_NAMES:
        p = ASSETS_DIR / "manor" / f"{mname}.webp"
        if p.exists() and f"__URI_manor_{mname}__" in html:
            uri = "data:image/webp;base64," + base64.b64encode(p.read_bytes()).decode("ascii")
            html = html.replace(f"__URI_manor_{mname}__", uri)
    for mname in MOUNTAIN_ASSET_NAMES:
        p = MOUNTAIN_ASSETS_DIR / f"{mname}.webp"
        if p.exists() and f"__URI_mnt_{mname}__" in html:
            uri = "data:image/webp;base64," + base64.b64encode(p.read_bytes()).decode("ascii")
            html = html.replace(f"__URI_mnt_{mname}__", uri)
    assert "__URI_" not in html, "Unresolved asset placeholder"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(html, "utf-8")
    m = re.search(r"<script>([\s\S]*)</script>", html)
    if m and shutil.which("node"):
        tmp = Path(tempfile.gettempdir()) / "qingyun_js_check.js"
        tmp.write_text(m.group(1), "utf-8")
        subprocess.run(["node", "--check", str(tmp)], check=True)
        tmp.unlink(missing_ok=True)
    print(f"Compiled {out_path} ({out_path.stat().st_size / 1024:.1f} KB)")

def build_macos_app(out_app: Path, arch: str = "native"):
    if out_app.exists():
        shutil.rmtree(out_app)
    contents = out_app / "Contents"
    macos_dir = contents / "MacOS"
    res_dir = contents / "Resources"
    macos_dir.mkdir(parents=True, exist_ok=True)
    res_dir.mkdir(parents=True, exist_ok=True)

    compile_stage_html(res_dir / "pet_main.html")

    info_plist = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>青云宗AI修仙桌宠</string>
  <key>CFBundleDisplayName</key><string>青云宗AI修仙桌宠</string>
  <key>CFBundleIdentifier</key><string>com.qingyunzong.pet</string>
  <key>CFBundleVersion</key><string>4.0.0</string>
  <key>CFBundleShortVersionString</key><string>4.0.0</string>
  <key>CFBundleExecutable</key><string>QingyunPet</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key><true/>
  </dict>
</dict>
</plist>
"""
    (contents / "Info.plist").write_text(info_plist, "utf-8")

    bin_path = macos_dir / "QingyunPet"
    flags = ["-framework", "Cocoa", "-framework", "WebKit", "-lsqlite3"]

    if arch == "universal":
        arm_bin = macos_dir / "QingyunPet_arm64"
        x64_bin = macos_dir / "QingyunPet_x86_64"
        subprocess.run(["swiftc", "-O", "-target", "arm64-apple-macos12.0", str(SWIFT_SRC), "-o", str(arm_bin), *flags], check=True)
        subprocess.run(["swiftc", "-O", "-target", "x86_64-apple-macos12.0", str(SWIFT_SRC), "-o", str(x64_bin), *flags], check=True)
        subprocess.run(["lipo", "-create", str(arm_bin), str(x64_bin), "-output", str(bin_path)], check=True)
        arm_bin.unlink(); x64_bin.unlink()
    else:
        subprocess.run(["swiftc", "-O", str(SWIFT_SRC), "-o", str(bin_path), *flags], check=True)

    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(out_app)], check=False)
    total_kb = sum(f.stat().st_size for f in out_app.rglob("*") if f.is_file()) / 1024
    print(f"SUCCESS: Built {out_app} ({total_kb:.1f} KB total, arch={arch})")

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(Path.home() / "Downloads" / "V8_青云宗AI修仙桌宠.app"))
    ap.add_argument("--arch", choices=["native", "universal"], default="universal")
    ap.add_argument("--html-only", default="")
    args = ap.parse_args()
    if args.html_only:
        compile_stage_html(Path(args.html_only))
    else:
        build_macos_app(Path(args.out), arch=args.arch)
