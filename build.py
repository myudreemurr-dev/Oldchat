#!/usr/bin/env python3
"""Builds OldChat.ipa and .deb. Usage: build.py TOOLCHAIN_BIN_DIR IOS_SDK LDID"""
import glob, os, plistlib, shutil, struct, subprocess, sys, zlib
chain, sdk, ldid = map(os.path.abspath, sys.argv[1:4])
os.chdir(os.path.dirname(os.path.abspath(__file__)))
shutil.rmtree("build", ignore_errors=True)
app = "build/Payload/OldChat.app"
os.makedirs(app)
base = [chain + "/clang", "-target", "armv7-apple-ios6.0", "-isysroot", sdk]
objects = []
for src in ["main.m", "CAI.m", "Skin.m", "ws.c", "md.c"] + sorted(glob.glob("third_party/libwebp/src/*/*.c")):
    obj = "build/" + src.replace("/", "_") + ".o"
    arc = ["-fobjc-arc"] if src.endswith(".m") else []
    subprocess.check_call(base + arc + ["-Os", "-Wall", "-Wpartial-availability",
        "-Wno-deprecated-declarations", "-Ithird_party/libwebp", "-c", src, "-o", obj])
    objects.append(obj)
# link without -fobjc-arc: iOS 6+ supports ARC natively, no libarclite needed
# the theos 9.3 SDK misses a few armv7 entries: libc symbols and liblaunch
launch = sdk + "/usr/lib/system/liblaunch.tbd"
if not os.path.exists(launch):
    open(launch, "w").write("---\narchs: [ armv7, armv7s, arm64 ]\nplatform: ios\n"
        "install-name: /usr/lib/system/liblaunch.dylib\ncurrent-version: 1\n"
        "exports:\n  - archs: [ armv7, armv7s, arm64 ]\n...\n")
subprocess.check_call(base + objects + ["libsystem-armv7.tbd", "-Wl,-dead_strip", "-lobjc", "-framework", "UIKit", "-framework", "Foundation",
    "-framework", "CoreGraphics", "-framework", "CoreFoundation", "-framework", "CFNetwork", "-framework", "Security", "-framework", "CoreText", "-o", app + "/OldChat"])

def png(path, w, h, pixel):
    raw = b"".join(b"\0" + b"".join(bytes(pixel(x / w, y / h)) for x in range(w)) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))

for name in ("Icon.png", "Icon@2x.png", "Icon-60@2x.png"):  # drawn by assets/make_icon.py
    shutil.copy("assets/" + name, app)
fonts = sorted(glob.glob("fonts/*.ttf"))  # symbols old iOS cannot show
for path in fonts + ["fonts/OFL.txt"]:
    shutil.copy(path, app)
png(app + "/Default-568h@2x.png", 640, 1136, lambda x, y: (255, 255, 255))
plistlib.dump({"CFBundleExecutable": "OldChat", "CFBundleIdentifier": "local.oldchat",
    "CFBundleName": "OldChat", "CFBundleDisplayName": "OldChat", "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": "0.22", "CFBundleVersion": "22",
    "UIStatusBarStyle": "UIStatusBarStyleLightContent", "UIViewControllerBasedStatusBarAppearance": False, "MinimumOSVersion": "6.0",
    "CFBundleSupportedPlatforms": ["iPhoneOS"], "UIDeviceFamily": [1], "LSRequiresIPhoneOS": True,
    "CFBundleIconFiles": ["Icon.png", "Icon@2x.png", "Icon-60@2x.png"],
    "NSPhotoLibraryUsageDescription": "To choose a picture for your character.",
    "UIPrerenderedIcon": True, "UIAppFonts": [os.path.basename(f) for f in fonts]}, open(app + "/Info.plist", "wb"))
# needed for the Keychain
plistlib.dump({"application-identifier": "local.oldchat", "keychain-access-groups": ["local.oldchat"]},
    open("build/entitlements.plist", "wb"))
subprocess.check_call([ldid, "-Sbuild/entitlements.plist", app + "/OldChat"])
subprocess.check_call("cd build && zip -qr ../build/OldChat.ipa Payload", shell=True)
os.makedirs("build/deb/Applications")
os.makedirs("build/deb/DEBIAN")
shutil.copytree(app, "build/deb/Applications/OldChat.app")
open("build/deb/DEBIAN/control", "w").write("Package: local.oldchat\nName: OldChat\nVersion: 0.22\n"
    "Architecture: iphoneos-arm\nConflicts: local.vieuxchat\nReplaces: local.vieuxchat\nMaintainer: OldChat contributors\nSection: Social_Networking\n"
    "Depends: firmware (>= 6.0)\nDescription: Unofficial Character.AI client for old iPhones\n")
for name in ("postinst", "postrm"):
    open("build/deb/DEBIAN/" + name, "w").write('#!/bin/sh\nsu mobile -c uicache\nexit 0\n')
    os.chmod("build/deb/DEBIAN/" + name, 0o755)
# gzip: old dpkg versions cannot read newer formats
subprocess.check_call(["dpkg-deb", "-Zgzip", "--root-owner-group", "-b", "build/deb", "build/OldChat.deb"])
