# -*- coding: utf-8 -*-
# パチンコ NOVA DROP のテクスチャを作る（numpy と Pillow）。立体の絵は make_arcade_art.py が描いた tex/src/*.png を使う
#   py -3.13 make_pachi_textures.py
# 出力: tex/ta_pachi_art_d|n|s.dds … 印刷した絵（側板・操作盤）
#       tex/ta_pachi_board_d.dds   … 盤面の板（後ろから薄く光る透明な板）
#       tex/ta_pachi_glow_d.dds    … 光る面（看板・下の絵・液晶の待機画面・飾りのランプ・札）
#       tex/ta_pachi_mtl_d|n|s.dds … 金属・樹脂（make_pusher_textures.py を先に走らせておく）
#       tex/pachi_uv.json          … アトラスの中の場所。build_pachi.py が UV に使う
# 盤面の並びは tex/pachi_board.json（tests/pachi-export.lua が shared/pachi_board.lua から作る）を読む
import json, math, os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from texkit import *

uv = {}
BLUE, VIOLET, PINK, WHITE = (70, 170, 255), (160, 110, 255), (255, 110, 170), (238, 241, 248)
BD = json.load(open(os.path.join(TEX, "pachi_board.json"), encoding="utf-8"))


def neon(im, draw_fn, col, r=14, k=1.6):
    """ネオン管の線（白い芯と色のにじみ）。draw_fn(d, 色, 太さの倍率) で線を引く"""
    ly = Image.new("RGBA", im.size, (*col, 0))
    d = ImageDraw.Draw(ly)
    draw_fn(d, (*col, 255), 1.0)
    draw_fn(d, (*(int(c + (255 - c) * 0.75) for c in col), 255), 0.45)
    bloom(im, ly, 0, 0, r, k, 60)
    over(im, ly, 0, 0)


def shadowed(im, g, x, y, r=40, k=0.9, lo=150, t=0.95):
    drop_shadow(im, g, x, y, r, 1.0)
    bloom(im, g, x, y, r, k, lo)
    over(im, tone(g, t), x, y)


# ---------------------------------------------------------------------------
# 印刷した絵
# ---------------------------------------------------------------------------
art = Sheet(uv, "art", 2048, 1024 * 2, INK)


# 側板: 左右の面で前後が入れ替わるので、絵は中央に寄せる
def side_art():
    W, H = 800, 1960
    im = two_glow(W, H, (W * .5, H * .30, 620, (18, 36, 104)), (W * .45, H * .80, 640, (64, 18, 92)))
    f = pic("balls", W * 1.06, crop=False)
    over(im, tone(fade(f, [(0, 0), (.14, .5), (.25, .35), (.42, .35), (.60, 1), (1, 1)]), 0.85), -W * .03, H - f.height)
    for name, w, y in (("rings", 520, 330), ("logo_pachi", 500, 1235)):
        g = pic(name, w)
        g = g.resize((g.width, round(g.height * 1123 / 920)), Image.LANCZOS)
        x = (W - g.width) // 2
        shadowed(im, g, x, y, 26)
    return im


art.put("side", side_art(), 0, 0)


# 操作盤の印刷: 0.576 m × 0.231 m。1 mm = 2 px（描くときは 4 px）。奥が上
def deck_art():
    W, H = 1152 * 2, 462 * 2
    im = two_glow(W, H, (W * .22, H * .4, 760, (12, 26, 66)), (W * .80, H * .5, 760, (38, 14, 58)), (13, 14, 18))
    d = ImageDraw.Draw(im)
    for y, c in ((44, BLUE), (H - 44, VIOLET)):
        neon(im, lambda d, q, s: d.line([(60, y), (W - 60, y)], fill=q, width=max(1, int(8 * s))), c, 16)
    X = lambda x: W / 2 + x * 4000
    f = font(F_JP, 52)
    for x, t in ((0.170, "チャンスボタン"), (-0.225, "玉の投入皿")):
        if x > 0:
            spaced(d, (X(x), H - 100), t, f, 4, fill=WHITE)
    return down(im)


art.put("deck", deck_art(), 808, 0)


def nose_art():
    W, H = 1152 * 2, 72 * 2
    im = vgrad(W, H, [(0, (22, 52, 150)), (0.5, (16, 38, 118)), (1, (10, 20, 66))])
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    for y in (22, H - 22):
        d.rectangle([0, y - 3, W, y + 3], fill=255)
    im.paste(SILVER, (0, 0), m)
    return down(im), down(m)


