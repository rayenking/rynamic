#!/usr/bin/env python3
"""Draws the Rynamic demo from the pictures in docs/images.

    python3 -m pip install skia-python uharfbuzz numpy pillow     # and ffmpeg, and the Inter font
    python3 film.py wide  out/demo.mp4          # 1920x1080, 60 fps
    python3 film.py reel  out/demo-short.mp4    # 1080x1920, 30 fps, clear of the Reels buttons
    python3 film.py wide  out/still.png --at 4.2

Every scene is a function of time, so any frame can be drawn on its own. The flowing color uses
the same wave as the app (Sources/Rynamic/LevelWash.swift).
"""
import argparse, functools, math, os, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor

import numpy as np
import skia
import uharfbuzz as hb
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
IMAGES = os.path.join(HERE, "..", "images")
FONTS = os.environ.get("INTER_DIR", "/usr/share/fonts/opentype/inter")

# ---------------------------------------------------------------- frame

W, H, TALL = 1920, 1080, False
INK, NIGHT = "#19231B", "#0B0B0E"
SHELL, DARK, SKY = "#EEEAE1", "#101812", "#CBD4E4"        # the island, light and dark, and the ground of the README pictures


def setup(tall):
    global W, H, TALL
    TALL = tall
    W, H = (1080, 1920) if tall else (1920, 1080)


def pick(wide, tall):
    return tall if TALL else wide


def CX(): return W / 2


def CY(): return pick(H * 0.44, 800)      # the island's place; the reel keeps it above the caption


# ---------------------------------------------------------------- time

def clamp(x, a=0.0, b=1.0): return max(a, min(b, x))
def lerp(a, b, k): return a + (b - a) * k
def prog(t, a, d): return clamp((t - a) / d)
def out(x): return 1 - (1 - clamp(x)) ** 4
def expo(x): x = clamp(x); return 1 if x >= 1 else (1 - 2 ** (-10 * x)) / (1 - 2 ** -10)
def inn(x): return clamp(x) ** 3
def smooth(x): x = clamp(x); return x * x * (3 - 2 * x)
def inout(x): x = clamp(x); return 4 * x ** 3 if x < .5 else 1 - (-2 * x + 2) ** 3 / 2


def spring(t, response=0.42, damping=0.8):
    """SwiftUI's spring(response:dampingFraction:), from 0 to 1."""
    if t <= 0: return 0.0
    w = 2 * math.pi / response
    if damping >= 1: return 1 - math.exp(-w * t) * (1 + w * t)
    d = w * math.sqrt(1 - damping ** 2)
    return 1 - math.exp(-damping * w * t) * (math.cos(d * t) + damping * w / d * math.sin(d * t))


# ---------------------------------------------------------------- color and paint

def rgb(c): return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))
def col(c, a=1.0): return skia.Color(*rgb(c), int(255 * clamp(a)))
def mix(a, b, k): return "#%02X%02X%02X" % tuple(int(round(lerp(x, y, k))) for x, y in zip(rgb(a), rgb(b)))


def paint(c, a=1.0, blur=0.0, **kw):
    p = skia.Paint(AntiAlias=True, Color=col(c, a), **kw)
    if blur > 0.3: p.setMaskFilter(skia.MaskFilter.MakeBlur(skia.kNormal_BlurStyle, blur))
    return p


def glow(c, x, y, r, color, a):
    p = skia.Paint(AntiAlias=True)
    p.setShader(skia.GradientShader.MakeRadial((x, y), r, [col(color, a), col(color, a * .45), col(color, 0)], [0, .45, 1]))
    c.drawRect(skia.Rect.MakeXYWH(x - r, y - r, 2 * r, 2 * r), p)


def fill(c, top, bottom=None):
    p = skia.Paint()
    p.setShader(skia.GradientShader.MakeLinear([(0, 0), (0, H)], [col(top), col(bottom or top)]))
    c.drawRect(skia.Rect.MakeWH(W, H), p)


def night(c, t, tint="#8E93A8", x=.5, y=.42, a=.20):
    c.drawImage(room(round(t * 30) / 30, tint, x, y, round(a, 2), W, H), 0, 0)


@functools.lru_cache(3)
def room(t, tint, x, y, a, w, h):
    """The dark room, with two soft lights that wander. Drawn once a frame, not once a blur sample."""
    s = skia.Surface(w, h); c = s.getCanvas()
    fill(c, NIGHT, "#08080A")
    glow(c, W * (x + .05 * math.sin(t * .7)), H * y, max(W, H) * .52, tint, a)
    glow(c, W * (.15 + .08 * math.sin(t * .5 + 2)), H * .95, max(W, H) * .38, tint, a * .5)
    return s.makeImageSnapshot()


class layer:
    """Everything drawn inside fades and blurs as one."""
    def __init__(self, c, a=1.0, blur=0.0, size=None):
        self.c, self.a, self.b = c, clamp(a), blur
        self.box = skia.Rect.MakeXYWH(-size[0] / 2, -size[1] / 2, *size) if size else None      # around 0,0
    def __enter__(self):
        p = skia.Paint(Alphaf=self.a)
        if self.b > .3: p.setImageFilter(skia.ImageFilters.Blur(self.b, self.b))
        self.c.saveLayer(self.box, p)
    def __exit__(self, *_): self.c.restore()


# ---------------------------------------------------------------- type

@functools.lru_cache(None)
def face(weight):
    path = os.path.join(FONTS, f"InterDisplay-{weight}.otf")
    with open(path, "rb") as f: data = f.read()
    return skia.Typeface.MakeFromFile(path), hb.Font(hb.Face(data))


@functools.lru_cache(None)
def shape(text, weight, size, tracking):
    tf, hf = face(weight)
    buf = hb.Buffer(); buf.add_str(text); buf.guess_segment_properties()
    hb.shape(hf, buf, {"kern": True, "liga": False})
    k = size / hf.face.upem
    ids, pos, x = [], [], 0.0
    for g, p in zip(buf.glyph_infos, buf.glyph_positions):
        ids.append(g.codepoint); pos.append((x + p.x_offset * k, 0)); x += p.x_advance * k + tracking * size
    font = skia.Font(tf, size); font.setSubpixel(True); font.setEdging(skia.Font.Edging.kAntiAlias)
    b = skia.TextBlobBuilder(); b.allocRunPos(font, ids, [skia.Point(*q) for q in pos])
    return b.make(), x - tracking * size


def width(words, size, tr=-.035):
    gap = size * .23
    return sum(shape(w, f, size, tr)[1] for w, f in words) + gap * (len(words) - 1)


def words(s):
    """'Reply *right here.*' -> light words, and bold ones between stars."""
    res, bold = [], False
    for i, part in enumerate(s.split("*")):
        res += [(w, "Bold" if i % 2 else "Light") for w in part.split()]
    return res


def say(c, t, s, x, y, size, t0=0.0, t1=99.0, color="#FFFFFF", align="center", step=.07, tr=-.035, leave=.22):
    """Type that comes up word by word, out of a blur, and leaves the same way. '|' breaks a line."""
    n = 0
    for li, line in enumerate(s.split("|")):
        ws = words(line)
        total = width(ws, size, tr)
        px = x - total / 2 if align == "center" else x
        for w, f in ws:
            blob, adv = shape(w, f, size, tr)
            k = expo(prog(t, t0 + n * step, .55)); e = inn(prog(t, t1, leave))
            a = k * (1 - e); n += 1
            if a > .004:
                dy = (1 - k) * size * .42 - e * size * .18
                b = (1 - k) * size * .14 + e * size * .12
                p = paint(color, a, b)
                c.drawTextBlob(blob, px, y + li * size * 1.02 + dy, p)
            px += adv + size * .23


# ---------------------------------------------------------------- pictures

LANCZOS = Image.LANCZOS
CUBIC = skia.SamplingOptions(skia.CubicResampler.CatmullRom())
MIP = skia.SamplingOptions(skia.FilterMode.kLinear, skia.MipmapMode.kLinear)


def to_skia(im):
    a = np.ascontiguousarray(np.array(im.convert("RGBA")))
    return skia.Image.fromarray(a, colorType=skia.kRGBA_8888_ColorType, copy=True).withDefaultMipmaps()


