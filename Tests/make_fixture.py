#!/usr/bin/env python3
"""Build a synthetic Demo.ipa (macOS + Xcode only) covering the icon layouts we support.

  AppIcon    1024px light/dark/tinted in Assets.car (primary)
  AltIcon    1024px in Assets.car (alternate)
  GlassIcon  Icon Composer .icon in Assets.car (alternate)
  iTunesArtwork  512px PNG at the archive root
  Loose      loose PNGs only (legacy alternate)
"""
import json, os, plistlib, shutil, struct, subprocess, sys, zipfile, zlib

out = os.path.abspath(sys.argv[1])
shutil.rmtree(out, ignore_errors=True)
os.makedirs(out)

def png(path, size, rgb):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    row = b"\0" + bytes(rgb) * size
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(row * size)) + chunk(b"IEND", b""))

def dump(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(obj, f)

info = {"author": "xcode", "version": 1}
cat = f"{out}/Assets.xcassets"
dump(f"{cat}/Contents.json", {"info": info})

def iconset(name, variants):
    images = []
    for look, rgb in variants.items():
        img = {"filename": f"{look}.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}
        if look != "light":
            img["appearances"] = [{"appearance": "luminosity", "value": look}]
        images.append(img)
        png(f"{cat}/{name}.appiconset/{look}.png", 1024, rgb)
    dump(f"{cat}/{name}.appiconset/Contents.json", {"images": images, "info": info})

iconset("AppIcon", {"light": (220, 30, 30), "dark": (30, 30, 120), "tinted": (128, 128, 128)})
iconset("AltIcon", {"light": (30, 200, 60)})
# A normal image which must NOT be exported.
png(f"{cat}/Banner.imageset/b.png", 300, (250, 250, 0))
dump(f"{cat}/Banner.imageset/Contents.json",
     {"images": [{"filename": "b.png", "idiom": "universal"}], "info": info})

png(f"{out}/GlassIcon.icon/Assets/shape.png", 512, (240, 140, 20))
dump(f"{out}/GlassIcon.icon/icon.json", {
    "fill": "automatic",
    "groups": [{"layers": [{"image-name": "shape.png", "name": "shape"}],
                "shadow": {"kind": "neutral", "opacity": 0.5},
                "translucency": {"enabled": True, "value": 0.5}}],
    "supported-platforms": {"squares": "shared"}})

app = f"{out}/Payload/Demo.app"
os.makedirs(app)
r = subprocess.run(["xcrun", "actool", cat, f"{out}/GlassIcon.icon", "--compile", app, "--platform", "iphoneos",
                    "--minimum-deployment-target", os.environ.get("FIXTURE_TARGET", "17.0"),
                    "--target-device", "iphone", "--target-device", "ipad",
                    "--app-icon", "AppIcon", "--include-all-app-icons",
                    "--output-partial-info-plist", f"{out}/partial.plist"], capture_output=True, text=True)
if r.returncode:
    sys.exit(r.stdout + r.stderr)

with open(f"{out}/partial.plist", "rb") as f:
    plist = plistlib.load(f)
plist.update(CFBundleIdentifier="com.example.demo", CFBundleDisplayName="Demo: A/B", CFBundleName="Demo")
plist["CFBundleIcons"].setdefault("CFBundleAlternateIcons", {})["Loose"] = {"CFBundleIconFiles": ["Loose60x60"]}
with open(f"{app}/Info.plist", "wb") as f:
    plistlib.dump(plist, f, fmt=plistlib.FMT_BINARY)
png(f"{app}/Loose60x60@2x.png", 120, (10, 10, 10))
png(f"{out}/raw.png", 180, (150, 40, 200))
# Loose icons in shipped apps are Apple "crushed" (CgBI) PNGs, so crush ours too.
subprocess.run(["xcrun", "-sdk", "iphoneos", "pngcrush", "-q", "-iphone", "-f", "0",
                f"{out}/raw.png", f"{app}/Loose60x60@3x.png"], check=True, capture_output=True)

with zipfile.ZipFile(f"{out}/Demo.ipa", "w", zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk(f"{out}/Payload"):
        for n in files:
            p = os.path.join(root, n)
            z.write(p, os.path.relpath(p, out), zipfile.ZIP_STORED if n == "Info.plist" else None)
    png(f"{out}/artwork", 512, (0, 90, 90))
    z.write(f"{out}/artwork", "iTunesArtwork")
print("CFBundleIcons:", json.dumps(plist["CFBundleIcons"]), sorted(os.listdir(app)))
