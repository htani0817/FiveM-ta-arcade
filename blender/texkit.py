# -*- coding: utf-8 -*-
# テクスチャを作る道具（コインプッシャー・スロット・パチンコで共通）。numpy と Pillow を使う
import io, json, math, os, struct, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
TEX = os.path.join(HERE, "tex")
PNG = sys.argv[1] if len(sys.argv) > 1 else None  # 確認用の PNG を置く場所（省略すると作らない）
rng = np.random.default_rng(20261226)

F_NUM = "C:/Windows/Fonts/bahnschrift.ttf"
F_HEAVY = "C:/Windows/Fonts/ariblk.ttf"
F_BOLD = "C:/Windows/Fonts/arialbd.ttf"
F_JP = "C:/Windows/Fonts/YuGothB.ttc"

INK = (10, 11, 14)
SILVER = (198, 202, 210)


def font(p, s):
    return ImageFont.truetype(p, int(s))


def noise(h, w, ch, cw):
    g = rng.random((ch, cw)).astype(np.float32)
    im = Image.fromarray(g, "F").resize((w, h), Image.Resampling.BICUBIC)
    return np.asarray(im)


def fbm(h, w, base=4, octaves=5):
    out, amp, tot = np.zeros((h, w), np.float32), 1.0, 0.0
    asp = max(1, round(w / h * base)), max(1, round(h / w * base))
    for o in range(octaves):
        out += noise(h, w, min(h, max(base, asp[1]) * 2 ** o + 1), min(w, max(base, asp[0]) * 2 ** o + 1)) * amp
        tot += amp
        amp *= 0.5
    return out / tot


def normal_from(h, k):
    dx, dy = np.gradient(h, axis=1), np.gradient(h, axis=0)
    nx, ny, nz = -dx * k, dy * k, np.ones_like(h)
    l = np.sqrt(nx * nx + ny * ny + nz * nz)
    return np.stack([nx / l, ny / l, nz / l], -1) * 0.5 + 0.5


def write_dds(name, arr, normal=False, fmt="DXT1"):
    mode = "RGBA" if arr.shape[-1] == 4 else "RGB"
    im = Image.fromarray((np.clip(arr, 0, 1) * 255 + 0.5).astype(np.uint8), mode)
    levels, w, h, cur = [], im.width, im.height, im
    while True:
        bio = io.BytesIO()
        cur.save(bio, "DDS", pixel_format=fmt)
        levels.append(bio.getvalue()[128:])
        if min(w, h) <= 4:
            break
        w, h = w // 2, h // 2
        cur = im.resize((w, h), Image.Resampling.BOX)
        if normal:
            a = np.asarray(cur).astype(np.float32) / 127.5 - 1
            a /= np.maximum(np.linalg.norm(a, axis=-1, keepdims=True), 1e-6)
            cur = Image.fromarray(((a * 0.5 + 0.5) * 255 + 0.5).astype(np.uint8), "RGB")
    hdr = struct.pack("<4s7I", b"DDS ", 124, 0x1 | 0x2 | 0x4 | 0x1000 | 0x20000 | 0x80000, im.height, im.width, len(levels[0]), 0, len(levels))
    hdr += b"\0" * 44 + struct.pack("<2I4s5I", 32, 0x4, fmt.encode(), 0, 0, 0, 0, 0) + struct.pack("<5I", 0x8 | 0x1000 | 0x400000, 0, 0, 0, 0)
    with open(os.path.join(TEX, name + ".dds"), "wb") as f:
        f.write(hdr + b"".join(levels))
    if PNG:
        os.makedirs(PNG, exist_ok=True)
        im.save(os.path.join(PNG, name + ".png"))
    print("wrote", name, im.size, "mips", len(levels))


def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def vgrad(w, h, stops):
    ys = np.linspace(0, 1, h)
    ps = [s[0] for s in stops]
    a = np.stack([np.interp(ys, ps, [s[1][c] for s in stops]) for c in range(3)], -1)
    return Image.fromarray(np.repeat(a[:, None, :], w, 1).astype(np.uint8), "RGB")


def star(c, r, k=0.42, rot=0.0):
    return [(c[0] + math.sin(rot + i * math.pi / 5) * (r if i % 2 == 0 else r * k), c[1] - math.cos(rot + i * math.pi / 5) * (r if i % 2 == 0 else r * k)) for i in range(10)]