def upscale(im, up):
    """Bigger, with no dark rim where the picture is see-through."""
    w, h = im.size; a = np.array(im.convert("RGBA")).astype(np.float32); a[..., :3] *= a[..., 3:] / 255
    b = np.dstack([np.array(Image.fromarray(a[..., i]).resize((int(w * up), int(h * up)), LANCZOS)) for i in range(4)])
    b[..., :3] /= np.maximum(b[..., 3:], 1) / 255
    return Image.fromarray(np.clip(b + .5, 0, 255).astype(np.uint8))


def sheet(name): return Image.open(os.path.join(IMAGES, name + ".png")).convert("RGBA")


def lift(im, dark=False, solid=(), reach=41):
    """Words and icons off a colored ground, as see-through ink, so the color can move behind them.
    What lies in a `solid` box (x, y, w, h, radius) stays as it is."""
    a = np.array(im.convert("RGB")).astype(np.float32); g = Image.fromarray(a[..., 0].astype(np.uint8))
    first, then = (ImageFilter.MinFilter, ImageFilter.MaxFilter) if dark else (ImageFilter.MaxFilter, ImageFilter.MinFilter)
    ground = np.array(g.filter(first(reach)).filter(then(reach)).filter(ImageFilter.GaussianBlur(2))).astype(np.float32)
    pen = 238 if dark else rgb(INK)[0]
    k = np.clip((ground - a[..., 0]) / (ground - pen), 0, 1); k = np.clip((k - .07) / .93, 0, 1)
    rim = Image.new("L", (im.width, im.height)); r = min(64, im.height / 2)      # nothing from outside the island
    ImageDraw.Draw(rim).rounded_rectangle([5, 5, im.width - 6, im.height - 6], r - 5, fill=255); k = k * (np.array(rim) > 0)
    res = np.dstack([np.full_like(a, rgb(SHELL if dark else INK)), k * 255])
    for x, y, w, h, r in solid:
        m = Image.new("L", (im.width * 4, im.height * 4)); ImageDraw.Draw(m).rounded_rectangle([v * 4 for v in (x, y, x + w, y + h)], r * 4, fill=255)
        m = np.array(m.resize(im.size, LANCZOS)).astype(np.float32)[..., None] / 255
        x0, y0 = max(0, x - 3), max(0, y - 3); res[y0:y + h + 3, x0:x + w + 3, 3] = 0       # nothing left around it
        res = res * (1 - m) + np.dstack([a, np.full(k.shape, 255.)]) * m
        res[..., :3] = np.where(m > .004, a, res[..., :3])
    return Image.fromarray(np.clip(res + .5, 0, 255).astype(np.uint8), "RGBA")


#           picture, x, y, w, h, corner
PANELS = {
    "flow":   ("hero", 401, 277, 998, 419, 60),
    "alerts": ("reply", 98, 84, 885, 492, 60),
    "tiles":  ("home-tiles", 100, 78, 880, 564, 62),
    "window": ("settings-window", 160, 74, 1480, 1252, 32),
    "code":   ("code", 0, 0, 1280, 985, 84),
    "classic": (None, 0, 0, 1000, 478, 54),
}
#           what stays solid when the words are lifted,                                                   wash, level, strength
FLOW = {
    "flow":   (((31, 27, 178, 63, 31), (40, 117, 221, 221, 62), (373, 245, 87, 87, 43)),                   "#A6619C", .468, 1.0),
    "alerts": (((82, 24, 150, 56, 28), (47, 135, 69, 67, 17), (45, 260, 49, 48, 13), (45, 356, 49, 48, 13), (728, 139, 118, 58, 29)), "#5FB66C", 1.0, .6),
}


@functools.lru_cache(None)
def panel(name, up=2):
    pic, x, y, w, h, _ = PANELS[name]
    im = classic() if name == "classic" else sheet(pic).crop((x, y, x + w, y + h))
    if name in FLOW: im = lift(im, solid=FLOW[name][0])
    return to_skia(upscale(im, up)), w, h


def classic():
    """The Classic layout is small in layouts.png. Its parts are in the other pictures at full size, so it is
    put together from those, in the places and sizes it has there."""
    im = Image.new("RGBA", (1000, 478), SHELL); q = 1000 / 1608                 # positions are read off a 3x crop
    hero, tiles, menu = lift(sheet("hero").crop((401, 277, 1399, 696))), sheet("home-tiles"), sheet("menu")
    def put(part, x, y, w, a=1.0):                                              # x, y: the middle
        w = w * q; h = part.height * w / part.width; part = part.resize((round(w), round(h)), LANCZOS)
        if a < 1: part.putalpha(part.getchannel("A").point(lambda v: int(v * a)))
        im.alpha_composite(part, (round((x - 18) * q - w / 2), round((y - 18) * q - h / 2)))
    def tight(src, box):
        p = src.crop(box); return p.crop(p.getchannel("A").point(lambda v: 255 if v > 25 else 0).getbbox())
    art = sheet("hero").crop((441, 394, 662, 615)); m = Image.new("L", (884, 884)); ImageDraw.Draw(m).rounded_rectangle((2, 2, 881, 881), 248, fill=255)
    art.putalpha(m.resize(art.size, LANCZOS)); put(art, 208, 482, 278)
    name = sheet("layouts").crop((1236, 178, 1324, 204)).resize((880, 260), LANCZOS); put(name, 210, 97, 264)
    big = Image.new("RGBA", (4000, 1912)); d = ImageDraw.Draw(big); k = 4 * q
    def bar(x0, y0, x1, y1, r, c, a=255): d.rounded_rectangle([(x0 - 18) * k, (y0 - 18) * k, (x1 - 18) * k, (y1 - 18) * k], r * k, fill=(*rgb(c), a))
    bar(69, 164, 182, 271, 30, "#4F7A42"); bar(391, 472, 1575, 487, 7.5, "#C6C5BB"); bar(391, 472, 936, 487, 7.5, INK)
    bar(960, 579, 978, 636, 5, INK); bar(986, 579, 1004, 636, 5, INK); bar(760, 691, 811, 713, 11, INK, 175); bar(863, 692, 884, 713, 10.5, INK, 62)
    im.alpha_composite(big.resize(im.size, LANCZOS))
    house = tiles.crop((160, 556, 206, 600)); g = np.array(house).astype(np.float32); v = np.clip((g[..., 0] - 82) / (250 - 82), 0, 1)
    put(tight(Image.fromarray(np.dstack([np.full(g.shape[:2] + (3,), 255), v * 255]).astype(np.uint8), "RGBA"), (0, 0, 46, 44)), 125, 219, 58)
    for x, w, box in ((262, 46, (222, 38, 258, 80)), (399, 56, (278, 38, 322, 80)), (534, 48, (344, 38, 382, 80)), (669, 40, (406, 38, 442, 80)),
                      (806, 67, (460, 38, 512, 80)), (942, 45, (528, 38, 566, 80)), (1077, 52, (590, 38, 632, 80))): put(tight(hero, box), x, 219, w)
    for x, w, box in ((1168, 51, (706, 40, 746, 76)), (1263, 43, (768, 40, 800, 76)), (1391, 98, (820, 40, 886, 76)), (1511, 98, (894, 40, 962, 76)),
                      ): put(tight(hero, box), x, 96, w)
    gray = lift(menu, reach=61)
    put(tight(gray, (312, 172, 358, 216)), 1380, 219, 47, .75); put(tight(gray, (524, 172, 568, 216)), 1516, 219, 48, .75)
    put(tight(hero, (294, 128, 530, 178)), 529, 350, 273); put(tight(hero, (294, 186, 434, 218)), 491, 421, 198, .82)
    put(tight(hero, (810, 274, 872, 304)), 433, 529, 78, .55); put(tight(hero, (894, 274, 960, 304)), 1533, 529, 80, .55)
    put(tight(hero, (288, 268, 344, 308)), 804, 607, 68); put(tight(hero, (490, 268, 546, 308)), 1161, 607, 68)
    return im


# Where each island sits in the sheets: (sheet, x, y, w, h). Light column first, dark second.
def row(sheet, i, w=480, x=(48, 568), y0=48, dy=84, h=60): return ((sheet, x[0], y0 + dy * i, w, h), (sheet, x[1], y0 + dy * i, w, h))