im, g = nose_art()
art.put("nose", im, 808, 470, metal=g)
art.save("ta_pachi_art", relief=True)


# ---------------------------------------------------------------------------
# 盤面の板。絵の範囲は盤面の中心から上下左右 278.67 px（0.209 m）
# ---------------------------------------------------------------------------
HALF = 0.209 / 0.00075


def board():
    N = 3072
    k = N / (2 * HALF)
    P = lambda x, y: ((x - BD["cx"] + HALF) * k, (y - BD["cy"] + HALF) * k)
    c = N / 2
    im = two_glow(N, N, (N * .22, N * .30, 1140, (12, 58, 128)), (N * .80, N * .74, 1200, (76, 24, 118)), (5, 7, 18))
    im = rays(im, c, N * .42, 36, (.5, .7, 1.3), 1500, 26)
    # 星とぼけた玉
    a = np.asarray(im).astype(np.float32)
    n = rng.integers(1, N - 1, (700, 2))
    for x, y in n:
        a[y - 1:y + 1, x - 1:x + 1] += rng.uniform(40, 170)
    im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")
    f = pic("balls", N * .96, crop=False).filter(ImageFilter.GaussianBlur(9))
    over(im, tone(f, 0.38, 0.55), N * .02, -N * .02)
    # 液晶のまわりを回る光の輪（傾いた楕円）
    L = BD["lcd"]
    lc = P(L["x"] + L["w"] / 2, L["y"] + L["h"] / 2)
    for ang, rx, ry, col, w in ((-18, 236, 150, BLUE, 22), (14, 228, 172, VIOLET, 22), (62, 214, 176, PINK, 16)):
        t = np.linspace(0, 2 * math.pi, 240)
        q = math.radians(ang)
        x, y = np.cos(t) * rx * k, np.sin(t) * ry * k
        pts = [(lc[0] + u * math.cos(q) - v * math.sin(q), lc[1] + u * math.sin(q) + v * math.cos(q)) for u, v in zip(x, y)]
        neon(im, lambda d, c, s: d.line(pts, fill=c, width=max(2, int(w * s)), joint="curve"), tuple(int(v * .70) for v in col), 34, 0.8)
    # 案内の矢印（右打ちの道）と、入賞口の札
    d = ImageDraw.Draw(im)
    for i in range(3):
        x, y = P(494, 206 + i * 15)
        s = 5.2 * k
        neon(im, lambda d, c, t: d.line([(x - s, y - s * .6), (x, y + s * .3), (x + s, y - s * .6)], fill=c, width=max(2, int(16 * t)), joint="curve"), PINK, 12, 1.2)
    # 円の外（黒い樹脂の角）
    m = Image.new("L", (N, N), 255)
    r = (BD["wall"] + 3) * k
    ImageDraw.Draw(m).ellipse([c - r, c - r, c + r, c + r], fill=0)
    cor = vgrad(N, N, [(0, (20, 21, 28)), (1, (12, 12, 17))])
    im.paste(cor, (0, 0), m)
    d = ImageDraw.Draw(im)
    # 盤面の縁は少し暗く落とす
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    v = np.clip((np.hypot(xx - c, yy - c) / r - 0.80) / 0.2, 0, 1)
    v = np.where(np.hypot(xx - c, yy - c) > r, 0, v)[..., None]
    im = Image.fromarray((np.asarray(im).astype(np.float32) * (1 - 0.45 * v)).astype(np.uint8), "RGB")
    d = ImageDraw.Draw(im)
    f = font(F_JP, 50)
    for (x, y), t in (((-212, -258), "NOVA DROP"), ((212, -258), "TYPE ND-07"), ((206, 261), "18歳未満禁止")):
        px, py = c + x * k, c + y * k
        spaced(d, (min(max(px, 230), N - 230), py), t, f, 2, fill=(150, 158, 178))
    return im.resize((2048, 2048), Image.LANCZOS)


bs = Sheet(uv, "board", 2048, 2048)
bs.put("board", board(), 0, 0)
bs.save("ta_pachi_board")


# ---------------------------------------------------------------------------
# 光る面
# ---------------------------------------------------------------------------
glow = Sheet(uv, "glow", 2048, 2048)