def ring_text(im, text, r, size, start, step, fill, inward=False):
    """円に沿って文字を並べる（start・step は度。inward なら下側を左から読める向き）"""
    n = im.width
    for i, ch_ in enumerate(text):
        t = Image.new("L", (int(size * 2), int(size * 2)), 0)
        ImageDraw.Draw(t).text((size, size), ch_, font=font(F_HEAVY, size), fill=255, anchor="mm")
        a = start + step * i
        t = t.rotate((180 - a) if inward else -a, Image.Resampling.BICUBIC)
        x, y = n / 2 + math.sin(math.radians(a)) * r, n / 2 - math.cos(math.radians(a)) * r
        im.paste(fill, (int(x - size), int(y - size)), t)


def rgb(c):
    return np.array(c, np.float32) / 255


def art_src(name, w=None, h=None):
    """Blender で描いた絵（背景は透明）を読む"""
    im = Image.open(os.path.join(TEX, "src", name + ".png")).convert("RGBA")
    if name != "logo":  # 強い光で白くなった所を金色へ寄せる
        a = np.asarray(im).astype(np.float32)
        y = a[..., :3] @ np.array([0.30, 0.59, 0.11], np.float32)
        g = np.stack([np.interp(y, (0, 60, 130, 200, 255), c) for c in ((0, 92, 186, 244, 255), (0, 54, 126, 202, 238), (0, 14, 40, 104, 176))], -1)
        a[..., :3] = a[..., :3] * 0.35 + g * 0.65
        im = Image.fromarray(a.astype(np.uint8), "RGBA")
    if name == "logo":
        im = im.crop(im.getchannel("A").point(lambda v: 255 if v > 20 else 0).getbbox())
    if w:
        im = im.resize((int(w), int(h or im.height * w / im.width)), Image.Resampling.LANCZOS)
    return im


def tone(im, k, a=1.0):
    """明るさ k 倍、濃さ a 倍"""
    r, g, b, al = im.split()
    f = lambda c: c.point(lambda v: min(255, int(v * k)))
    return Image.merge("RGBA", (f(r), f(g), f(b), al.point(lambda v: int(v * a))))


def fade(im, stops):
    """上から下への濃さの変化をつける。stops = [(縦の位置, 濃さ)]"""
    y = np.interp(np.linspace(0, 1, im.height), [q[0] for q in stops], [q[1] for q in stops])
    al = np.asarray(im.getchannel("A")).astype(np.float32) * y[:, None]
    im = im.copy()
    im.putalpha(Image.fromarray(al.astype(np.uint8)))
    return im


def backdrop(w, h, cx, cy, r, base=(5, 7, 12), glow=(22, 52, 104)):
    """黒から紺へにじむ背景。縞が出ないように、ごく弱い雑音を混ぜる"""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    k = np.exp(-(np.hypot(xx - cx, yy - cy) / r) ** 2)[..., None]
    a = np.array(base, np.float32) + np.array(glow, np.float32) * k + rng.normal(0, 0.7, (h, w, 1))
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")


def over(im, layer, x, y):
    im.paste(layer, (int(x), int(y)), layer)


def drop_shadow(im, layer, x, y, r, k=0.8):
    pad = r * 3
    m = Image.new("L", (layer.width + pad * 2, layer.height + pad * 2), 0)
    m.paste(layer.getchannel("A"), (pad, pad))
    m = m.filter(ImageFilter.GaussianBlur(r)).point(lambda v: int(v * k))
    im.paste((0, 0, 0), (int(x - pad), int(y - pad + r * 0.6)), m)


def spaced(d, xy, text, f, gap, **kw):
    """字間を空けて中央ぞろえで書く"""
    ws = [f.getlength(c) for c in text]
    x = xy[0] - (sum(ws) + gap * (len(text) - 1)) / 2
    for c, w in zip(text, ws):
        d.text((x, xy[1]), c, font=f, anchor="lm", **kw)
        x += w + gap