def alert(sheet, y, x, w): return ((sheet + "-light", x, y, w, 84), (sheet + "-dark", x, y, w, 84))


#        name        where                                              wash color  level  how strong a pixel must be to be ink (light, dark)
PILLS = {
    "music":     ((("pills", 96, 195, 416, 54), ("pills", 564, 195, 415, 54)),  "#A6619C", .468, ((27, 12, 31, 30, 7),)),
    "quran":     (row("activity-pills", 1),                               "#4C8A53", .64, (.36, .40)),
    "call":      (row("activity-pills", 2),                               "#43A047", 1.0, (.26, .38)),
    "ring":      (row("activity-pills", 4),                               "#43A047", 1.0, (.34, .38)),
    "timer":     ((("pills", 96, 293, 354, 54), ("pills", 564, 293, 353, 54)),  "#F9A83C", 1.0, ()),
    "two":       ((("pills", 96, 391, 354, 54), ("pills", 564, 391, 353, 54)),  "#F9A83C", 0.0, ((5, 5, 344, 44, 22),)),
    "record":    (row("activity-pills", 6),                               "#FF3B4E", 1.0, (.42, .50)),
    "volume":    (row("level-pills", 0, 440, (48, 528)),                  "#3D6BE8", .60, (.42, .50)),
    "bright":    (row("level-pills", 2, 440, (48, 528)),                  "#C07A20", .75, (.42, .50)),
    "charging":  ((("charging-colors", 264, 320, 568, 112), ("charging-colors", 868, 320, 568, 112)), "#2F8FE8", .80, (.40, .45)),
    **{"tint%d" % i: ((("charging-colors", 264, 48 + 136 * i, 568, 112), ("charging-colors", 868, 48 + 136 * i, 568, 112)), tint, .80, (.40, .45))
       for i, tint in enumerate(("#55A85A", "#22B455", "#2F8FE8", "#2FA39B", "#C9922E", "#6E6E73"))},
    "think":     (row("agent-pills", 0),                                  "#7E57C2", .55, (.34, .42)),
    "read":      (row("agent-pills", 1),                                  "#3C8DF0", .45, (.38, .42)),
    "edit":      (row("agent-pills", 2),                                  "#C9922E", .75, (.42, .42)),
    "write":     (row("agent-pills", 3),                                  "#55A85A", .75, (.36, .38)),
    "run":       (row("agent-pills", 4),                                  "#CF5B32", .68, (.38, .44)),
    "web":       (row("agent-pills", 5),                                  "#2FA39B", .45, (.36, .40)),
    "ask":       (row("agent-pills", 7),                                  "#F0743A", 1.0, (.30, .40)),
    "airpods":   (alert("alert-frames", 228, 1598, 420),                  "#2F62EE", 1.0, (.42, .50)),
    "caps":      (alert("alert-frames", 30, 1620, 375),                   "#2FA84A", 1.0, (.36, .42)),
    "done":      (alert("alert-frames", 723, 1580, 455),                  "#2FA84A", 1.0, (.36, .42)),
    "lowpower":  (alert("charging-frames", 426, 1594, 427),               "#D08A2A", 1.0, (.40, .50)),
    "low":       (alert("charging-frames", 327, 1585, 445),               "#F0384A", .12, (.30, .44)),
    "full":      (alert("charging-frames", 129, 1572, 471),               "#2F8FE8", 1.0, (.45, .50)),
}


SOFT = ("airpods", "caps", "done", "lowpower", "low", "full", "ask", "record")        # words in their own color need a paler ground


@functools.lru_cache(None)
def ink(name, dark=False):
    """Icon and words of an island, lifted off its color so the wash can move behind them."""
    (light, night_), _, _, cut = PILLS[name]
    sheet, x, y, w, h = night_ if dark else light
    im = Image.open(os.path.join(IMAGES, sheet + ".png")).convert("RGB").crop((x, y, x + w, y + h))
    up = 4 if h < 100 else 3
    if sheet == "pills": return to_skia(upscale(lift(im, dark, cut, 25), up)), w * 60 / h        # the new pills: true ink, no threshold
    a = np.array(im.resize((w * up, h * up), LANCZOS)).astype(np.float32) / 255
    d = a.max(2) if dark else 1 - a.min(2)
    lo = cut[1 if dark else 0]
    k = np.clip((d - lo) / .20, 0, 1); k = k * k * (3 - 2 * k)
    yy, xx = np.mgrid[0:h * up, 0:w * up] / up                                  # keep only the inside of the pill
    r = h / 2; dx = np.maximum(np.maximum(r - xx, xx - (w - r)), 0)
    k *= np.hypot(dx, yy - r) < r - 3
    rgba = np.dstack([a, k]); rgba = (np.clip(rgba, 0, 1) * 255).astype(np.uint8)
    return to_skia(Image.fromarray(rgba)), w * 60 / h


def wave(c, x, y, w, h, level, kick, target, tint, strength=1.0, pt=None):
    """LevelWash as Flow paints it: two wavy sheets of color that end at `level`. `pt` is one point of the app."""
    if level <= .002: return
    for back in (True, False):
        rough = clamp(target - kick); room = min(1, level * 12)
        amp = min(9 * (pt or h / 27), h * .13) * (.25 + .75 * rough) * room
        phase = 1.5 - kick * 4 if back else kick * 5
        edge = w * level + (min(9 * (pt or h / 27), h * .12) * room if back else 0) + (amp * 2 if level > .97 else 0)
        p = skia.Path(); p.moveTo(x, y)
        for i in range(17):
            v = i / 16
            p.lineTo(x + max(0, edge + amp * math.sin(v * 2.4 * math.pi + phase)), y + h * v)
        p.lineTo(x, y + h); p.close()
        a, b = (.21, .28) if back else (.378, .504)
        q = skia.Paint(AntiAlias=True)
        q.setShader(skia.GradientShader.MakeLinear([(x, 0), (x + w * max(.05, level), 0)], [col(tint, min(1, a * strength)), col(tint, min(1, b * strength))]))
        c.drawPath(p, q)


@functools.lru_cache(None)
def sprite(name, dark):
    """A settled island with its shadow, for the wall."""
    w, h = int(natural(name) * 200) + (640 if name == "two" else 200), 400
    s = skia.Surface(w, h); island(s.getCanvas(), w / 2, h / 2, 200, name, 9, dark=dark, shadow=.13)
    return s.makeImageSnapshot().withDefaultMipmaps(), w, h


@functools.lru_cache(None)
def cover():
    return to_skia(upscale(sheet("hero").crop((445, 398, 658, 611)), 2))


def moon(c, x, y, h, k, a=1.0, shadow=.35):
    """Tiles: the second activity, a small circle that comes out from behind the pill."""
    if k <= .01: return
    r = h / 2 * lerp(.6, 1, k); x -= (1 - k) * h * 1.1
    p = skia.Path(); p.addCircle(x, y, r)
    if shadow > 0: c.drawCircle(x, y + h * .22, r, paint("#000000", shadow * a * clamp(k), h * .26))
    c.save(); c.clipPath(p, True)
    c.drawImageRect(cover(), skia.Rect.MakeXYWH(x - r, y - r, 2 * r, 2 * r), MIP, skia.Paint(AntiAlias=True, Alphaf=clamp(a))); c.restore()


def natural(name): return ink(name)[1] / 60          # width for a height of 1