# 看板 0.540 m × 0.235 m
def marquee():
    W, H = 1200 * 2, 522 * 2
    im = two_glow(W, H, (W * .28, H * .5, 900, (14, 60, 170)), (W * .76, H * .5, 900, (88, 26, 150)), (6, 6, 18))
    im = rays(im, W / 2, H / 2, 24, (.6, .7, 1.3), 900, 34)
    f = pic("balls", W * 1.0, crop=False).filter(ImageFilter.GaussianBlur(5))
    for y in (-700, -2900):
        over(im, tone(f, 0.55, 0.55), 0, y)
    lg = pic("logo_pachi", W * .84)
    x, y = (W - lg.width) / 2, (H - lg.height) / 2
    drop_shadow(im, lg, x, y, 60, 1.0)
    shadowed(im, lg, x, y, 36, 0.8, 170, 1.05)
    return down(im)


glow.put("marquee", marquee(), 0, 0)


# 下の光る絵 0.540 m × 0.400 m
def belly():
    W, H = 1080 * 2, 800 * 2
    im = two_glow(W, H, (W * .28, H * .42, 900, (12, 74, 176)), (W * .74, H * .58, 900, (96, 26, 160)), (5, 6, 16))
    im = rays(im, W / 2, H * .5, 30, (.6, .8, 1.3), 1000, 40)
    f = pic("balls", W * 1.0, crop=False).filter(ImageFilter.GaussianBlur(3))
    over(im, tone(f, 0.75), 0, -300)
    b = pic("rings", W * .74)
    x, y = (W - b.width) / 2, (H - b.height) / 2
    drop_shadow(im, b, x, y, 80, 1.0)
    shadowed(im, b, x, y, 50, 1.0)
    return down(im)


glow.put("belly", belly(), 0, 530)


# 液晶の待機画面（近くの台では、この上に動く画面を貼る）。見える範囲 220 × 126 px
def lcd_idle():
    W, H = 880 * 2, 504 * 2
    im = two_glow(W, H, (W * .3, H * .5, 700, (12, 60, 150)), (W * .72, H * .5, 700, (84, 24, 140)), (4, 5, 14))
    im = rays(im, W / 2, H * .55, 28, (.6, .8, 1.3), 800, 34)
    f = pic("balls", W, crop=False).filter(ImageFilter.GaussianBlur(4))
    over(im, tone(f, 0.6, 0.6), 0, -1200)
    b = pic("rings", W * .50)
    x, y = (W - b.width) / 2, H * .26
    shadowed(im, b, x, y, 40, 1.0)
    lg = pic("logo_pachi", W * .66)
    x, y = (W - lg.width) / 2, H * .07
    drop_shadow(im, lg, x, y, 40, 1.0)
    shadowed(im, lg, x, y, 30, 0.8, 170, 1.05)
    d = ImageDraw.Draw(im)
    spaced(d, (W / 2, H * .925), "座ってハンドルを回すと始まります", font(F_JP, 66), 4, fill=(236, 240, 250), stroke_width=8, stroke_fill=(6, 8, 22))
    return down(im)


glow.put("lcd_idle", lcd_idle(), 0, 1340)

X = 1212


# 飾りのランプ（消えているときの色。光るときはゲームの中で重ねる）
def lens(col, w=160, h=200):
    yy, xx = np.mgrid[0:h * 2, 0:w * 2].astype(np.float32)
    u, v = xx / (w * 2), yy / (h * 2)
    rib = 0.80 + 0.20 * np.cos(u * math.pi * 14)
    t = (np.clip(1 - np.hypot(u - .5, v - .5) * 1.5, 0, 1) ** 1.3 * 0.62 + 0.20) * rib
    c = np.array(col, np.float32) / 255
    a = t[..., None] * c + np.clip(t - .62, 0, 1)[..., None] * 1.2
    return down(Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8), "RGB"))


glow.put("lens_b", lens(BLUE), X, 0, 2)
glow.put("lens_v", lens(VIOLET), X + 166, 0, 2)
glow.put("lens_p", lens(PINK), X + 332, 0, 2)


def crest():
    W, H = 320 * 2, 76 * 2
    im = two_glow(W, H, (W * .3, H / 2, 200, (12, 50, 140)), (W * .7, H / 2, 200, (80, 24, 140)), (4, 5, 14))
    lg = pic("logo_pachi", h=H * .78)
    shadowed(im, lg, (W - lg.width) / 2, (H - lg.height) / 2, 14, 0.6, 170, 1.05)
    return down(im)


glow.put("crest", crest(), X + 498, 0)


def tag(w, h, text, col, size=0.62, bg=INK):
    im = Image.new("RGB", (w * 2, h * 2), bg)
    spaced(ImageDraw.Draw(im), (w, h), text, font(F_JP, h * 2 * size), 4, fill=col)
    return down(im)


