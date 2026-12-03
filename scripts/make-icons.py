#!/usr/bin/env python3
# Regenerates BiliTV/BiliTV/Resources/Assets.xcassets (app icon, Top Shelf, launch logo). Needs Pillow.
#   python3 scripts/make-icons.py BiliTV/BiliTV/Resources/Assets.xcassets /tmp/icon-preview.png
"""Original BiliTV icon: deep blue→magenta gradient, soft glow, white play triangle with
speed lines (multi-connection acceleration). Writes a tvOS asset catalog."""
import json, os, sys
from PIL import Image, ImageDraw, ImageFilter

OUT = sys.argv[1]
INFO = {"info": {"author": "xcode", "version": 1}}

def gradient(w, h):
    img = Image.new("RGB", (w, h))
    top, bot = (20, 28, 66), (196, 46, 122)   # navy → magenta
    px = img.load()
    for y in range(h):
        for x in range(w):
            t = min(1, max(0, (0.65 * y / h + 0.35 * x / w)))
            px[x, y] = tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3))
    return img

def glow(w, h):
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    r = int(h * 0.42)
    cx, cy = int(w * 0.54), h // 2
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 140, 200, 90))
    return img.filter(ImageFilter.GaussianBlur(h * 0.08))

def front(w, h, lines=True):
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    s = h * 0.46                       # triangle height
    cx, cy = w * 0.56, h / 2
    tri = [(cx - s * 0.42, cy - s / 2), (cx - s * 0.42, cy + s / 2), (cx + s * 0.5, cy)]
    d.polygon(tri, fill=(255, 255, 255, 255))
    if lines:
        lw = max(2, int(h * 0.045))
        for i, (dy, ln) in enumerate([(-0.28, 0.30), (0.0, 0.42), (0.28, 0.30)]):
            y = cy + dy * s
            x1 = cx - s * 0.42 - h * 0.06
            d.rounded_rectangle([x1 - ln * s, y - lw / 2, x1, y + lw / 2], radius=lw / 2, fill=(255, 255, 255, 210))
    return img

def save(img, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)

def write_json(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f: json.dump(obj, f, indent=2)

cat = OUT
write_json(f"{cat}/Contents.json", INFO)
brand = f"{cat}/App Icon & Top Shelf Image.brandassets"
write_json(f"{brand}/Contents.json", {"assets": [
    {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
    {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
    {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
    {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
], **INFO})

def stack(name, sizes):
    base = f"{brand}/{name}.imagestack"
    write_json(f"{base}/Contents.json", {"layers": [{"filename": f"{l}.imagestacklayer"} for l in ("Front", "Middle", "Back")], **INFO})
    for layer, maker in (("Front", front), ("Middle", glow), ("Back", gradient)):
        images = []
        for scale, (w, h) in sizes:
            fn = f"{layer.lower()}{'' if scale == '1x' else '@' + scale}.png"
            save(maker(w, h), f"{base}/{layer}.imagestacklayer/Content.imageset/{fn}")
            images.append({"idiom": "tv", "scale": scale, "filename": fn})
        write_json(f"{base}/{layer}.imagestacklayer/Contents.json", INFO)
        write_json(f"{base}/{layer}.imagestacklayer/Content.imageset/Contents.json", {"images": images, **INFO})

stack("App Icon", [("1x", (400, 240)), ("2x", (800, 480))])
stack("App Icon - App Store", [("1x", (1280, 768))])

def shelf(name, sizes):
    base = f"{brand}/{name}.imageset"
    images = []
    for scale, (w, h) in sizes:
        img = gradient(w, h).convert("RGBA")
        img.alpha_composite(glow(w, h))
        f = front(h * 2, h)            # logo block on the left third
        img.alpha_composite(f, (int(w * 0.08), 0))
        fn = f"shelf{'' if scale == '1x' else '@' + scale}.png"
        save(img.convert("RGB"), f"{base}/{fn}")
        images.append({"idiom": "tv", "scale": scale, "filename": fn})
    write_json(f"{base}/Contents.json", {"images": images, **INFO})

shelf("Top Shelf Image", [("1x", (1920, 720)), ("2x", (3840, 1440))])
shelf("Top Shelf Image Wide", [("1x", (2320, 720)), ("2x", (4640, 1440))])

# Launch screen: background colour + centred logo.
write_json(f"{cat}/LaunchBackground.colorset/Contents.json", {"colors": [{"idiom": "universal", "color": {
    "color-space": "srgb", "components": {"red": "0.078", "green": "0.110", "blue": "0.259", "alpha": "1.000"}}}], **INFO})
logo = front(600, 360)
save(logo, f"{cat}/LaunchLogo.imageset/logo.png")
write_json(f"{cat}/LaunchLogo.imageset/Contents.json", {"images": [{"idiom": "universal", "filename": "logo.png", "scale": "1x"}], **INFO})

prev = gradient(800, 480).convert("RGBA"); prev.alpha_composite(glow(800, 480)); prev.alpha_composite(front(800, 480))
prev.convert("RGB").save(sys.argv[2])
print("ok")