def island(c, cx, cy, h, name, t=9.0, dark=False, w=None, a=1.0, ink_a=1.0, ink_dy=0.0, ink_blur=0.0, shadow=.35, level=None):
    """One island. `t` is how long it has shown: the color flows in and settles, as in the app."""
    img, nw = ink(name, dark)
    s = h / 60; w = w or nw * s
    _, tint, lv, _ = PILLS[name]
    x, y = cx - w / 2, cy - h / 2
    rr = skia.RRect.MakeRectXY(skia.Rect.MakeXYWH(x, y, w, h), h / 2, h / 2)
    if shadow > 0:
        c.save(); c.translate(0, h * .22); c.drawRRect(rr, paint("#000000", shadow * a, h * .26)); c.restore()
    if name == "two": moon(c, x + w + h * .62, cy, h, spring(t - .22, .40, .66), a, shadow)
    c.drawRRect(rr, paint(DARK if dark else SHELL, a))
    if a < .02: return
    c.save(); c.clipRRect(rr, True)
    lv = lv if level is None else level
    wave(c, x, y, w, h, lv * spring(t - .06, .55, .85), 1 - (1 - prog(t, 0, 1.1)) ** 2, 1, tint, a * (.62 if name in SOFT else 1) * (1.5 if dark and name not in ("music", "timer") else 1))
    if t < 1.2:                                                                 # the light that passes over
        g = prog(t, .25, .7); gx = x - h + (w + 2 * h) * g
        q = skia.Paint(); q.setShader(skia.GradientShader.MakeLinear([(gx - h, 0), (gx + h, h * .6)], [col("#FFFFFF", 0), col("#FFFFFF", .30 * a * math.sin(math.pi * g)), col("#FFFFFF", 0)]))
        c.drawRect(skia.Rect.MakeXYWH(x, y, w, h), q)
    q = skia.Paint(AntiAlias=True, Alphaf=clamp(a * ink_a))
    if ink_blur > .3: q.setImageFilter(skia.ImageFilters.Blur(ink_blur * .4, ink_blur))
    iw = nw * s
    c.drawImageRect(img, skia.Rect.MakeXYWH(cx - iw / 2, y + ink_dy, iw, h), MIP, q)
    c.restore()


# ---------------------------------------------------------------- depth

def project(cx, cy, w, h, rx=0.0, ry=0.0, rz=0.0, z=0.0, eye=2200.0):
    """Matrix that puts a w x h card, centred on 0,0, into the scene at an angle."""
    rx, ry, rz = map(math.radians, (rx, ry, rz)); q = []
    for x, y in ((-w / 2, -h / 2), (w / 2, -h / 2), (w / 2, h / 2), (-w / 2, h / 2)):
        x, y = x * math.cos(rz) - y * math.sin(rz), x * math.sin(rz) + y * math.cos(rz)
        y, zz = y * math.cos(rx), y * math.sin(rx)
        x, zz = x * math.cos(ry) + zz * math.sin(ry), -x * math.sin(ry) + zz * math.cos(ry)
        k = eye / (eye - zz - z)
        X, Y = cx + x - W / 2, cy + y - H / 2
        q.append(skia.Point(W / 2 + X * k, H / 2 + Y * k))
    m = skia.Matrix()
    m.setPolyToPoly([skia.Point(-w / 2, -h / 2), skia.Point(w / 2, -h / 2), skia.Point(w / 2, h / 2), skia.Point(-w / 2, h / 2)], q)
    return m


RADIUS = {n: q[5] for n, q in PANELS.items()}
TILES = [(24, 24, 408, 200), (448, 24, 196, 200), (660, 24, 196, 200), (24, 240, 408, 200), (448, 240, 196, 200), (660, 240, 196, 200), (24, 460, 832, 80)]
WARM = skia.ColorFilters.Matrix([238 / 244, 0, 0, 0, 0, 0, 234 / 244, 0, 0, 0, 0, 0, 225 / 246, 0, 0, 0, 0, 0, 1, 0])      # older pictures, in the shell's color


def inside(c, name, s, a=1.0, t=9.0, ink_a=1.0, ink_blur=0.0):
    """What a panel holds, centred on 0,0. `t` is how long it has been open: in Flow the color runs in, in Tiles they land."""
    img, w, h = panel(name); w *= s; h *= s; x, y = -w / 2, -h / 2
    q = skia.Paint(AntiAlias=True, Alphaf=clamp(a * ink_a))
    if ink_blur > .3: q.setImageFilter(skia.ImageFilters.Blur(ink_blur, ink_blur))
    if name == "code": q.setColorFilter(WARM)
    if name in FLOW:
        _, tint, lv, st = FLOW[name]
        wave(c, x, y, w, h, (lv + .004 * min(t, 4)) * spring(t, .62, .86), 1 - (1 - prog(t, 0, 1.2)) ** 2, 1, tint, st * a, pt=2 * s)
    if name == "tiles" and t < 1.2:
        for i, (tx, ty, tw, th) in enumerate(TILES):
            k = 1 if i == 3 else spring(t - .045 * i, .42, .62)                                  # small until it is in focus, then each one lands. The verse stays still
            z = lerp(.80, 1, k); mx, my = x + (tx + tw / 2) * s, y + (ty + th / 2) * s
            r = skia.Rect.MakeXYWH(mx - tw * s * z / 2, my - th * s * z / 2, tw * s * z, th * s * z)
            c.save(); c.clipRRect(skia.RRect.MakeRectXY(r, min(44, th / 2) * s * z, min(44, th / 2) * s * z), True)
            c.drawImageRect(img, skia.Rect.MakeXYWH(tx * 2, ty * 2, tw * 2, th * 2), r, MIP, q); c.restore()
        return
    c.drawImageRect(img, skia.Rect.MakeXYWH(x, y, w, h), MIP, q)


def card(c, name, s, a=1.0, dim=0.0, shadow=.55, t=9.0):
    """A panel, centred on 0,0 in the current space."""
    _, w, h = panel(name); w *= s; h *= s; r = RADIUS[name] * s
    rr = skia.RRect.MakeRectXY(skia.Rect.MakeXYWH(-w / 2, -h / 2, w, h), r, r)
    if shadow > 0:
        c.save(); c.translate(0, 34 * s); c.drawRRect(rr, paint("#000000", shadow * a, 42 * s)); c.restore()
    c.save(); c.clipRRect(rr, True)
    c.drawRRect(rr, paint(SHELL, a)); inside(c, name, s, a, t)
    if dim > 0: c.drawRRect(rr, paint("#000000", dim * a))
    c.restore()


def spotlight(c, name, s, box, a):
    """Darken the panel except one part of it (in the panel's own pixels)."""
    _, w, h = panel(name); r = RADIUS[name] * s
    x, y, bw, bh = [v * s for v in box]
    whole = skia.Path(); whole.addRoundRect(skia.Rect.MakeXYWH(-w * s / 2, -h * s / 2, w * s, h * s), r, r)
    hole = skia.Path(); hole.addRoundRect(skia.Rect.MakeXYWH(x - w * s / 2, y - h * s / 2, bw, bh), min(bw, bh) / 2, min(bw, bh) / 2)
    c.save(); c.clipPath(whole, True); c.clipPath(hole, skia.ClipOp.kDifference, True)
    c.drawPath(whole, paint("#08080B", a)); c.restore()


# ---------------------------------------------------------------- scenes

def flood(c, t, t0, color, d=.42):
    """The island's color spills out and becomes the next background: the film's own cut.
    Returns the outline of what it has covered."""
    k = inout(prog(t, t0, d))
    if k <= 0: return skia.Path()
    if k >= 1:
        fill(c, mix(color, "#FFFFFF", .10), mix(color, "#000000", .12)); p = skia.Path(); p.addRect(skia.Rect.MakeWH(W, H)); return p
    L, B = (H, W) if TALL else (W, H)
    for back in (True, False):
        e = lerp(-.12, 1.14, k) * L + (.05 * L if back else 0); amp = B * .055 * (1 - .4 * k)
        p = skia.Path(); n = 40
        pts = [(e + amp * math.sin(i / n * 2.4 * math.pi + (1.5 - k * 4 if back else k * 5)), B * i / n) for i in range(n + 1)]
        at = (lambda u, v: (v, H - u)) if TALL else (lambda u, v: (u, v))
        p.moveTo(*at(-10, 0))
        for u, v in pts: p.lineTo(*at(u, v))
        p.lineTo(*at(-10, B)); p.close()
        q = skia.Paint(AntiAlias=True)
        if back: q.setColor(col(mix(color, "#FFFFFF", .30), .55))
        else: q.setShader(skia.GradientShader.MakeLinear([(0, 0), (0, H)], [col(mix(color, "#FFFFFF", .10)), col(mix(color, "#000000", .12))]))
        c.drawPath(p, q)
    return p


