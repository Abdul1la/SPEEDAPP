#!/usr/bin/env python3
"""Makes the app icon from a photo of the car: the car, cut out of the
photo, on a night-blue background with a glowing speedometer arc behind it.

Two steps. Pure numpy + Pillow, like render_car.py, except the cut-out.

1. Once, from the photo (macOS only: Apple's Vision cuts the car out, the
   same as "Copy Subject" in Photos; see lift_subject.swift):

       python3 tool/render_icon.py --photo path/to/photo.jpg \\
           --plate 1353,1600,1481,1550,1484,1598,1355,1659

   --plate gives the number plate's corners in the photo (top left, top
   right, bottom right, bottom left). A plate reading ABDULLAH goes over
   it, so the real number is not in the app. Writes tool/icon_car.png; the
   photo itself is not kept in the repo.

2. The icon files, from tool/icon_car.png:

       python3 tool/render_icon.py                  # every icon file
       python3 tool/render_icon.py --preview p.png  # a 1024 px preview only

Writes:
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-*.png
  android/app/src/main/res/mipmap-*/ic_launcher.png            (Android 7 and older)
  android/app/src/main/res/mipmap-*/ic_launcher_{background,foreground,monochrome}.png
  android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml   (adaptive icon)
"""

import argparse
import json
import math
import pathlib
import subprocess
import tempfile

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
CAR_SRC = ROOT / "tool/icon_car.png"
SS = 4  # supersampling for the drawn parts, for smooth edges
D = 1024.0  # the icon is laid out on a 1024 x 1024 grid ("design units")

# Where the car goes.
CAR_W = 880.0
CAR_LEFT = (D - CAR_W) / 2
CAR_BOTTOM = 872.0

# The speedometer arc behind the car.
ARC_C = (512.0, 548.0)
ARC_R = 372.0
ARC_W = 22.0
ARC_FROM, ARC_TO = 196.0, -32.0  # degrees, counter-clockwise from the right
RED_FROM = 16.0  # the red zone starts here


def hexc(s):
    s = s.lstrip("#")
    return np.array([int(s[i : i + 2], 16) / 255 for i in (0, 2, 4)], np.float32)


# ---- step 1: the car out of the photo ------------------------------------------


def plate_image(w=1040, h=230):
    """A plain plate reading ABDULLAH, flat."""
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((0, 0, w - 1, h - 1), radius=h * 0.12, fill=(214, 217, 217, 255))
    d.rounded_rectangle((8, 8, w - 9, h - 9), radius=h * 0.1, outline=(28, 30, 32, 255), width=round(h * 0.045))
    font = ImageFont.truetype(str(ROOT / "assets/fonts/Inter-ExtraBold.ttf"), round(h * 0.6))
    text = "ABDULLAH"
    l, t, r, b = d.textbbox((0, 0), text, font=font)
    d.text(((w - (r - l)) / 2 - l, (h - (b - t)) / 2 - t), text, font=font, fill=(26, 27, 29, 255))
    return img


def perspective(dst, src):
    """Pillow's PERSPECTIVE coefficients taking points `dst` to `src`."""
    a, b = [], []
    for (x, y), (u, v) in zip(dst, src):
        a.append([x, y, 1, 0, 0, 0, -u * x, -u * y])
        b.append(u)
        a.append([0, 0, 0, x, y, 1, -v * x, -v * y])
        b.append(v)
    return tuple(np.linalg.solve(np.array(a, float), np.array(b, float)))


def cover_plate(car, quad):
    plate = plate_image()
    w, h = plate.size
    coeffs = perspective(quad, [(0, 0), (w, 0), (w, h), (0, h)])
    warped = plate.transform(car.size, Image.PERSPECTIVE, coeffs, Image.BICUBIC)
    car.alpha_composite(warped.filter(ImageFilter.GaussianBlur(0.5)))
    return car


