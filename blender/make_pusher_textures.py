# -*- coding: utf-8 -*-
# コインプッシャーのテクスチャを作る（numpy と Pillow）。写真のような絵は make_pusher_art.py が描いた tex/src/*.png を使う
#   py -3.13 make_pusher_textures.py
# 出力: tex/ta_pusher_art_d|n|s.dds   … 印刷した絵（側板・前板・操作盤・奥の壁）
#       tex/ta_pusher_mtl_d|n|s.dds   … 金属・樹脂・塗装と、台の床・押し板の使い込んだ板
#       tex/ta_pusher_glow_d.dds      … 光る面（看板・LED・ボタン・札）
#       tex/ta_pusher_plate_d|n|s.dds … 押し板だけの小さなアトラス（上の 2 つから切り出す）
#       tex/ta_pusher_coin_d|n|s.dds  … コイン（表・裏・縁）
#       tex/ta_pusher_ball_a|b|c_d.dds, ta_pusher_ball_s.dds … 玉（緑・青・紫）
#       tex/ta_pusher_glass_*.dds, ta_pusher_env.dds
#       tex/pusher_uv.json            … アトラスの中の場所。build_pusher.py が UV に使う
# 法線は OpenGL 式（緑が上）。スペキュラーは R = 強さ、G = つや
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

uv = {"art": {"size": [2048, 2048]}, "mtl": {"size": [2048, 2048]}, "glow": {"size": [1024, 1024]}, "coin": {"size": [512, 512]}, "plate": {"size": [1024, 1024]}}


def font(p, s):
    return ImageFont.truetype(p, int(s))


# ---------------------------------------------------------------------------
# 雑音・法線・DDS
# ---------------------------------------------------------------------------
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


# ---------------------------------------------------------------------------
# コイン。表 = 星、裏 = 王冠、縁 = ぎざ。ゲームセンターのトークンの形
# ---------------------------------------------------------------------------
C = 512
cd = np.zeros((C, C, 3), np.float32)
ch = np.zeros((C, C), np.float32)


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


def coin_face(front):
    n = 252 * 4
    im = Image.new("L", (n, n), 60)
    d = ImageDraw.Draw(im)
    c = R = n / 2
    d.ellipse([0, 0, n - 1, n - 1], fill=235)                           # 縁
    d.ellipse([R * .09, R * .09, n - R * .09, n - R * .09], fill=80)      # 地
    d.ellipse([R * .42, R * .42, n - R * .42, n - R * .42], outline=165, width=int(R * .022))
    if front:
        ring_text(im, "ARCADE TOKEN", R * .745, R * .20, -66, 12, 205)
        ring_text(im, "NO CASH VALUE", R * .745, R * .15, 180 + 54, -9, 185, inward=True)
        d.polygon(star((c, c + R * .02), R * .50), fill=225)
        for i in range(5):  # 星の稜線
            p = star((c, c + R * .02), R * .47)
            d.line([(c, c + R * .02), p[i * 2]], fill=250, width=int(R * .02))
            d.line([(c, c + R * .02), p[i * 2 + 1]], fill=165, width=int(R * .02))
    else:
        for i in range(24):
            a = i / 24 * 2 * math.pi
            d.polygon(star((c + math.sin(a) * R * .745, c - math.cos(a) * R * .745), R * .075, rot=a), fill=200)
        P = lambda x, y: (c + x * R, c + y * R)
        d.polygon([P(-.36, .16), P(-.43, -.22), P(-.20, .00), P(0, -.34), P(.20, .00), P(.43, -.22), P(.36, .16)], fill=220)  # 王冠
        d.rectangle([*P(-.36, .20), *P(.36, .30)], fill=235)
        for x, y in ((-.43, -.25), (0, -.38), (.43, -.25)):
            d.ellipse([*P(x - .045, y - .045), *P(x + .045, y + .045)], fill=245)
        for x in (-.2, 0, .2):
            d.ellipse([*P(x - .03, .22), *P(x + .03, .28)], fill=150)
    im = im.filter(ImageFilter.GaussianBlur(3.0))
    return np.asarray(im.resize((252, 252), Image.Resampling.LANCZOS)).astype(np.float32) / 255