BEAT = 60 / 112                                 # every cut sits on this; sound.py plays to it
T_IN, T_ONE, T_CUTS = 0.0, 4 * BEAT, 7 * BEAT
CUTS = [  # name, word, color of the room, seconds
    ("music", "Music", "#93408C", BEAT), ("call", "Calls", "#2F9E4B", BEAT), ("two", "Timers", "#E2701F", BEAT),
    ("volume", "Volume", "#3A62E0", BEAT), ("charging", "Battery", "#2C9BD6", BEAT), ("airpods", "AirPods", "#4B45C9", BEAT),
    ("record", "Recording", "#E03144", BEAT), ("quran", "Quran", "#2E6B4A", 2 * BEAT),      # a quiet moment before the rest
]
T_NOTE = T_CUTS + sum(q[3] for q in CUTS)       # beat 16
T_TABS = T_NOTE + 6 * BEAT
T_CODE = T_TABS + 8 * BEAT
T_WORK = T_CODE + 4 * BEAT
T_TINT = T_WORK + 6 * BEAT                      # beat 40
T_WALL = T_TINT + 4 * BEAT
T_LOGO = T_WALL + 4 * BEAT
END = T_LOGO + 7.5 * BEAT
TAP = 4.5 * BEAT                                # Reply, after T_NOTE
TAB = 2 * BEAT                                # from one tab to the next
STEPS = [0] + [(1 + i * .75) * BEAT for i in range(6)]      # the agent's steps, after T_WORK

SWARM = [  # x, y (share of the frame from the centre), size, depth blur, turn, name
    (-.36, -.34, 1.00, 0, -7, "music"), (.35, -.36, .92, 0, 6, "charging"), (-.38, .17, .72, 2, 5, "timer"),
    (.42, -.17, .78, 1, -6, "call"), (-.30, .37, 1.12, 0, 6, "airpods"), (.33, .36, 1.04, 0, -5, "volume"),
    (.02, -.45, .60, 4, 2, "caps"), (.04, .47, .62, 4, -3, "low"), (-.50, -.17, 1.45, 11, 9, "quran"),
    (.55, .20, 1.60, 12, -9, "record"), (-.14, -.24, .42, 5, -4, "bright"), (.17, .25, .44, 5, 5, "lowpower"),
    (.62, -.44, 1.3, 9, 10, "done"), (-.60, .50, 1.3, 9, -10, "ask"),
]
SWARM_TALL = [
    (-.17, -.37, .95, 0, -6, "music"), (.22, -.29, .86, 0, 5, "charging"), (-.24, -.22, .66, 2, 6, "timer"),
    (.26, -.13, .62, 2, -6, "caps"), (-.20, .16, .84, 0, 5, "airpods"), (.18, .27, .95, 0, -5, "volume"),
    (-.16, .34, .74, 1, -5, "call"), (.22, .43, .66, 3, 4, "low"), (-.66, -.115, 1.4, 11, 8, "quran"),
    (.70, .165, 1.4, 12, -8, "record"), (.10, -.45, .56, 4, -3, "bright"), (-.30, .47, .6, 4, 5, "lowpower"),
]


def s_swarm(c, t):
    """Fourteen little messages, then all of them pulled into one place."""
    night(c, t)
    pull = inn(prog(t, 1.52, .62))
    base = pick(96, 88)
    order = sorted(pick(SWARM, SWARM_TALL), key=lambda q: q[2])
    for i, (x, y, s, b, turn, name) in enumerate(order):
        go = inn(prog(t, 1.49 + (i % 5) * .035, .55))
        born = out(prog(t, -.35 + i * .012, .8))
        push = 1 + .045 * t                                                     # slow push in
        px = CX() + x * W * push * (1 - go) + 9 * math.sin(t * 1.1 + i)
        py = CY() + y * H * push * (1 - go) + 9 * math.cos(t * .9 + i * 2)
        if go >= .995: continue
        k = s * lerp(1.12, 1, born) * lerp(1, .30, go)
        c.save(); c.translate(px, py); c.rotate(turn * (1 - go) + 1.2 * math.sin(t + i))
        blur = b * (1 - go)
        if blur > .5:
            with layer(c, .85, blur, (natural(name) * base * k + blur * 6, base * k + blur * 6)): island(c, 0, 0, base * k, name, t + .5, shadow=0)
        else: island(c, 0, 0, base * k, name, t - i * .05 + .5, shadow=.5)
        c.restore()
    say(c, t, pick("Your Mac has *a lot to say.*", "Your Mac has|*a lot to say.*"), CX(), CY() + pick(30, 0), pick(118, 132), .12, 1.42, step=.07)


def s_one(c, t):
    """Impact: one island, and a ring of light."""
    u = t - T_ONE
    night(c, t, a=.20 + .25 * math.exp(-u * 4))
    for i in range(2):
        k = out(prog(u, i * .10, 1.0))
        if 0 < k < 1: c.drawOval(skia.Rect.MakeXYWH(CX() - k * W * .62, CY() - k * W * .62, k * W * 1.24, k * W * 1.24),
                                 paint("#FFFFFF", .30 * (1 - k), Style=skia.Paint.kStroke_Style, StrokeWidth=2 + 12 * (1 - k)))
    h = pick(132, 118); s = .25 + .75 * spring(u + .05, .46, .58)
    idle(c, CX(), CY(), h * s, lerp(1.0, 5.6, spring(u, .5, .7)))
    say(c, u, "Now, *one island.*", CX(), CY() + pick(270, 280), pick(124, 122), .16, 1.16, step=.08)


@functools.lru_cache(None)
def idle_ink():
    im = Image.open(os.path.join(IMAGES, "idle.png")).convert("RGB"); w, h = im.size
    a = np.array(im.resize((w * 4, h * 4), LANCZOS)).astype(np.float32) / 255
    k = np.clip((1 - a.min(2) - .10) / .30, 0, 1); k[:, :60] = 0; k[:, -60:] = 0
    return to_skia(Image.fromarray((np.dstack([a, k]) * 255).clip(0, 255).astype(np.uint8))), w, h


def idle(c, cx, cy, h, ratio, a=1.0):
    img, w0, h0 = idle_ink()
    w = max(h, h * ratio); rr = skia.RRect.MakeRectXY(skia.Rect.MakeXYWH(cx - w / 2, cy - h / 2, w, h), h / 2, h / 2)
    c.drawRRect(rr, paint("#FFFFFF", .35 * a, h * .5))
    c.drawRRect(rr, paint(SHELL, a))
    # the monogram stays left, the battery right, as the island grows
    m = clamp((ratio - 2.6) / 2.4) * a
    k = h / h0; p = skia.Paint(AntiAlias=True, Alphaf=m)
    c.drawImageRect(img, skia.Rect.MakeXYWH(0, 0, 300, h0 * 4), skia.Rect.MakeXYWH(cx - w / 2, cy - h / 2, 75 * k, h), MIP, p)
    c.drawImageRect(img, skia.Rect.MakeXYWH(w0 * 4 - 320, 0, 320, h0 * 4), skia.Rect.MakeXYWH(cx + w / 2 - 80 * k, cy - h / 2, 80 * k, h), MIP, p)


def leave(c, name, w, h, e):
    """What the island showed before, sliding up and out of it."""
    if e >= 1: return
    c.save(); c.clipRRect(skia.RRect.MakeRectXY(skia.Rect.MakeXYWH(CX() - w / 2, CY() - h / 2, w, h), h / 2, h / 2), True)
    q = skia.Paint(AntiAlias=True, Alphaf=(1 - e) ** 2); q.setImageFilter(skia.ImageFilters.Blur(6 * e + .1, 14 * e + .1))
    y = CY() - h / 2 - e * h * .6
    if name:
        img, nw = ink(name); iw = nw * h / 60
        c.drawImageRect(img, skia.Rect.MakeXYWH(CX() - iw / 2, y, iw, h), MIP, q)
    else:
        img, w0, h0 = idle_ink(); k = h / h0
        c.drawImageRect(img, skia.Rect.MakeXYWH(60, 0, 240, h0 * 4), skia.Rect.MakeXYWH(CX() - w / 2 + 15 * k, y, 60 * k, h), MIP, q)
        c.drawImageRect(img, skia.Rect.MakeXYWH(w0 * 4 - 320, 0, 220, h0 * 4), skia.Rect.MakeXYWH(CX() + w / 2 - 80 * k, y, 55 * k, h), MIP, q)
    c.restore()