def prepare(photo, plate):
    with tempfile.TemporaryDirectory() as tmp:
        cut = pathlib.Path(tmp) / "cut.png"
        subprocess.run(["swift", str(ROOT / "tool/lift_subject.swift"), str(photo), str(cut)], check=True)
        car = Image.open(cut).convert("RGBA")
        car.load()
    if plate:
        pts = [float(v) for v in plate.split(",")]
        car = cover_plate(car, list(zip(pts[0::2], pts[1::2])))
    box = car.getchannel("A").point(lambda a: 255 if a > 20 else 0).getbbox()
    car.crop(box).save(CAR_SRC)
    print("wrote", CAR_SRC.relative_to(ROOT), car.crop(box).size)


# ---- the car, made ready for the icon ----------------------------------------


def graded_car():
    """The cut-out car, colour-graded to sit on the night-blue background."""
    car = Image.open(CAR_SRC).convert("RGBA")
    alpha = np.asarray(car.getchannel("A"), np.float32) / 255
    # Grass and earth reflected in the white paint: take their colour out.
    h, s, v = (np.asarray(ch, np.float32) for ch in car.convert("RGB").convert("HSV").split())
    hue = h * 360 / 255
    green = np.clip(1 - np.abs(hue - 105) / 60, 0, 1)
    earth = np.clip(1 - np.abs(hue - 38) / 24, 0, 1) * 0.6
    s *= 1 - np.maximum(green * 0.9, earth)
    hsv = Image.merge("HSV", [Image.fromarray(np.clip(c + 0.5, 0, 255).astype(np.uint8)) for c in (h, s, v)])
    rgb = np.asarray(hsv.convert("RGB"), np.float32) / 255
    # A little cooler, deeper blacks and cleaner whites.
    rgb = np.clip(rgb * np.array([1.025, 1.04, 1.075], np.float32), 0, 1)
    rgb = rgb + 0.4 * rgb * (1 - rgb) * (2 * rgb - 1)
    img = Image.fromarray(np.clip(rgb * 255 + 0.5, 0, 255).astype(np.uint8))
    img = img.filter(ImageFilter.UnsharpMask(radius=1.6, percent=45, threshold=2))
    # Tighten the cut a little, so no grass or sky shows round the edge.
    alpha = np.clip((alpha - 0.25) / 0.75, 0, 1)
    img.putalpha(Image.fromarray((alpha * 255 + 0.5).astype(np.uint8)))
    return img


def resize_rgba(img, size):
    """Resizes without dark or coloured fringes (premultiplied)."""
    return img.convert("RGBa").resize(size, Image.LANCZOS).convert("RGBA")


def car_box(px, scale):
    """Where the car goes on a px-wide icon: left, top, width, height."""
    k = px / D

    def tx(v):
        return (D / 2 + (v - D / 2) * scale) * k

    src = Image.open(CAR_SRC)
    w = CAR_W * scale * k
    h = w * src.size[1] / src.size[0]
    return tx(CAR_LEFT), tx(CAR_BOTTOM) - h, w, h


# ---- canvas for the drawn parts ----------------------------------------------