for i, (n, t) in enumerate((("t_hits", "大当たり"), ("t_balls", "持ち玉"), ("t_spins", "回転数"))):
    glow.put(n, tag(256, 56, t, (226, 232, 244)), X + i * 262, 210)
glow.put("window", Image.new("RGB", (64, 64), (5, 6, 9)), X + 750, 80, 8)
glow.put("lamp", bar(120, 96, [(0, (120, 170, 255)), (0.5, (236, 244, 255)), (1, (120, 170, 255))]), X + 498, 84, 8)
glow.put("lamp_red", bar(120, 96, [(0, (170, 10, 50)), (0.5, (255, 90, 130)), (1, (170, 10, 50))]), X + 624, 84, 8)
glow.put("led", bar(800, 24, [(0, (190, 208, 236)), (0.5, (250, 250, 255)), (1, (190, 208, 236))]), X, 280, 6)
glow.put("led_pink", bar(800, 24, [(0, (110, 40, 230)), (0.5, (196, 150, 255)), (1, (110, 40, 230))]), X, 308, 6)  # この台の左の縁は紫
glow.put("led_cyan", bar(800, 24, [(0, (0, 130, 230)), (0.5, (140, 226, 255)), (1, (0, 130, 230))]), X, 336, 6)
glow.put("led_rose", bar(800, 24, [(0, (210, 20, 90)), (0.5, (255, 120, 170)), (1, (210, 20, 90))]), X, 364, 6)


# チャンスボタン（丸）
def push():
    n = 512
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    r = np.hypot(xx - n / 2, yy - n / 2) / (n / 2)
    v = 0.26 + 0.50 * np.clip(1 - r, 0, 1) ** 0.7
    im = Image.fromarray((np.clip(v[..., None] * np.array([1.0, .28, .42]), 0, 1) * 255).astype(np.uint8), "RGB")
    d = ImageDraw.Draw(im)
    d.ellipse([n * .08, n * .08, n * .92, n * .92], outline=(236, 130, 160), width=6)
    d.text((n / 2, n / 2 + 4), "PUSH", font=font(F_HEAVY, 132), fill=(255, 255, 255), anchor="mm", stroke_width=6, stroke_fill=(96, 6, 34))
    return down(im)


glow.put("btn_push", push(), X, 400)
glow.put("btn_lend", button((20, 110, 60), (120, 236, 160), "球貸", (255, 255, 255)), X + 270, 400)
glow.put("btn_ret", button((150, 70, 10), (255, 186, 90), "返却", (255, 255, 255)), X + 540, 400)


# 入賞口の札（正面から見える小さな板）
def plate(w, h, text, c0, c1, tc=(255, 255, 255), s=0.62):
    face = F_HEAVY if text.isascii() else F_JP
    im = vgrad(w * 2, h * 2, [(0, c0), (0.5, c1), (1, c0)])
    d = ImageDraw.Draw(im)
    d.rectangle([5, 5, w * 2 - 6, h * 2 - 6], outline=(255, 255, 255), width=4)
    f = font(face, h * 2 * s)
    if f.getlength(text) > w * 2 * .86:
        f = font(face, h * 2 * s * w * 2 * .86 / f.getlength(text))
    d.text((w, h + 2), text, font=f, fill=tc, anchor="mm")
    return down(im)


glow.put("p_heso", plate(192, 144, "START", (150, 10, 60), (236, 40, 110)), X, 664)
glow.put("p_denchu", plate(192, 144, "START", (30, 40, 170), (70, 120, 250)), X + 198, 664)
glow.put("p_general", plate(192, 144, "入賞", (14, 110, 120), (40, 190, 200)), X + 396, 664)
glow.put("p_door", plate(768, 116, "ATTACKER", (150, 40, 6), (250, 140, 30), s=0.72), X, 816)
glow.put("p_attack", plate(768, 64, "大当たり中はここが開きます", (40, 12, 70), (92, 40, 160), s=0.60), X, 940)
glow.save("ta_pachi_glow")

metal_sheet(uv, "ta_pachi_mtl",
            label([("NOVA DROP", 60), ("型式 ND-07", 42), ("AC 24V  50/60Hz", 38), ("製造番号 00707", 40)], (150, 152, 156), (28, 28, 30)),
            label([("ご注意", 68), ("玉は専用のものを", 38), ("お使いください", 38), ("台をたたいたり", 38), ("揺らしたりしないでください", 34), ("18歳未満の利用は禁止", 40)], (214, 216, 220), (26, 27, 30)))
json.dump(uv, open(os.path.join(TEX, "pachi_uv.json"), "w", encoding="utf-8", newline="\n"), indent=1)
print("ok")