def s_cuts(c, t):
    """The island never moves. Its color floods the room, and on that cut it is something else."""
    night(c, t); start = T_CUTS; prev = None; now = None
    for i, (name, word, color, d) in enumerate(CUTS):
        flood(c, t, start - .16, color)
        if t >= start: now = (i, start)
        start += d
    flood(c, t, T_NOTE - .16, NIGHT)
    h = pick(150, 116)
    if now is None:
        idle(c, CX(), CY(), pick(132, 118), 5.6); return
    i, t0 = now; name, word, color, d = CUTS[i]; u = t - t0
    k = spring(u, .34, .72)
    wn = natural(name); wp = natural(CUTS[i - 1][0]) if i else 5.6
    bump = 1 + .055 * math.exp(-u * 9)
    e = expo(prog(u, 0, .42))
    w = lerp(wp, wn, k) * h * bump
    glow(c, CX(), CY(), W * pick(.42, .8), "#FFFFFF", (.16 + .12 * math.exp(-u * 8)) * (1 if i else smooth(prog(u, .05, .3))))
    island(c, CX(), CY(), h * bump, name, u + .10, w=w, ink_a=e, ink_dy=(1 - e) * h * .55, ink_blur=(1 - e) * 16, shadow=.30)
    leave(c, CUTS[i - 1][0] if i else None, w, h, e)
    size = pick(190, 190)
    f = expo(prog(u, 0, .34)); blob, adv = shape(word, "Bold", size, -.045)
    c.drawTextBlob(blob, CX() - adv / 2, CY() + pick(320, 330) + (1 - f) * 70, paint("#FFFFFF", f, (1 - f) * 22))


def s_note(c, t):
    """A message lands, opens, and the camera goes to Reply."""
    u = t - T_NOTE
    if u < .30:                                                                 # the last color drains into the night
        fill(c, mix(CUTS[-1][2], "#FFFFFF", .10), mix(CUTS[-1][2], "#000000", .12)); flood(c, t, T_NOTE - .16, NIGHT)
        with layer(c, smooth(prog(u, .12, .18))): night(c, t, "#6FA8FF", .5, .40, .24)
    else: night(c, t, "#6FA8FF", .5, .40, .24)
    grow = spring(u - .02, .46, .74); opened = spring(u - 2 * BEAT + .06, .46, .80)
    zoom = inout(prog(u, 1.55, .75))
    s1 = pick(1.24, 1.10); _, pw, ph = panel("alerts"); pw *= s1; ph *= s1
    h0 = pick(150, 116); w0 = natural("quran") * h0
    ry, rh = (171 - 246) * s1, 146 * s1                                         # the newest message: the island opens around it
    k = min(1, opened); over = 1 + .10 * max(0, opened - 1)
    w = lerp(w0, pw, grow); h1 = lerp(h0, rh, grow)
    top, bottom = lerp(ry - h1 / 2, -ph / 2, k), lerp(ry + h1 / 2, ph / 2, k); h = bottom - top
    r = lerp(h0 / 2, RADIUS["alerts"] * s1, grow)
    reply = ((728 + 59) * s1 - pw / 2, (139 + 29) * s1 - ph / 2)                # centre of the Reply button
    cy = CY() - pick(34, 60)
    cam = lerp(1, pick(1.62, 1.75), zoom) * (1 + .012 * u) * over
    fx, fy = reply[0] * zoom * pick(.80, .92), reply[1] * zoom * pick(1.0, .8)
    gone = inn(prog(u, 2.86, .35))
    c.save(); c.translate(CX() - pick(gone * W * 1.35, 0), cy - pick(0, gone * H * .9)); c.scale(cam, cam); c.translate(-fx, -fy)
    m = project(W / 2, H / 2, pw, ph, rx=lerp(0, 9, zoom), ry=lerp(0, -10, zoom)); m.postTranslate(-W / 2, -H / 2); c.concat(m)
    c.translate(0, -ry * (1 - k) + pick(34, 60) * (1 - k))
    rr = skia.RRect.MakeRectXY(skia.Rect.MakeLTRB(-w / 2, top, w / 2, bottom), min(r, h / 2), min(r, h / 2))
    c.save(); c.translate(0, 34); c.drawRRect(rr, paint("#000000", .5, 46)); c.restore()
    c.drawRRect(rr, paint(SHELL)); c.save(); c.clipRRect(rr, True)
    a1 = smooth(prog(u, .10, .22)); inside(c, "alerts", s1, 1, u - .06, ink_a=a1, ink_blur=(1 - a1) * 14)
    if zoom > 0: spotlight(c, "alerts", s1, (728, 139, 118, 58), .84 * zoom)
    c.restore()
    if u < .3: c.save(); c.translate(-CX(), ry - CY()); leave(c, "quran", w, h, expo(prog(u, 0, .28))); c.restore()
    tap = prog(u, TAP, .5)
    if tap > 0: c.drawCircle(*reply, 20 + 95 * out(tap), paint("#FFFFFF", .8 * (1 - tap), Style=skia.Paint.kStroke_Style, StrokeWidth=4))
    c.restore()
    say(c, u, pick("Answer *without leaving.*", "Answer|*without leaving.*"), CX(), pick(H * .86, 1190), pick(112, 128), .30, 1.42)
    say(c, u, "Just *reply.*", CX(), pick(H * .88, 1230), pick(128, 142), 1.86, 2.80)


TABS = [("flow", "*Flow.* Color fills it.", "#B07BB0"), ("tiles", "*Tiles.* All at a glance.", "#E0A05A"),
        ("classic", "*Classic.* The original.", "#7FA873"), ("window", "Preview it *live.*", "#8FA6D0")]


def s_tabs(c, t):
    """A whip pan along the three layouts, then the window where you pick one. The one in focus is sharp,
    the others turn away into the dark."""
    u = t - T_TABS; step = TAB
    pos = -1.25 + 1.25 * expo(prog(u, 0, .62))
    for i in range(1, 4): pos += expo(prog(u, i * step - .04, .60))
    pos += 1.5 * inn(prog(u, 8 * BEAT - .32, .32))
    f = clamp(pos, 0, 3); i0 = int(min(2, f)); tint = mix(TABS[i0][2], TABS[i0 + 1][2], f - i0)
    night(c, t, tint, .5, .42, .30)
    for i in sorted(range(4), key=lambda i: -abs(i - pos)):
        off = i - pos; name = TABS[i][0]; _, w, h = panel(name)
        if abs(off) > 2.2: continue
        s = pick(1.20, .98) * (1.10 if name == "tiles" else 1) if name != "window" else pick(.65, .66)
        shown = u - (i * step - .04 if i else .12) - .10; s *= 1 + .022 * clamp(shown, 0, 2)      # closer, slowly
        w *= s; h *= s
        side = math.copysign(min(1, abs(off)) ** .9, off)
        if TALL: m = project(CX(), CY() - 60 + off * 930, w, h, rx=side * -42, z=-abs(off) * 420)
        else: m = project(CX() + off * 1160, H * .43, w, h, ry=side * -46, z=-abs(off) * 420)
        away = clamp(abs(off))
        c.save(); c.concat(m)
        if away > .05 and abs(off) > .5:
            with layer(c, 1, away * 7, (w + 60, h + 60)): card(c, name, s, dim=.62 * away, shadow=0, t=shown)
        else: card(c, name, s, dim=.62 * away, t=shown)
        c.restore()
    for i, (_, label, _) in enumerate(TABS):
        a = i * step + (.10 if i == 0 else .06)
        say(c, u, label, CX(), pick(H * .925, 1290), pick(100, 108), a, a + step - .24 if i < 3 else 8 * BEAT - .38, step=.045, leave=.14)