class Canvas:
    """Premultiplied RGB + alpha, supersampled. `scale` shrinks the whole
    layout about the centre (Android adaptive icons keep a safe zone)."""

    def __init__(self, px, scale=1.0, transparent=False):
        self.px = px
        self.n = px * SS
        self.f = self.n / D
        self.scale = scale
        n = self.n
        self.rgb = np.zeros((n, n, 3), np.float32)
        self.alpha = np.zeros((n, n), np.float32) if transparent else np.ones((n, n), np.float32)
        c = (np.arange(n, dtype=np.float32) + 0.5) / self.f  # pixel centres, design units
        self.coord = D / 2 + (c - D / 2) / scale  # undo the content scale

    def xy(self, p):
        x, y = p
        return ((D / 2 + (x - D / 2) * self.scale) * self.f, (D / 2 + (y - D / 2) * self.scale) * self.f)

    def u(self, design_len):
        """A length in design units, in supersampled pixels."""
        return design_len * self.scale * self.f

    def _img(self):
        return Image.new("L", (self.n, self.n), 0)

    def poly(self, pts):
        img = self._img()
        ImageDraw.Draw(img).polygon([self.xy(p) for p in pts], fill=255)
        return np.asarray(img, np.float32) / 255

    def line(self, pts, width):
        img = self._img()
        d = ImageDraw.Draw(img)
        w = max(1, round(self.u(width)))
        xy = [self.xy(p) for p in pts]
        d.line(xy, fill=255, width=w, joint="curve")
        for x, y in (xy[0], xy[-1]):  # round caps
            d.ellipse((x - w / 2, y - w / 2, x + w / 2, y + w / 2), fill=255)
        return np.asarray(img, np.float32) / 255

    def circle(self, c, r):
        img = self._img()
        x, y = self.xy(c)
        r = self.u(r)
        ImageDraw.Draw(img).ellipse((x - r, y - r, x + r, y + r), fill=255)
        return np.asarray(img, np.float32) / 255

    def ellipse(self, c, rx, ry):
        img = self._img()
        x, y = self.xy(c)
        rx, ry = self.u(rx), self.u(ry)
        ImageDraw.Draw(img).ellipse((x - rx, y - ry, x + rx, y + ry), fill=255)
        return np.asarray(img, np.float32) / 255

    def blur(self, m, r):
        img = Image.fromarray(np.clip(m * 255 + 0.5, 0, 255).astype(np.uint8))
        img = img.filter(ImageFilter.GaussianBlur(self.u(r)))
        return np.asarray(img, np.float32) / 255

    def vgrad(self, stops):
        ys = self.coord
        out = np.stack([np.interp(ys, [s[0] for s in stops], [s[1][i] for s in stops]) for i in range(3)], -1)
        return out[:, None, :].astype(np.float32)

    def dist(self, c):
        x = self.coord[None, :] - c[0]
        y = self.coord[:, None] - c[1]
        return np.sqrt(x * x + y * y)

    def angle(self, c):
        """Degrees, counter-clockwise from the right, in [-90, 270)."""
        a = np.degrees(np.arctan2(-(self.coord[:, None] - c[1]), self.coord[None, :] - c[0]))
        return np.where(a < -90, a + 360, a)

    def paint(self, color, m, opacity=1.0):
        m = (m * opacity).astype(np.float32)
        m3 = m[..., None]
        self.rgb *= 1 - m3
        self.rgb += np.asarray(color, np.float32) * m3
        self.alpha *= 1 - m
        self.alpha += m

    def erase(self, m):
        keep = 1 - np.clip(m, 0, 1).astype(np.float32)
        self.rgb *= keep[..., None]
        self.alpha *= keep

    def image(self):
        a = np.clip(self.alpha, 0, 1)
        rgb = np.where(a[..., None] > 1e-4, self.rgb / np.maximum(a[..., None], 1e-4), 0)
        arr = np.concatenate([np.clip(rgb, 0, 1), a[..., None]], -1)
        img = Image.fromarray((arr * 255 + 0.5).astype(np.uint8))
        return img.resize((self.px, self.px), Image.LANCZOS)


# ---- background and arc ------------------------------------------------------


def arc_pt(a, r):
    t = math.radians(a)
    return (ARC_C[0] + r * math.cos(t), ARC_C[1] - r * math.sin(t))


def arc_band(cv, a0, a1, r, w):
    """A thick arc with round ends, as one shape."""
    n = max(8, int(abs(a1 - a0) * 2))
    outer = [arc_pt(a0 + (a1 - a0) * i / n, r + w / 2) for i in range(n + 1)]
    inner = [arc_pt(a0 + (a1 - a0) * i / n, r - w / 2) for i in reversed(range(n + 1))]
    m = cv.poly(outer + inner)
    for a in (a0, a1):
        m = np.maximum(m, cv.circle(arc_pt(a, r), w / 2))
    return m


def background(cv):
    cv.paint(
        cv.vgrad([(0, hexc("#14294F")), (520, hexc("#0B1730")), (1024, hexc("#04070E"))]),
        np.ones((cv.n, cv.n), np.float32),
    )
    # A soft blue light behind the car.
    glow = np.clip(1 - cv.dist((512, 600)) / 470, 0, 1) ** 2
    cv.paint(hexc("#2C6BFF"), glow, 0.38)
    # The floor: a faint line of light the car stands on.
    floor = cv.blur(cv.ellipse((512, CAR_BOTTOM - 6), 500, 18), 26)
    cv.paint(hexc("#5B9BFF"), floor, 0.3)