# 地の色は濃いめの金。明るい金にすると、ゲームの照明と映り込みで白く飛ぶ
COIN, COIN_RIM = np.array([202, 148, 50], np.float32) / 255, np.array([128, 80, 24], np.float32) / 255


def make_coin():
    for name, front, x in (("front", True, 2), ("back", False, 258)):
        hh = coin_face(front)
        cav = hh - np.asarray(Image.fromarray((hh * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(5))).astype(np.float32) / 255
        v = np.clip(0.80 + cav * 1.5 + (hh - 0.4) * 0.25 + (fbm(252, 252, 5, 4) - 0.5) * 0.25, 0.25, 1.25)
        yy, xx = np.mgrid[0:252, 0:252].astype(np.float32)
        q = np.hypot(xx - 125.5, yy - 125.5) / 126
        v *= 1 - 0.62 * np.clip((q - 0.925) / 0.045, 0, 1)  # 角を暗くする。重なったコインの境目が、離れて見ても分かるように
        cd[2:254, x:x + 252] = np.clip(COIN[None, None] * v[..., None], 0, 1)
        ch[2:254, x:x + 252] = hh
        uv["coin"][name] = [x, 2, 252, 252]
    xx = np.arange(C, dtype=np.float32)
    reed = 0.5 + 0.5 * np.sign(np.sin(xx / C * 2 * math.pi * 64))
    cd[262:310] = (COIN_RIM[None, None] * (0.62 + reed[None, :, None] * 0.45))
    ch[262:310] = reed[None] * 0.5
    uv["coin"]["rim"] = [0, 268, 512, 36]
    cd[320:] = COIN_RIM
    write_dds("ta_pusher_coin_d", cd)
    write_dds("ta_pusher_coin_n", normal_from(ch, 5.0), normal=True)
    write_dds("ta_pusher_coin_s", np.stack([np.clip(0.34 + (ch - 0.4) * 0.35, 0.12, 0.6), np.full((C, C), 0.50, np.float32), np.full((C, C), 0.5, np.float32)], -1))


def rgb(c):
    return np.array(c, np.float32) / 255


make_coin()
if "coin" in sys.argv[2:]:  # 絵の元（make_pusher_art.py）を描く前に、コインだけ要るとき
    sys.exit(0)

# ---------------------------------------------------------------------------
# 絵の部品
# ---------------------------------------------------------------------------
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


# ---------------------------------------------------------------------------
# 絵のアトラス
# ---------------------------------------------------------------------------
ART = Image.new("RGB", (2048, 2048), INK)
ART_H = np.zeros((2048, 2048), np.float32)
ART_S = np.zeros((2048, 2048, 3), np.float32)
ART_S[...] = (0.50, 0.85, 0.5)


# metal: 金属の文字や線のマスク（少し盛り上げて、つやを変える）
def put_art(name, im, x, y, metal=None):
    ART.paste(im, (x, y))
    uv["art"][name] = [x, y, im.width, im.height]
    if metal is not None:
        g = np.asarray(metal.filter(ImageFilter.GaussianBlur(0.8))).astype(np.float32) / 255
        ART_H[y:y + im.height, x:x + im.width] += g
        ART_S[y:y + im.height, x:x + im.width, 0] = 0.50 + g * 0.40
        ART_S[y:y + im.height, x:x + im.width, 1] = 0.85 - g * 0.20


def down(im, k=2):
    return im.resize((im.width // k, im.height // k), Image.Resampling.LANCZOS)


# 側板: 黒から紺の地に、舞い落ちるコインと山。1 m × 2.04 m（奥行 × 高さ）
def side_art():
    W, H = 960, 1960
    im = backdrop(W, H, W * 0.55, H * 0.70, 720)
    r = art_src("rain", W * 1.08)
    over(im, tone(fade(r, [(0, .25), (.35, .55), (.6, 1), (1, 1)]), 0.92), -W * .04, H - r.height)
    lg = art_src("logo", 760)
    drop_shadow(im, lg, 118, 1270, 22)
    over(im, lg, 118, 1270)
    p = art_src("heap_side", 1180)
    over(im, tone(p, 1.05), -110, H - p.height + 40)
    return im


put_art("side", side_art(), 0, 0)


# 前板: 側板から続くコインの山。中央に硬貨の扉が付く
def front_art():
    W, H = 1040, 640
    im = backdrop(W, H, W / 2, H * 0.75, 560)
    p = art_src("heap_wide", 1500)
    over(im, tone(fade(p, [(0, .9), (1, 1)]), 1.0), -230, H - p.height + 60)
    return im


put_art("front", front_art(), 976, 0)


# 奥の壁: 「抽選まで」の札と飛んでいくコインを見やすくするため、絵は暗く、ぼかして端に寄せる
def back_art():
    W = 640
    im = backdrop(W, W, W / 2, W * 0.42, 380, (6, 9, 18), (26, 66, 134))
    r = art_src("burst", 1180).crop((270, 0, 910, 541)).resize((W, W), Image.Resampling.LANCZOS)
    yy, xx = np.mgrid[0:W, 0:W].astype(np.float32)
    q = np.clip((np.hypot(xx - W / 2, yy - W / 2) - 170) / 200, 0, 1) * 0.55
    r.putalpha(Image.fromarray((np.asarray(r.getchannel("A")) * q).astype(np.uint8)))
    over(im, r.filter(ImageFilter.GaussianBlur(2.2)), 0, 0)
    return im


put_art("backwall", back_art(), 976, 656)
put_art("inner", backdrop(384, 640, 384, 260, 420, (6, 9, 18), (18, 44, 92)), 1632, 656)


# 操作盤: つや消しの黒いシートに白の印刷。0.744 m × 0.1415 m
def deck_art():
    W, H = 1040 * 2, 198 * 2
    im = vgrad(W, H, [(0, (21, 22, 25)), (1, (15, 16, 18))])
    d = ImageDraw.Draw(im)
    white = (226, 229, 234)
    cx, cy = W // 2, H // 2
    for i in range(-10, 11):  # つまみの目盛り
        a = math.radians(i * 12)
        r0, r1 = 142, 176 if i % 5 == 0 else 160
        d.line([(cx + math.sin(a) * r0, cy - math.cos(a) * r0), (cx + math.sin(a) * r1, cy - math.cos(a) * r1)], fill=(214, 34, 30) if i == 0 else white, width=7 if i % 5 == 0 else 4)
    f, f2 = font(F_JP, 38), font(F_JP, 29)
    spaced(d, (cx, H - 34), "狙う", f, 8, fill=white)
    for x, t in ((330, "投入"), (W - 330, "精算")):
        spaced(d, (x, H - 40), t, f, 8, fill=white)
    for x in (690, W - 690):
        spaced(d, (x, H - 46), "コイン投入口", f2, 1, fill=white)
        d.polygon([(x - 15, 50), (x + 15, 50), (x, 74)], fill=(214, 34, 30))
    return down(im)


put_art("deck", deck_art(), 976, 1312)


# 操作盤の前の帯: 黒に銀の文字
def deckfront_art():
    W, H = 1040 * 2, 140 * 2
    im = vgrad(W, H, [(0, (20, 21, 24)), (1, (11, 12, 14))])
    m = Image.new("L", (W, H), 0)
    spaced(ImageDraw.Draw(m), (W / 2, H / 2), "COIN PUSHER", font(F_NUM, 104), 34, fill=255)
    im.paste(SILVER, (0, 0), m)
    d = ImageDraw.Draw(im)
    for x0, x1 in ((90, 470), (W - 470, W - 90)):
        d.rectangle([x0, H / 2 - 4, x1, H / 2 + 4], fill=(190, 24, 22))
    return down(im), down(m)


im, g = deckfront_art()
put_art("deckfront", im, 976, 1552, g)


# 押し板の先の帯: 赤い樹脂に細い銀の線
def nose_art():
    W, H = 1040 * 2, 72 * 2
    im = vgrad(W, H, [(0, (176, 20, 18)), (0.5, (150, 14, 14)), (1, (104, 9, 10))])
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    for y in (22, H - 22):
        d.rectangle([0, y - 3, W, y + 3], fill=255)
    im.paste(SILVER, (0, 0), m)
    return down(im), down(m)


im, g = nose_art()
put_art("nose", im, 976, 1708, g)

a = np.asarray(ART).astype(np.float32) / 255
write_dds("ta_pusher_art_d", a)
ART_N = normal_from(ART_H * 1.6, 0.55)
write_dds("ta_pusher_art_n", ART_N, normal=True)
write_dds("ta_pusher_art_s", np.asarray(Image.fromarray((ART_S * 255).astype(np.uint8)).resize((1024, 1024), Image.Resampling.BOX)).astype(np.float32) / 255)

# ---------------------------------------------------------------------------
# 金属・樹脂のアトラス。上半分は 256 四方のタイル 8×4、下半分は台の床と押し板（1024 四方が 2 枚）
# ---------------------------------------------------------------------------
M_D = np.zeros((2048, 2048, 3), np.float32)
M_H = np.zeros((2048, 2048), np.float32)
M_S = np.zeros((2048, 2048, 3), np.float32)
tile_i = 0


def put_mtl(name, col, h, sp, x=None, y=None):
    global tile_i
    n = h.shape[0]
    if x is None:
        x, y = (tile_i % 8) * 256, (tile_i // 8) * 256
        tile_i += 1
    M_D[y:y + n, x:x + n] = col
    M_H[y:y + n, x:x + n] = h
    M_S[y:y + n, x:x + n] = sp
    m = 10 if n == 256 else 4  # 隣の色がにじまないように内側だけを使う
    uv["mtl"][name] = [x + m, y + m, n - 2 * m, n - 2 * m]


def hair(n, axis, k=1.0, soft=40):  # ヘアライン。axis の向きに長い筋
    a = rng.random((n, n)).astype(np.float32)
    im = Image.fromarray(a, "F")
    im = im.resize((max(2, n // soft), n) if axis == 0 else (n, max(2, n // soft)), Image.Resampling.BOX).resize((n, n), Image.Resampling.BICUBIC)
    r = np.asarray(im)
    return (r - r.mean()) / (r.std() + 1e-6) * k


def shade(c, n, v):
    return np.clip(rgb(c)[None, None, :] * (1 + v[..., None]), 0, 1)


N = 256
Z = np.zeros((N, N), np.float32)
h = hair(N, 0, 0.05)
put_mtl("steel", shade((168, 170, 174), N, h + (fbm(N, N, 3, 4) - 0.5) * 0.18), h * 2, (0.75, 0.60, 0.5))
put_mtl("chrome", shade((205, 207, 212), N, (fbm(N, N, 3, 3) - 0.5) * 0.06), Z, (1.0, 0.98, 0.5))
n1 = fbm(N, N, 4, 4)
put_mtl("alu", shade((116, 119, 125), N, hair(N, 0, 0.05) + (n1 - 0.5) * 0.08), hair(N, 0, 0.08), (0.75, 0.60, 0.5))
put_mtl("coat", shade((17, 18, 20), N, (fbm(N, N, 3, 2) - 0.5) * 0.06), Z, (0.50, 0.80, 0.5))      # 黒の焼き付け塗装
put_mtl("graphite", shade((44, 46, 51), N, (fbm(N, N, 3, 2) - 0.5) * 0.06), Z, (0.48, 0.70, 0.5))  # 濃い灰の塗装
put_mtl("red", shade((150, 15, 14), N, (fbm(N, N, 3, 2) - 0.5) * 0.06), Z, (0.55, 0.90, 0.5))
gr = rng.random((N, N)).astype(np.float32)
put_mtl("plastic", shade((24, 23, 26), N, (gr - 0.5) * 0.25), fbm(N, N, 60, 2) * 0.5, (0.30, 0.35, 0.5))
put_mtl("rubber", shade((15, 15, 16), N, (gr - 0.5) * 0.2), fbm(N, N, 40, 2) * 1.2, (0.12, 0.15, 0.5))
put_mtl("dark", shade((5, 5, 6), N, (gr - 0.5) * 0.3), Z, (0.05, 0.1, 0.5))
# 通気口（横の細長い穴）
yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
v = np.clip((np.abs(((yy % 32) - 16)) - 7) / 2.5, 0, 1)
put_mtl("vent", rgb((7, 7, 8)) + (rgb((38, 37, 40)) - rgb((7, 7, 8))) * v[..., None], v * 4, np.stack([v * 0.4 + 0.02, v * 0.4, v * 0 + 0.5], -1))
# スピーカーの網（丸い穴の千鳥）
q = 16.0
r1 = np.hypot((xx % q) - q / 2, (yy % q) - q / 2)
r2 = np.hypot(((xx + q / 2) % q) - q / 2, ((yy + q / 2) % q) - q / 2)
v = np.clip((np.minimum(r1, r2) - 4.0) / 1.5, 0, 1)
put_mtl("mesh", rgb((4, 4, 5)) + (rgb((58, 57, 60)) - rgb((4, 4, 5))) * v[..., None], v * 3, np.stack([v * 0.6 + 0.02, v * 0.5, v * 0 + 0.5], -1))
put_mtl("mirror", shade((120, 126, 138), N, (fbm(N, N, 3, 3) - 0.5) * 0.05), Z, (1.0, 1.0, 0.5))
put_mtl("wood", shade((58, 44, 34), N, hair(N, 0, 0.10) + (n1 - 0.5) * 0.2), hair(N, 0, 0.5), (0.12, 0.15, 0.5))
put_mtl("white", shade((226, 222, 212), N, (gr - 0.5) * 0.03), Z, (0.5, 0.7, 0.5))
put_mtl("brass", shade((176, 136, 66), N, hair(N, 1, 0.06) + (n1 - 0.5) * 0.25), hair(N, 1, 0.2), (0.85, 0.6, 0.5))


# 注意書きの銘板（白地に黒字）
def label_tile(lines, bg, fg):
    im = Image.new("RGB", (N * 2, N * 2), bg)
    d = ImageDraw.Draw(im)
    d.rectangle([22, 22, N * 2 - 23, N * 2 - 23], outline=fg, width=5)
    y = 60
    for t, s in lines:
        d.text((N, y), t, font=font(F_JP, s), fill=fg, anchor="mt")
        y += int(s * 1.55)
    return np.asarray(down(im)).astype(np.float32) / 255


put_mtl("plate_note", label_tile([("ご注意", 68), ("横の溝に落ちたコインは", 38), ("戻りません", 38), ("台を揺らしたり傾けたり", 38), ("しないでください", 38), ("18歳未満の利用は禁止", 40)], (214, 216, 220), (26, 27, 30)), Z, (0.6, 0.6, 0.5))
put_mtl("plate_serial", label_tile([("コインプッシャー", 50), ("型式 CP-01", 42), ("AC 100-240V  50/60Hz", 34), ("製造番号 00777", 40)], (150, 152, 156), (28, 28, 30)), Z, (0.7, 0.5, 0.5))


# 台の床・押し板の上面。濃い色の硬い板で、金色のコインが浮いて見える。前後の擦り傷と、コインが当たる所のくすみ
def plate(n, col, wear):
    s = hair(n, 1, 0.030, 60) + hair(n, 1, 0.020, 14)
    sc = Image.new("F", (n, n), 0)
    d = ImageDraw.Draw(sc)
    for _ in range(520):  # 前後に長い擦り傷
        x, y, L = rng.random() * n, rng.random() * n, 30 + rng.random() ** 2 * 260
        dx = rng.normal(0, 0.05) * L
        d.line([(x, y), (x + dx, y + L)], fill=float(rng.normal(0, 0.16)), width=1)
    arc = Image.new("F", (n, n), 0)
    d = ImageDraw.Draw(arc)
    for _ in range(170):  # コインの縁が残した弧
        x, y, r = rng.random() * n, rng.random() * n, 34
        a0 = rng.random() * 360
        d.arc([x - r, y - r, x + r, y + r], a0, a0 + 20 + rng.random() * 60, fill=float(rng.normal(0, 0.14)), width=1)
    sc, arc = np.asarray(sc), np.asarray(arc)
    blot = fbm(n, n, 3, 5)
    v = s + sc + arc + (blot - 0.5) * wear
    sp = np.stack([np.clip(0.30 + sc - (blot - 0.5) * 0.3, 0.08, 0.6), np.clip(0.55 - (blot - 0.5) * 0.6 + sc, 0.2, 1), np.full((n, n), 0.5, np.float32)], -1)
    return shade(col, n, v), s * 3 + sc * 6 + arc * 5, sp


for name, x, col, wear in (("bed", 0, (20, 27, 54), 0.40), ("pushtop", 1024, (44, 51, 74), 0.32)):
    c, hh, sp = plate(1024, col, wear)
    put_mtl(name, c, hh, sp, x, 1024)
write_dds("ta_pusher_mtl_d", M_D)
half2 = lambda a: np.asarray(Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8)).resize((512, 512), Image.Resampling.BOX)).astype(np.float32) / 255
half = lambda a: np.asarray(Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8)).resize((1024, 1024), Image.Resampling.BOX)).astype(np.float32) / 255
M_N = normal_from(M_H, 0.35)
write_dds("ta_pusher_mtl_n", half(M_N), normal=True)
write_dds("ta_pusher_mtl_s", half(M_S))

# 押し板のアトラス。大きなアトラスを丸ごと抱えないように、使う所だけを切り出す
def cut(arr, box, size):
    x, y, w, h = box
    im = Image.fromarray((np.clip(arr[y:y + h, x:x + w], 0, 1) * 255 + 0.5).astype(np.uint8))
    return np.asarray(im.resize(size, Image.Resampling.LANCZOS)).astype(np.float32) / 255


PL = [np.zeros((1024, 1024, 3), np.float32) for _ in range(3)]
PL[1][...] = (0.5, 0.5, 1.0)
px, py, pw, ph = uv["mtl"]["pushtop"]
for name, sheet, box, x, y, size in (("pushtop", 1, [px, py + ph // 2, pw, ph // 2], 0, 0, (1024, 512)), ("nose", 0, uv["art"]["nose"], 0, 520, (1024, 72)),
                                     ("chrome", 1, uv["mtl"]["chrome"], 0, 600, (236, 236)), ("steel", 1, uv["mtl"]["steel"], 244, 600, (236, 236))):
    for dst, src in zip(PL, ((a, ART_N, ART_S), (M_D, M_N, M_S))[sheet]):
        dst[y:y + size[1], x:x + size[0]] = cut(src, box, size)
    uv["plate"][name] = [x + 2, y + 2, size[0] - 4, size[1] - 4]
write_dds("ta_pusher_plate_d", PL[0])
write_dds("ta_pusher_plate_n", half2(PL[1]), normal=True)
write_dds("ta_pusher_plate_s", half2(PL[2]))

# ---------------------------------------------------------------------------
# 光る面のアトラス
# ---------------------------------------------------------------------------
GL = Image.new("RGB", (1024, 1024), (0, 0, 0))


def put_glow(name, im, x, y, inset=0):
    GL.paste(im, (x, y))
    uv["glow"][name] = [x + inset, y + inset, im.width - 2 * inset, im.height - 2 * inset]


# 看板。0.68 m × 0.228 m
def marquee():
    W, H = 1024 * 2, 440 * 2
    im = backdrop(W, H, W / 2, H * 0.5, 900, (6, 10, 26), (30, 92, 196))
    a = np.asarray(im).astype(np.float32)
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    ang = np.arctan2(yy - H / 2, xx - W / 2)
    ray = (0.5 + 0.5 * np.sin(ang * 26)) ** 3 * np.clip(np.hypot(xx - W / 2, yy - H / 2) / 900, 0, 1)  # 後ろから射す光の筋
    im = Image.fromarray(np.clip(a + (ray * 34)[..., None] * np.array([0.5, 0.8, 1.2]), 0, 255).astype(np.uint8), "RGB")
    b = art_src("burst", W * 1.02)
    over(im, tone(b, 1.05), -W * .01, (H - b.height) / 2)
    lg = art_src("logo", W * 0.80)
    x, y = (W - lg.width) / 2, (H - lg.height) / 2
    drop_shadow(im, lg, x, y, 34, 0.95)
    a = np.asarray(lg).astype(np.float32)  # 後ろから光ると赤が薄くなるので、赤い面だけ深くしておく
    red = np.clip((a[..., 0] - a[..., 1] * 1.6) / 60, 0, 1)[..., None]
    a[..., :3] = a[..., :3] * (1 - red) + a[..., :3] * np.array([0.78, 0.12, 0.10], np.float32) * red
    over(im, Image.fromarray(a.astype(np.uint8), "RGBA"), x, y)
    return down(im)


put_glow("marquee", marquee(), 0, 0)


def bar(w, h, stops):
    return vgrad(w, h, stops)


put_glow("led", bar(1024, 24, [(0, (190, 208, 236)), (0.5, (255, 250, 244)), (1, (190, 208, 236))]), 0, 448, 6)
put_glow("led_red", bar(1024, 24, [(0, (190, 20, 10)), (0.5, (255, 96, 50)), (1, (190, 20, 10))]), 0, 476, 6)


def button(col, hi, text, tcol=(255, 255, 255)):
    n = 384
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    r = np.hypot(xx - n / 2, yy - n / 2) / (n / 2)
    t = np.clip(1 - r, 0, 1) ** 0.7
    c = rgb(col) * 0.55 + (rgb(hi) - rgb(col) * 0.55) * t[..., None]
    im = Image.fromarray((np.clip(c, 0, 1) * 255).astype(np.uint8), "RGB")
    if text:
        ImageDraw.Draw(im).text((n / 2, n / 2), text, font=font(F_JP, 92), fill=tcol, anchor="mm")
    return down(im, 2)


put_glow("btn_in", button((206, 24, 20), (255, 104, 84), "投入"), 0, 512)
put_glow("btn_out", button((196, 202, 214), (255, 255, 255), "精算", (24, 26, 30)), 200, 512)
put_glow("lamp_red", bar(192, 192, [(0, (150, 10, 8)), (0.5, (255, 70, 50)), (1, (150, 10, 8))]), 600, 512, 20)
put_glow("lamp", bar(192, 192, [(0, (120, 170, 255)), (0.5, (236, 244, 255)), (1, (120, 170, 255))]), 400, 512, 20)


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


put_glow("next_l", caption(376, 96, "抽選まで 玉あと", 46), 0, 836)
put_glow("next_r", caption(72, 96, "個", 46), 392, 836)
put_glow("jp_label", signbox(300, 64, "ジャックポット", (10, 11, 14), (255, 74, 58), F_JP, 0.60), 0, 716)
put_glow("neon", bar(1024, 24, [(0, (0, 150, 255)), (0.5, (150, 240, 255)), (1, (0, 150, 255))]), 0, 800, 6)  # 横の壁の光の線
put_glow("window", Image.new("RGB", (64, 64), (8, 5, 6)), 440, 716, 8)
write_dds("ta_pusher_glow_d", np.asarray(GL).astype(np.float32) / 255)

# ---------------------------------------------------------------------------
# 玉。横が経度、縦が緯度。色の地に白い帯が 1 本、両極に星入りの白い丸
# ---------------------------------------------------------------------------
def ball(col):
    H, W = 256 * 2, 512 * 2
    lat = (0.5 - (np.arange(H, dtype=np.float32) + 0.5) / H)[:, None] * math.pi
    lon = ((np.arange(W, dtype=np.float32) + 0.5) / W)[None] * 2 * math.pi
    edge = lambda d, w: np.clip(d / w + 0.5, 0, 1)
    white = edge(math.radians(7) - np.abs(lat), 0.012)                      # 帯
    pole = math.pi / 2 - np.abs(lat)                                        # 極からの角度
    white = np.maximum(white, edge(math.radians(33) - pole, 0.012)) * np.ones_like(lon)
    k = np.abs(((lon / (2 * math.pi) * 5) % 1) - 0.5) * 2                   # 星。角 5 本
    r0, r1 = math.radians(24), math.radians(10.5)
    a = (1 - k) * math.pi / 5
    rad = r0 * r1 * math.sin(math.pi / 5) / (r1 * np.sin(math.pi / 5 - a) + r0 * np.sin(a))
    white *= 1 - edge(rad - pole, 0.02)
    c = rgb(col) + (np.array([0.80, 0.80, 0.78], np.float32) - rgb(col)) * white[..., None]
    im = Image.fromarray((np.clip(c, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB")
    return np.asarray(down(im)).astype(np.float32) / 255


for n, col in (("a", (10, 132, 46)), ("b", (20, 66, 196)), ("c", (120, 22, 168))):
    write_dds("ta_pusher_ball_%s_d" % n, ball(col))
write_dds("ta_pusher_ball_s", np.ones((16, 16, 3), np.float32) * np.array([0.55, 0.92, 0.5], np.float32))

# ---------------------------------------------------------------------------
# ガラスと映り込み
# ---------------------------------------------------------------------------
write_dds("ta_pusher_glass_d", np.ones((16, 16, 4), np.float32) * np.array([0.80, 0.90, 0.95, 0.10], np.float32), fmt="DXT5")
write_dds("ta_pusher_flat_n", np.ones((16, 16, 3), np.float32) * np.array([0.5, 0.5, 1.0], np.float32), normal=True)
write_dds("ta_pusher_glass_s", np.ones((16, 16, 3), np.float32) * np.array([1.0, 1.0, 0.5], np.float32))
E = 256
yy, xx = np.mgrid[0:E, 0:E].astype(np.float32) / E
env = np.zeros((E, E, 3), np.float32)
env += np.interp(yy, [0, 0.35, 0.5, 0.62, 1], [0.34, 0.22, 0.10, 0.05, 0.16])[..., None] * np.array([1.0, 0.92, 0.84])
for cx, cy, w, h2, k in ((0.25, 0.20, 0.10, 0.05, 0.9), (0.72, 0.26, 0.13, 0.045, 0.8), (0.5, 0.10, 0.16, 0.03, 0.9), (0.10, 0.55, 0.02, 0.10, 0.35), (0.88, 0.58, 0.02, 0.12, 0.35), (0.48, 0.52, 0.05, 0.02, 0.3)):
    m = np.clip(1.2 - np.maximum(np.abs(xx - cx) / w, np.abs(yy - cy) / h2) , 0, 0.35) / 0.35
    env += (m * k)[..., None] * np.array([1.0, 0.95, 0.86])
env = np.asarray(Image.fromarray((np.clip(env, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(3))).astype(np.float32) / 255
write_dds("ta_pusher_env", env)

json.dump(uv, open(os.path.join(TEX, "pusher_uv.json"), "w", encoding="utf-8", newline="\n"), ensure_ascii=False, indent=1)
print("ok")