def s_code(c, t):
    """The agent's tab at an angle, a light on the line it edits, then a dive into its island."""
    u = t - T_CODE
    night(c, t, "#8E7BE0", pick(.68, .5), .45, .30)
    dive = inn(prog(u, 3 * BEAT, BEAT))
    k = expo(prog(u, 0, .9)); s = pick(.93, .80)
    _, w, h = panel("code"); w *= s; h *= s
    drift = u * .8
    cx, cy = pick(1385, CX()), pick(H * .52, 1010)
    ax, ay = (580 / 1280 - .5) * w, (50 / 985 - .5) * h                         # the small black island in the panel
    z = 1 + dive * 15
    tilt = (1 - dive)
    m = project(cx, cy + (1 - k) * 520, w, h, rx=(16 - drift * 3 + (1 - k) * 30) * tilt, ry=pick(-24 + drift * 5, -9 + drift * 5) * tilt, rz=pick(4, 2) * tilt)
    p = m.mapXY(ax, ay); tx, ty = lerp(p.x(), CX(), smooth(prog(u, 3 * BEAT, .5))), lerp(p.y(), CY(), smooth(prog(u, 3 * BEAT, .5)))
    c.save(); c.translate(tx, ty); c.scale(z, z); c.translate(-p.x(), -p.y())
    c.save(); c.concat(m); card(c, "code", s, a=smooth(prog(u, 0, .25)))
    lit = smooth(prog(u, .70, .30)) * (1 - smooth(prog(u, 1.42, .2)))
    if lit > 0: spotlight(c, "code", s, (24, 584, 1232, 62), .55 * lit)
    c.restore(); c.restore()
    say(c, u, pick("Chat with|your *coding*|*agent.*", "Chat with your|*coding agent.*"), pick(120, CX()), pick(H * .41, 400), pick(112, 122), .20, 1.50, align=pick("left", "center"))
    if dive > .6: fill_a(c, "#000000", smooth((dive - .6) / .4))


def fill_a(c, color, a): c.drawRect(skia.Rect.MakeWH(W, H), paint(color, a))


WORK = ["think", "read", "edit", "ask", "run", "write", "done"]


def s_work(c, t):
    """What the agent is doing, one step a beat, on a turning wheel."""
    u = t - T_WORK
    pos = -1.3 * (1 - expo(prog(u, 0, .5)))
    for i in range(1, len(WORK)): pos += spring(u - STEPS[i] + .05, .26, .80)
    f = int(clamp(round(pos), 0, len(WORK) - 1)); tint = PILLS[WORK[f]][1]
    fill(c, "#000000"); night_a = smooth(prog(u, 0, .3))
    with layer(c, night_a): night(c, t, tint, pick(.68, .5), .46, .34)
    h = pick(108, 116); cx, cy = pick(1330, CX()), pick(H * .5, 1000)
    for i in sorted(range(len(WORK)), key=lambda i: -abs(i - pos)):
        off = i - pos
        if abs(off) > 3: continue
        ang = off * 27; y = math.sin(math.radians(ang)) * pick(390, 400); d = 1 - math.cos(math.radians(ang))
        k = 1 - d * .62; a = clamp(1.05 - abs(off) * .42)
        c.save(); c.translate(cx, cy + y); c.scale(k, k * (1 - d * .5))
        b = max(0, abs(off) - .35) * 3.2
        shown = u - STEPS[i] + .12 if i else u + .1
        if b > .6:
            with layer(c, a, b, (natural(WORK[i]) * h + 80, h * 2)): island(c, 0, 0, h, WORK[i], shown, shadow=.3)
        else: island(c, 0, 0, h * (1 + .05 * clamp(1 - abs(off))), WORK[i], shown, shadow=.5)
        c.restore()
    say(c, u, pick("Then *watch*|*it work.*", "Then *watch*|*it work.*"), pick(120, CX()), pick(H * .47, 390), pick(128, 144), .12, 6 * BEAT - .34, align=pick("left", "center"))


TINTS = [("tint0", "#4E8F55", 0), ("tint2", "#2B7FD9", 1), ("tint3", "#1F8F89", 1.75), ("tint4", "#C08A26", 2.5), ("tint1", "#16A34A", 3)]


def s_tint(c, t):
    """The same island in one color after another, faster and faster."""
    u = t - T_TINT; now = None
    if u < .45: s_work(c, t)
    for name, color, at in TINTS:
        flood(c, t, T_TINT + at * BEAT - (.16 if at else 0), color, .42 if at < 1.5 else .34)
        if u >= at * BEAT + (.15 if not at else 0): now = (name, at * BEAT)
    if now is None: return
    name, t0 = now; v = u - t0; first = t0 == 0
    glow(c, CX(), CY(), W * pick(.42, .8), "#FFFFFF", .16 * smooth(prog(u, .1, .3)))
    h = pick(168, 150) * (1 + .05 * math.exp(-v * 9)); k = spring(u - .08, .42, .72) if first else 1
    island(c, CX(), CY(), h * lerp(.6, 1, k), name, v, a=smooth(prog(u, .15, .10)), shadow=.30)
    say(c, u, "Pick *your color.*", CX(), CY() + pick(290, 300), pick(150, 136), .22, 4 * BEAT - .20)
    d = pick(30, 34); gap = d * 2.1                                             # one dot a color, the one in use is ringed
    for i, (n, color, at) in enumerate(TINTS):
        a = expo(prog(u, .35 + i * .04, .5)) * (1 - inn(prog(u, 4 * BEAT - .20, .2)))
        x, y = CX() + (i - (len(TINTS) - 1) / 2) * gap, CY() + pick(400, 420) + (1 - a) * 30
        c.drawCircle(x, y, d / 2, paint(mix(PILLS[n][1], "#FFFFFF", .25), a))
        if n == name: c.drawCircle(x, y, d * .5 + 9 * spring(v, .3, .6), paint("#FFFFFF", a, Style=skia.Paint.kStroke_Style, StrokeWidth=4))


def s_wall(c, t):
    """Light and dark, all of it at once, seen from further and further back, then into one point."""
    u = t - T_WALL
    if u < .5: s_tint(c, t)
    seen = flood(c, t, T_WALL, SKY, .46)
    names = list(PILLS); back = expo(prog(u, .02, 1.4)); go = inn(prog(u, 3 * BEAT + .02, .51))
    z = lerp(2.6, 1.0, back) * (1 - go * .93)
    c.save(); c.clipPath(seen, True); c.translate(CX(), pick(H / 2, CY())); c.scale(z, z); c.rotate(-11 + go * 50)
    h = pick(74, 72); dy = h * 1.55
    rows = pick(8, 13)
    with layer(c, 1 - smooth(prog(go, .82, .18))):
        for r in range(-rows, rows + 1):
            shift = (u * 150 + 60) * (1 if r % 2 else -1); x = -pick(1500, 1300) + shift + (r * 137) % 300; j = r * 5
            while x < pick(1500, 1300):
                n = names[j % len(names)]; w = natural(n) * h; dark = (j * 7 + r) % 3 == 0
                sx, sy = (x + w / 2) * z, r * dy * z
                if abs(sx) < W * .95 and abs(sy) < H * .85:
                    img, iw, ih = sprite(n, dark); k = h / 200
                    c.drawImageRect(img, skia.Rect.MakeXYWH(x + w / 2 - iw * k / 2, r * dy - ih * k / 2, iw * k, ih * k), MIP, skia.Paint())
                x += w + h * (1.7 if n == "two" else .5); j += 1
    c.restore()
    veil = smooth(prog(u, .25, .4)) * (1 - prog(u, 1.50, .25))
    if veil > 0:                                                                # clear the middle for the words
        c.save(); c.translate(CX(), pick(H / 2, CY() + 30)); c.scale(pick(1.45, 1.0), pick(.42, .55))
        for r_ in (900, 820, 740): glow(c, 0, 0, r_, SKY, .95 * veil)
        c.restore()
    say(c, u, pick("Light. Dark. *Yours.*", "Light. Dark.|*Yours.*"), CX(), pick(H / 2 + 36, CY() - 10), pick(124, 140), .24, 1.48, color=INK, step=.06)


@functools.lru_cache(None)
def mark():
    import re
    svg = open(os.path.join(HERE, "..", "..", "assets", "icon.svg")).read()
    return svgpath(re.search(r' d="([^"]+)"', svg).group(1))