def arc(cv):
    cv.paint(hexc("#FFFFFF"), arc_band(cv, ARC_FROM, ARC_TO, ARC_R, ARC_W), 0.08)
    ang = cv.angle(ARC_C)
    t = np.clip((ARC_FROM - ang) / (ARC_FROM - RED_FROM), 0, 1)[..., None]
    blue = hexc("#0A84FF") * (1 - t) + hexc("#7FDBFF") * t
    scale = arc_band(cv, ARC_FROM, RED_FROM + 4, ARC_R, ARC_W)
    cv.paint(blue, cv.blur(scale, 18), 0.55)
    cv.paint(blue, scale)
    red = arc_band(cv, RED_FROM - 4, ARC_TO, ARC_R, ARC_W)
    cv.paint(hexc("#FF453A"), cv.blur(red, 18), 0.6)
    cv.paint(hexc("#FF453A"), red)
    # Ticks just inside the arc.
    for i in range(23):
        a = ARC_FROM - (ARC_FROM - ARC_TO) * i / 22
        major = i % 4 == 0
        m = cv.line([arc_pt(a, ARC_R - (58 if major else 46)), arc_pt(a, ARC_R - 30)], 6 if major else 3.5)
        cv.paint(hexc("#FFFFFF"), m, 0.7 if major else 0.3)


# ---- putting it together -----------------------------------------------------