def down(im, k=2):
    return im.resize((im.width // k, im.height // k), Image.Resampling.LANCZOS)


def hair(n, axis, k=1.0, soft=40):  # ヘアライン。axis の向きに長い筋
    a = rng.random((n, n)).astype(np.float32)
    im = Image.fromarray(a, "F")
    im = im.resize((max(2, n // soft), n) if axis == 0 else (n, max(2, n // soft)), Image.Resampling.BOX).resize((n, n), Image.Resampling.BICUBIC)
    r = np.asarray(im)
    return (r - r.mean()) / (r.std() + 1e-6) * k


def shade(c, n, v):
    return np.clip(rgb(c)[None, None, :] * (1 + v[..., None]), 0, 1)


def bar(w, h, stops):
    return vgrad(w, h, stops)


def button(col, hi, text, tcol=(255, 255, 255)):
    n = 384
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    r = np.hypot(xx - n / 2, yy - n / 2) / (n / 2)
    t = np.clip(1 - r, 0, 1) ** 0.7
    c = rgb(col) * 0.55 + (rgb(hi) - rgb(col) * 0.55) * t[..., None]
    im = Image.fromarray((np.clip(c, 0, 1) * 255).astype(np.uint8), "RGB")
    if text:
        ImageDraw.Draw(im).text((n / 2, n / 2), text, font=font(F_JP, 124), fill=tcol, anchor="mm", stroke_width=9, stroke_fill=tuple(int(v * 0.35) for v in col) if sum(tcol) > 380 else hi)  # 黒い字には明るい縁
    return down(im, 2)


def signbox(w, h, text, bg, fg, f=F_BOLD, s=0.6):
    im = Image.new("RGB", (w * 2, h * 2), bg)
    d = ImageDraw.Draw(im)
    d.rectangle([6, 6, w * 2 - 7, h * 2 - 7], outline=fg, width=4)
    d.text((w, h), text, font=font(f, h * 2 * s), fill=fg, anchor="mm")
    return down(im)


def caption(w, h, text, size):
    """黒い地に白い字だけの札。右どなりに数字の窓が付く"""
    im = Image.new("RGB", (w * 2, h * 2), INK)
    spaced(ImageDraw.Draw(im), (w, h), text, font(F_JP, size * 2), 4, fill=(236, 240, 248))
    return down(im)


# ---------------------------------------------------------------------------
# パチスロ・パチンコで使う道具
# ---------------------------------------------------------------------------
def pic(name, w=None, h=None, crop=True):
    """make_arcade_art.py が描いた絵（背景は透明）を、余白を落として読む"""
    im = Image.open(os.path.join(TEX, "src", name + ".png")).convert("RGBA")
    if crop:
        im = im.crop(im.getchannel("A").point(lambda v: 255 if v > 20 else 0).getbbox())
    if w or h:
        w = w or im.width * h / im.height
        im = im.resize((int(w), int(h or im.height * w / im.width)), Image.Resampling.LANCZOS)
    return im


def bloom(im, layer, x, y, r=30, k=0.9, lo=150):
    """明るい管のにじみを足し込む（加算）。lo より暗い所はにじまない"""
    pad = r * 3
    a = np.asarray(layer).astype(np.float32)
    v = a[..., :3].max(-1, keepdims=True)
    g = a[..., :3] * np.clip((v - lo) / (255 - lo), 0, 1) * (a[..., 3:] / 255)
    g = np.pad(g, ((pad, pad), (pad, pad), (0, 0)))
    g = np.asarray(Image.fromarray(g.astype(np.uint8), "RGB").filter(ImageFilter.GaussianBlur(r))).astype(np.float32) * k
    x, y = int(x) - pad, int(y) - pad
    x0, y0, x1, y1 = max(0, x), max(0, y), min(im.width, x + g.shape[1]), min(im.height, y + g.shape[0])
    if x1 <= x0 or y1 <= y0:
        return
    base = np.asarray(im.crop((x0, y0, x1, y1))).astype(np.float32)
    im.paste(Image.fromarray(np.clip(base + g[y0 - y:y1 - y, x0 - x:x1 - x], 0, 255).astype(np.uint8), "RGB"), (x0, y0))


def rays(im, cx, cy, n, col, r, k=34):
    """後ろから射す光の筋"""
    H, W = im.height, im.width
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    v = (0.5 + 0.5 * np.sin(np.arctan2(yy - cy, xx - cx) * n)) ** 3 * np.clip(np.hypot(xx - cx, yy - cy) / r, 0, 1)
    return Image.fromarray(np.clip(np.asarray(im).astype(np.float32) + (v * k)[..., None] * np.array(col, np.float32), 0, 255).astype(np.uint8), "RGB")


def two_glow(w, h, a, b, base=(5, 6, 11)):
    """2 色の光がにじむ暗い地。a, b = (x, y, 半径, 色)"""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    c = np.array(base, np.float32) + rng.normal(0, 0.7, (h, w, 1))
    for x, y, r, col in (a, b):
        c = c + np.array(col, np.float32) * np.exp(-(np.hypot(xx - x, yy - y) / r) ** 2)[..., None]
    return Image.fromarray(np.clip(c, 0, 255).astype(np.uint8), "RGB")


def label(lines, bg, fg, n=256):
    """銘板"""
    im = Image.new("RGB", (n * 2, n * 2), bg)
    d = ImageDraw.Draw(im)
    d.rectangle([22, 22, n * 2 - 23, n * 2 - 23], outline=fg, width=5)
    y = 60
    for t, s in lines:
        d.text((n, y), t, font=font(F_JP, s), fill=fg, anchor="mt")
        y += int(s * 1.55)
    return down(im)


class Sheet:
    """絵を並べて 1 枚にする。uv[key] に場所を残す"""
    def __init__(self, uv, key, w, h, bg=(0, 0, 0), spec=(0.50, 0.85, 0.5)):
        self.uv, self.key = uv.setdefault(key, {"size": [w, h]}), key
        self.im = Image.new("RGB", (w, h), bg)
        self.h, self.s = np.zeros((h, w), np.float32), np.zeros((h, w, 3), np.float32)
        self.s[...] = spec
        self.used = []

    def put(self, name, im, x, y, inset=0, metal=None):
        box = (x, y, x + im.width, y + im.height)
        assert box[2] <= self.im.width and box[3] <= self.im.height, (name, box)
        for n, b in self.used:
            assert box[0] >= b[2] or box[2] <= b[0] or box[1] >= b[3] or box[3] <= b[1], (name, n, "が重なっている")
        self.used.append((name, box))
        self.im.paste(im, (x, y))
        self.uv[name] = [x + inset, y + inset, im.width - 2 * inset, im.height - 2 * inset]
        if metal is not None:  # 金属の文字や線（少し盛り上げて、つやを変える）
            g = np.asarray(metal.filter(ImageFilter.GaussianBlur(0.8))).astype(np.float32) / 255
            self.h[y:box[3], x:box[2]] += g
            self.s[y:box[3], x:box[2], 0] += g * 0.40
            self.s[y:box[3], x:box[2], 1] -= g * 0.20

    def save(self, name, relief=False):
        write_dds(name + "_d", np.asarray(self.im).astype(np.float32) / 255)
        if relief:
            half = (self.im.width // 2, self.im.height // 2)
            n = normal_from(self.h * 1.6, 0.55)
            sm = lambda a: np.asarray(Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8)).resize(half, Image.Resampling.BOX)).astype(np.float32) / 255
            write_dds(name + "_n", sm(n), normal=True)
            write_dds(name + "_s", sm(self.s))


def metal_sheet(uv, name, serial, note):
    """コインプッシャーの金属・樹脂のタイル（上半分）を切り出し、銘板だけ差し替える"""
    src = json.load(open(os.path.join(TEX, "pusher_uv.json"), encoding="utf-8"))["mtl"]
    uv["mtl"] = {"size": [2048, 1024], **{k: v for k, v in src.items() if k != "size" and v[1] < 1024}}
    for suf in "dns":
        im = Image.open(os.path.join(TEX, "ta_pusher_mtl_%s.dds" % suf)).convert("RGB")
        im = im.crop((0, 0, im.width, im.height // 2))
        if suf == "d":
            for k, t in (("plate_serial", serial), ("plate_note", note)):
                x, y = src[k][:2]
                im.paste(t, (x - 10, y - 10))
        write_dds("%s_%s" % (name, suf), np.asarray(im).astype(np.float32) / 255, normal=suf == "n")