def svgpath(d):
    """The icon only uses M, L, Q and Z."""
    import re
    p = skia.Path(); tok = re.findall(r"[MLQZ]|-?\d+\.?\d*", d); i = 0; cmd = None
    while i < len(tok):
        if tok[i] in "MLQZ": cmd = tok[i]; i += 1
        if cmd == "Z": p.close(); continue
        n = {"M": 2, "L": 2, "Q": 4}[cmd]; v = [float(q) for q in tok[i:i + n]]; i += n
        {"M": p.moveTo, "L": p.lineTo, "Q": p.quadTo}[cmd](*v)
    return p


def tile(c, cx, cy, s, a=1.0):
    """The app icon: the monogram on an ink tile, so it stands on the light ground."""
    c.save(); c.translate(cx, cy); c.scale(s / 824, s / 824)
    rr = skia.RRect.MakeRectXY(skia.Rect.MakeXYWH(-412, -412, 824, 824), 186, 186)
    c.save(); c.translate(0, 70); c.drawRRect(rr, paint("#3C4A66", .30 * a, 70)); c.restore()
    c.drawRRect(rr, paint(SHELL, a)); c.translate(-512, -512); c.drawPath(mark(), paint(INK, a)); c.restore()


def s_logo(c, t):
    u = t - T_LOGO
    k = smooth(prog(u, 0, .45)); fill(c, mix(mix(SKY, "#FFFFFF", .10), "#E3E8F2", k), mix(mix(SKY, "#000000", .12), "#C3CEE1", k))
    glow(c, CX(), pick(H * .45, CY()), W * .6, "#FFFFFF", .9 * k)
    pop = .12 + .88 * spring(u + .06, .46, .60); go = inout(prog(u, .50, .55))
    size = pick(230, 270)
    ys = pick(H * .45, 700)
    blobs = shape("Rynamic", "Bold", pick(196, 210), -.045); adv = blobs[1]
    gap = 54
    total = size + gap + adv
    x0 = CX(); x1 = CX() - total / 2 + size / 2
    ix = lerp(x0, x1, go) if not TALL else CX()
    iy = ys if not TALL else lerp(CY(), ys, go)
    for i in range(3):
        k = out(prog(u, i * .09, 1.2))
        if 0 < k < 1:
            r = size * .5 + k * W * .5
            c.drawOval(skia.Rect.MakeXYWH(ix - r, iy - r, 2 * r, 2 * r), paint(INK, .13 * (1 - k), Style=skia.Paint.kStroke_Style, StrokeWidth=3))
    # name: letter by letter, out of a blur
    x = CX() - total / 2 + size + gap if not TALL else CX() - adv / 2
    y = ys + 68 if not TALL else ys + 390
    px = x; fs = pick(196, 210)
    for i, ch in enumerate("Rynamic"):
        w_to = shape("Rynamic"[:i], "Bold", fs, -.045)[1] + (-.045 * fs if i else 0) if i else 0
        k = expo(prog(u, .72 + i * .045, .5))
        if k > .004: c.drawTextBlob(shape(ch, "Bold", fs, 0)[0], x + w_to - (1 - k) * 46, y, paint(INK, k, (1 - k) * 20))
    tile(c, ix, iy, size * pop)
    say(c, u, pick("A Dynamic Island *for your Mac.*", "A Dynamic Island|*for your Mac.*"), CX(), pick(H * .45 + 262, ys + 545), pick(66, 82), 1.18, color=INK, step=.05, tr=-.02)
    k = expo(prog(u, 1.62, .7))
    if k > 0:
        s = "Free and open source"; url = "github.com/rayenking/rynamic"
        yy = pick(H * .45 + 372, ys + 790)
        for j, (txt, wt, cc) in enumerate(((s, "SemiBold", "#4F5A70"), (url, "SemiBold", INK))):
            b, a = shape(txt, wt, pick(38, 46), -.01)
            c.drawTextBlob(b, CX() - a / 2, yy + j * pick(58, 70) + (1 - k) * 24, paint(cc, k, (1 - k) * 8))


SCENES = [(T_IN, s_swarm), (T_ONE, s_one), (T_CUTS - .16, s_cuts), (T_NOTE, s_note), (T_TABS, s_tabs), (T_CODE, s_code), (T_WORK, s_work), (T_TINT, s_tint), (T_WALL, s_wall), (T_LOGO, s_logo)]
# Where things move fast enough to need motion blur: (from, to).
FAST = [(1.45, 2.6), (T_NOTE - .02, T_NOTE + .35), (T_NOTE + .98, T_NOTE + 1.38), (T_NOTE + 1.6, T_NOTE + 2.3), (T_NOTE + 2.85, T_CODE), (T_CODE - .02, T_CODE + .5),
        (T_CODE + 1.6, T_WORK + 2.9), (T_WALL, T_WALL + .8), (T_WALL + 1.6, T_LOGO + .3), (T_LOGO + .5, T_LOGO + 1.1)]


def draw(surface, t):
    c = surface.getCanvas(); c.resetMatrix(); c.clear(skia.ColorBLACK)
    fn = [f for a, f in SCENES if t >= a - 1e-6][-1] if t > 0 else s_swarm
    fn(c, max(0, t))


def scene_at(t): return [a for a, _ in SCENES if t >= a - 1e-6][-1]


@functools.lru_cache(None)
def grain(i, w, h):
    return np.random.default_rng(i).normal(0, 1.5, (h, w, 1)).astype(np.float32)


def cut_samples(t):
    """The flood is quick, what follows it is still."""
    a = T_CUTS - .16
    if not a <= t <= T_NOTE + .4: return 1
    for *_, d in CUTS:
        if a <= t <= a + .5: return 9
        a += d
    return 1 if t < T_NOTE - .16 else 9


def tint_samples(t): return 9 if any(-.16 <= t - T_TINT - at * BEAT <= .45 for *_, at in TINTS) else 1


def frame(surface, t, fps, i=0, samples=None):
    n = samples or (pick(10, 18) if any(a <= t <= b for a, b in FAST) else max(cut_samples(t), tint_samples(t)))
    shutter = .8 / 60 if fps == 60 else .62 / 30
    acc = None; base = scene_at(t)
    for k in range(n):
        q = t + shutter * k / n
        if q >= END or scene_at(q) != base: q = t                              # never smear across a cut
        draw(surface, q)
        a = surface.toarray(colorType=skia.kRGBA_8888_ColorType)[..., :3]
        acc = a.astype(np.float32) if acc is None else acc + a
    return np.clip(acc / n + grain(i % 4, W, H) + .5, 0, 255).astype(np.uint8)


def chunk(job):
    tall, fps, a, b, path = job
    setup(tall); s = skia.Surface(W, H)
    p = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(fps), "-i", "-",
                          "-c:v", "libx264", "-preset", "ultrafast", "-crf", "8", "-pix_fmt", "yuv444p", path], stdin=subprocess.PIPE)
    for i in range(a, b): p.stdin.write(frame(s, i / fps, fps, i).tobytes())
    p.stdin.close(); p.wait(); return path


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("kind", choices=("wide", "reel")); ap.add_argument("out")
    ap.add_argument("--at", type=float); ap.add_argument("--fps", type=int); ap.add_argument("--crf", default="20")
    o = ap.parse_args(); tall = o.kind == "reel"; setup(tall); fps = o.fps or (30 if tall else 60)
    os.makedirs(os.path.dirname(os.path.abspath(o.out)), exist_ok=True)
    if o.at is not None: Image.fromarray(frame(skia.Surface(W, H), o.at, fps)).save(o.out); return
    n = int(END * fps); size = 24
    with tempfile.TemporaryDirectory() as d:
        jobs = [(tall, fps, a, min(n, a + size), os.path.join(d, f"{a:06d}.mkv")) for a in range(0, n, size)]
        with ProcessPoolExecutor(os.cpu_count()) as ex:
            for k, _ in enumerate(ex.map(chunk, jobs)): print(f"\r{k + 1}/{len(jobs)}", end="", file=sys.stderr)
        lst = os.path.join(d, "list.txt"); open(lst, "w").write("".join(f"file '{j[4]}'\n" for j in jobs))
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", lst, "-c:v", "libx264", "-preset", "slow", "-crf", o.crf,
                        "-pix_fmt", "yuv420p", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-vf", "scale=out_color_matrix=bt709:out_range=tv",
                        "-movflags", "+faststart", o.out], check=True)


if __name__ == "__main__": main()