def car_layers(px, scale, car):
    """The car and its shadow, as px x px RGBA images."""
    left, top, w, h = car_box(px, scale)
    sized = resize_rgba(car, (round(w), round(h)))
    layer = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    layer.alpha_composite(sized, (round(left), round(top)))

    a = np.asarray(layer.getchannel("A"), np.float32) / 255
    # Contact shadow: a dark line along the car's lowest edge (tyres, lip).
    solid = a > 0.5
    rows = np.arange(px)[:, None]
    lowest = np.where(solid.any(0), px - 1 - np.argmax(solid[::-1], 0), -1)
    band = ((rows >= lowest - h * 0.03) & (rows <= lowest + h * 0.015) & (lowest >= 0)).astype(np.float32)
    contact = Image.fromarray((band * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(max(1, w * 0.008)))
    # Soft shadow under the whole car.
    soft = Image.new("L", (px, px), 0)
    cx, cy = left + w * 0.5, top + h * 0.95
    ImageDraw.Draw(soft).ellipse((cx - w * 0.5, cy - h * 0.07, cx + w * 0.5, cy + h * 0.06), fill=255)
    soft = soft.filter(ImageFilter.GaussianBlur(w * 0.035))
    sh = np.maximum(np.asarray(contact, np.float32) / 255 * 0.9, np.asarray(soft, np.float32) / 255 * 0.75)
    shadow = Image.new("RGBA", (px, px), (2, 4, 10, 0))
    shadow.putalpha(Image.fromarray((sh * 255 + 0.5).astype(np.uint8)))
    return layer, shadow


def car_silhouette(px, scale, car):
    """One-colour car: its outline, with the dark parts (windows, tyres,
    grille) left open so it still reads as a car."""
    left, top, w, h = car_box(px, scale)

    def smooth(mask, r):
        """Blurred and cut again: no specks, no thin bits, soft round edges."""
        img = Image.fromarray((mask * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(r))
        return np.asarray(img, np.float32) > 127

    # Worked out on the full-size cut-out, then scaled down.
    a = np.asarray(car.getchannel("A"), np.float32) / 255 > 0.5
    lum = np.asarray(car.convert("L"), np.float32) / 255
    body = smooth(a, 2)
    dark = smooth(smooth((lum < 0.24) & a, 6), 3)
    m = Image.fromarray(((body & ~dark) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1))
    out = Image.new("L", (px, px), 0)
    out.paste(m.resize((round(w), round(h)), Image.LANCZOS), (round(left), round(top)))
    whole = Image.new("L", (px, px), 0)
    whole.paste(car.getchannel("A").resize((round(w), round(h)), Image.LANCZOS), (round(left), round(top)))
    return out, whole


def render(px, scale=1.0, part="full", car=None):
    """part: full (the iOS icon), background / foreground / monochrome
    (Android adaptive icon layers)."""
    car = car or graded_car()
    if part == "background":
        cv = Canvas(px, scale)
        background(cv)
        return cv.image()
    if part == "monochrome":
        cv = Canvas(px, scale, transparent=True)
        cv.paint(hexc("#FFFFFF"), arc_band(cv, ARC_FROM, ARC_TO, ARC_R, ARC_W * 1.4))
        img = cv.image()
        sil, whole = car_silhouette(px, scale, car)
        # A gap round the car, where the arc passes behind it.
        gap = whole.filter(ImageFilter.MaxFilter(2 * max(1, round(px * 0.012)) + 1))
        a = np.asarray(img.getchannel("A"), np.float32) * (1 - np.asarray(gap, np.float32) / 255)
        a = np.maximum(a, np.asarray(sil, np.float32))
        out = Image.new("RGBA", (px, px), (255, 255, 255, 0))
        out.putalpha(Image.fromarray(np.clip(a + 0.5, 0, 255).astype(np.uint8)))
        return out
    cv = Canvas(px, scale, transparent=(part == "foreground"))
    if part == "full":
        background(cv)
    arc(cv)
    img = cv.image()
    layer, shadow = car_layers(px, scale, car)
    img.alpha_composite(shadow)
    img.alpha_composite(layer)
    return img


def rounded(img, radius_frac=0.2235):
    """Corners cut off (for the old-style Android icon)."""
    s = img.size[0] * SS
    m = Image.new("L", (s, s), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, s - 1, s - 1), radius=s * radius_frac, fill=255)
    m = m.resize(img.size, Image.LANCZOS)
    out = img.copy()
    out.putalpha(m)
    return out


ANDROID = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
ADAPTIVE_SCALE = 0.55  # keeps the arc and the car in the 66 dp safe circle of 108 dp


def write_all():
    car = graded_car()
    full = render(1024, car=car)
    ios = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for item in json.loads((ios / "Contents.json").read_text())["images"]:
        side = round(float(item["size"].split("x")[0]) * float(item["scale"].rstrip("x")))
        full.resize((side, side), Image.LANCZOS).convert("RGB").save(ios / item["filename"])
    print("wrote the iOS icons")

    res = ROOT / "android/app/src/main/res"
    legacy = rounded(full)
    layers = {
        "background": render(432, ADAPTIVE_SCALE, "background", car).convert("RGB"),
        "foreground": render(432, ADAPTIVE_SCALE, "foreground", car),
        "monochrome": render(432, ADAPTIVE_SCALE, "monochrome", car),
    }
    for name, k in ANDROID.items():
        d = res / f"mipmap-{name}"
        d.mkdir(exist_ok=True)
        legacy.resize((round(48 * k),) * 2, Image.LANCZOS).save(d / "ic_launcher.png")
        a = round(108 * k)
        for layer, img in layers.items():
            img.resize((a, a), Image.LANCZOS).save(d / f"ic_launcher_{layer}.png")
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<!-- Made by tool/render_icon.py. -->\n"
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@mipmap/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />\n'
        "</adaptive-icon>\n"
    )
    print("wrote the Android icons")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--photo", help="make tool/icon_car.png from this photo of the car")
    ap.add_argument("--plate", help="the number plate's corners in the photo: x1,y1,...,x4,y4")
    ap.add_argument("--preview", help="only write a 1024 px preview here")
    args = ap.parse_args()
    if args.photo:
        prepare(args.photo, args.plate)
    elif args.preview:
        render(1024).convert("RGB").save(args.preview)
        print("wrote", args.preview)
    else:
        write_all()


if __name__ == "__main__":
    main()
