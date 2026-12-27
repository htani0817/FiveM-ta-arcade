# -*- coding: utf-8 -*-
# パチスロ NEON SEVENS のテクスチャを作る（numpy と Pillow）。立体の絵は make_arcade_art.py が描いた tex/src/*.png を使う
#   py -3.13 make_slot_textures.py
# 出力: tex/ta_slot_art_d|n|s.dds … 印刷した絵（側板・操作盤）
#       tex/ta_slot_glow_d.dds    … 光る面（看板・配当表・下の絵・告知ランプ・ボタン・札）
#       tex/ta_slot_reel_d.dds    … リールの帯（図柄 7 種）
#       tex/ta_slot_mtl_d|n|s.dds … 金属・樹脂（make_pusher_textures.py を先に走らせておく）
#       tex/slot_uv.json          … アトラスの中の場所。build_slot.py が UV に使う
import json, os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from texkit import *

uv = {}
PINK, CYAN, WHITE = (255, 96, 150), (110, 205, 255), (238, 241, 248)


# ---------------------------------------------------------------------------
# 印刷した絵
# ---------------------------------------------------------------------------
art = Sheet(uv, "art", 2048, 2048, INK)


def neon_line(im, pts, col, w=5, r=14):
    """ネオン管の線（白い芯と色のにじみ）"""
    ly = Image.new("RGBA", im.size, (*col, 0))
    d = ImageDraw.Draw(ly)
    d.line(pts, fill=(*col, 255), width=w, joint="curve")
    d.line(pts, fill=(*(int(c + (255 - c) * 0.75) for c in col), 255), width=max(1, w // 2), joint="curve")
    bloom(im, ly, 0, 0, r, 1.6, 60)
    over(im, ly, 0, 0)


# 側板: 0.715 m × 1.75 m（奥行 × 高さ）。左右の面で前後が入れ替わるので、絵は中央に寄せる
def side_art():
    W, H = 800, 1960
    im = two_glow(W, H, (W * .5, H * .30, 620, (74, 10, 40)), (W * .45, H * .80, 640, (12, 40, 96)))
    f = pic("fall", W * 1.06, crop=False)
    over(im, tone(fade(f, [(0, 0), (.14, .45), (.25, .35), (.42, .35), (.60, 1), (1, 1)]), 0.80), -W * .03, H - f.height)
    # 横は 920 px/m、縦は 1123 px/m（cabinet.side_panels）。絵は縦に伸ばして置き、板の上で元の形に戻す
    for name, w, y in (("big7", 400, 330), ("logo_slot", 440, 1235)):
        g = pic(name, w)
        g = g.resize((g.width, round(g.height * 1123 / 920)), Image.LANCZOS)
        x = (W - g.width) // 2
        drop_shadow(im, g, x, y, 24, 1.0)
        bloom(im, g, x, y, 36, 0.9)
        over(im, g, x, y)
    return im


art.put("side", side_art(), 0, 0)


# 操作盤の印刷: 0.576 m × 0.231 m。1 mm = 2 px（描くときは 4 px）。奥が上
def deck_art():
    W, H = 1152 * 2, 462 * 2
    im = two_glow(W, H, (W * .22, H * .4, 760, (40, 8, 26)), (W * .80, H * .5, 760, (8, 24, 54)), (13, 14, 18))
    g = Image.new("L", (W, H), 0)
    d, dg = ImageDraw.Draw(im), ImageDraw.Draw(g)
    X = lambda x: W / 2 + x * 4000
    neon_line(im, [(60, 44), (W - 60, 44)], PINK, 8, 16)
    neon_line(im, [(60, H - 44), (W - 60, H - 44)], CYAN, 8, 16)
    f = font(F_JP, 58)
    for x, t in ((-0.225, "スタート"), (0.0, "ストップ"), (0.225, "3枚賭け")):
        for dr, c in ((d, WHITE), (dg, 255)):
            spaced(dr, (X(x), H - 112), t, f, 6, fill=c)
    for x0, x1 in ((-0.150, -0.040), (0.040, 0.150)):  # 停止ボタンの範囲を示す線
        for dr, c in ((d, WHITE), (dg, 255)):
            dr.line([(X(x0), H - 112), (X(x1), H - 112)], fill=c, width=5)
            x = x0 if x0 < 0 else x1
            dr.line([(X(x), H - 112), (X(x), H - 142)], fill=c, width=5)
    return down(im), down(g)


im, _ = deck_art()  # 印刷なので盛り上げない
art.put("deck", im, 808, 0)


# 操作盤の前の帯
def nose_art():
    W, H = 1152 * 2, 72 * 2
    im = vgrad(W, H, [(0, (150, 14, 44)), (0.5, (118, 8, 32)), (1, (70, 4, 20))])
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    for y in (22, H - 22):
        d.rectangle([0, y - 3, W, y + 3], fill=255)
    im.paste(SILVER, (0, 0), m)
    return down(im), down(m)


im, g = nose_art()
art.put("nose", im, 808, 470, metal=g)
art.save("ta_slot_art", relief=True)


# ---------------------------------------------------------------------------
# 光る面
# ---------------------------------------------------------------------------
glow = Sheet(uv, "glow", 2048, 2048)


# 看板 0.540 m × 0.235 m
def marquee():
    W, H = 1200 * 2, 522 * 2
    im = two_glow(W, H, (W * .28, H * .5, 900, (120, 14, 58)), (W * .76, H * .5, 900, (14, 60, 150)), (8, 6, 16))
    im = rays(im, W / 2, H / 2, 24, (1.1, .6, 1.0), 900, 30)
    f = pic("fall", W * 1.0, crop=False)
    for y, x in ((-1700, 0), (-3300, 0)):
        over(im, tone(f.filter(ImageFilter.GaussianBlur(5)), 0.55, 0.55), x, y)
    lg = pic("logo_slot", W * .84)
    x, y = (W - lg.width) / 2, (H - lg.height) / 2
    drop_shadow(im, lg, x, y, 60, 1.0)
    drop_shadow(im, lg, x, y, 26, 1.0)
    bloom(im, lg, x, y, 44, 0.8, 170)
    over(im, tone(lg, 0.92), x, y)
    return down(im)


glow.put("marquee", marquee(), 0, 0)


def sym(name, h, k=0.9):
    return tone(pic("sym_" + name, h=h), k)


# 配当表 0.520 m × 0.150 m
def paytable():
    W, H = 1200 * 2, 346 * 2
    im = two_glow(W, H, (W * .2, H * .5, 760, (54, 8, 30)), (W * .78, H * .5, 860, (10, 32, 76)), (7, 7, 12))
    d = ImageDraw.Draw(im)
    big, jp, num = font(F_HEAVY, 96), font(F_JP, 58), font(F_NUM, 120)
    for y, s, t, c, sub in ((178, "r7", "BIG BONUS", (255, 92, 84), "7 が 3 つ"), (514, "dm", "REG BONUS", (120, 205, 255), "ダイヤが 3 つ")):
        o = sym(s, 176 if s == "r7" else 132)
        for i in range(3):
            x = 60 + i * (150 if s == "r7" else 172) + (26 if s == "r7" else 0)
            drop_shadow(im, o, x, y - o.height / 2, 12, 0.8)
            over(im, o, x, y - o.height / 2)
        d.text((640, y - 34), t, font=big, fill=c, anchor="lm")
        d.text((644, y + 62), sub, font=jp, fill=(206, 212, 224), anchor="lm")
    d.line([(1296, 60), (1296, H - 60)], fill=(120, 126, 142), width=4)
    d.line([(1350, H / 2), (W - 60, H / 2)], fill=(70, 74, 88), width=3)
    d.line([(1830, 60), (1830, H - 60)], fill=(70, 74, 88), width=3)
    for i, (s, t, n) in enumerate((("bl", "ベル", "8"), ("sk", "スイカ", "6"), ("ch", "チェリー", "2"), ("rp", "リプレイ", None))):
        x, y = 1350 + (i % 2) * 520, 178 + (i // 2) * 336
        o = sym(s, 150 if s != "rp" else 96)
        cx = x + 116
        drop_shadow(im, o, cx - o.width / 2, y - o.height / 2, 12, 0.8)
        over(im, o, cx - o.width / 2, y - o.height / 2)
        d.text((x + 250, y - 62), t, font=font(F_JP, 50), fill=(206, 212, 224), anchor="lm")
        if n:
            d.text((x + 250, y + 34), n, font=num, fill=(255, 236, 170), anchor="lm")
            d.text((x + 250 + num.getlength(n) + 14, y + 50), "枚", font=jp, fill=(255, 236, 170), anchor="lm")
        else:
            d.text((x + 250, y + 34), "もう1回", font=font(F_JP, 58), fill=(255, 236, 170), anchor="lm")
    return down(im)


glow.put("paytable", paytable(), 0, 530)


# 下の光る絵 0.540 m × 0.400 m
def belly():
    W, H = 1080 * 2, 800 * 2
    im = two_glow(W, H, (W * .30, H * .45, 900, (140, 14, 62)), (W * .74, H * .55, 900, (14, 62, 156)), (7, 6, 14))
    im = rays(im, W / 2, H * .47, 30, (1.2, .6, 1.1), 1000, 36)
    f = pic("fall", W * 1.0, crop=False)
    over(im, tone(f.filter(ImageFilter.GaussianBlur(4)), 0.72), 0, -2320)
    b = pic("big7", h=H * .90)
    x, y = (W - b.width) / 2, (H - b.height) / 2
    drop_shadow(im, b, x, y, 70, 1.0)
    drop_shadow(im, b, x, y, 30, 1.0)
    bloom(im, b, x, y, 60, 1.0)
    over(im, tone(b, 0.95), x, y)
    return down(im)


glow.put("belly", belly(), 0, 886)


# 告知ランプ 0.112 m × 0.092 m。消えている絵は台に、点いている絵は別のモデル（当たったら出す）に貼る
def bonus(on):
    W, H = 392 * 2, 322 * 2
    if on:
        im = two_glow(W, H, (W * .5, H * .42, 420, (150, 14, 60)), (W * .5, H * .9, 380, (14, 50, 130)), (34, 4, 22))
        im = rays(im, W / 2, H * .45, 16, (1.2, .7, .8), 260, 46)
    else:
        im = two_glow(W, H, (W * .5, H * .42, 420, (16, 4, 9)), (W * .5, H * .9, 380, (3, 8, 15)), (5, 5, 7))
    b = pic("big7", h=H * .74)
    x, y = (W - b.width) / 2, 14
    if on:
        bloom(im, b, x, y, 40, 0.9)
        over(im, tone(b, 1.12), x, y)
    else:  # 消えた管: 色を抜いて暗く
        a = np.asarray(b).astype(np.float32)
        a[..., :3] = a[..., :3] * 0.12 + a[..., :3].mean(-1, keepdims=True) * 0.05
        over(im, Image.fromarray(a.astype(np.uint8), "RGBA"), x, y)
    d = ImageDraw.Draw(im)
    f = font(F_HEAVY, 108)
    if on:
        ly = Image.new("RGBA", (W, H), (255, 214, 120, 0))
        spaced(ImageDraw.Draw(ly), (W / 2, H - 84), "BONUS", f, 10, fill=(255, 224, 140, 255))
        spaced(d, (W / 2, H - 84), "BONUS", f, 10, fill=(70, 6, 50), stroke_width=9, stroke_fill=(70, 6, 50))
        over(im, ly, 0, 0)
    else:
        spaced(d, (W / 2, H - 84), "BONUS", f, 10, fill=(40, 38, 40))
    return down(im)


X = 1212
glow.put("bonus_off", bonus(False), X, 0)
glow.put("bonus_on", bonus(True), X + 400, 0)


# ボタン。止められるとき・押した後の色はゲームの中で重ねるので、地は暗めの乳白
def stop_btn():
    n = 384
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    r = np.hypot(xx - n / 2, yy - n / 2) / (n / 2)
    v = 0.30 + 0.34 * np.clip(1 - r, 0, 1) ** 0.7
    im = Image.fromarray((np.clip(v[..., None] * np.array([1.0, .30, .34]), 0, 1) * 255).astype(np.uint8), "RGB")
    d = ImageDraw.Draw(im)
    d.ellipse([n * .10, n * .10, n * .90, n * .90], outline=(214, 96, 104), width=5)
    return down(im)


def square_btn(w, h, text, col, hi):
    yy, xx = np.mgrid[0:h * 2, 0:w * 2].astype(np.float32)
    t = np.clip(1 - np.maximum(abs(xx / w - 1), abs(yy / h - 1)), 0, 1) ** 0.6
    im = Image.fromarray((np.clip(rgb(col) * .6 + (rgb(hi) - rgb(col) * .6) * t[..., None], 0, 1) * 255).astype(np.uint8), "RGB")
    d = ImageDraw.Draw(im)
    for i, s in enumerate(text):
        d.text((w, h + (i - (len(text) - 1) / 2) * h * .72), s, font=font(F_HEAVY, h * .60), fill=(255, 255, 255), anchor="mm")
    return down(im)


glow.put("btn_stop", stop_btn(), X, 330)
glow.put("btn_bet", square_btn(256, 192, ("MAX", "BET"), (196, 96, 10), (255, 176, 60)), X + 200, 330)
glow.put("lamp", bar(120, 192, [(0, (120, 170, 255)), (0.5, (236, 244, 255)), (1, (120, 170, 255))]), X + 464, 330, 16)
glow.put("lamp_red", bar(120, 192, [(0, (170, 10, 50)), (0.5, (255, 90, 130)), (1, (170, 10, 50))]), X + 592, 330, 16)
glow.put("window", Image.new("RGB", (64, 64), (8, 5, 6)), X + 720, 330, 8)
glow.put("led", bar(800, 24, [(0, (190, 208, 236)), (0.5, (255, 250, 244)), (1, (190, 208, 236))]), X, 530, 6)
glow.put("led_pink", bar(800, 24, [(0, (210, 20, 90)), (0.5, (255, 120, 170)), (1, (210, 20, 90))]), X, 558, 6)
glow.put("led_cyan", bar(800, 24, [(0, (0, 130, 230)), (0.5, (140, 226, 255)), (1, (0, 130, 230))]), X, 586, 6)


# 数字の窓の札
def tag(w, h, text, col, size=0.62):
    im = Image.new("RGB", (w * 2, h * 2), INK)
    spaced(ImageDraw.Draw(im), (w, h), text, font(F_JP, h * 2 * size), 4, fill=col)
    return down(im)


for i, (n, t) in enumerate((("t_credit", "クレジット"), ("t_win", "獲得枚数"), ("t_pay", "払い出し"))):
    glow.put(n, tag(256, 56, t, (226, 232, 244)), X + (i % 3) * 262, 620)
glow.put("t_coin", tag(256, 56, "メダル投入口", (226, 232, 244), 0.56), X, 684)
glow.put("btn_out", button((196, 202, 214), (255, 255, 255), "精算", (24, 26, 30)), X + 80, 748)


# 有効ラインの印（窓の左右）。上から 右下がり・上段・中段・下段・右上がり
def lines():
    W, H = 72 * 2, 570 * 2
    im = Image.new("RGB", (W, H), (9, 9, 12))
    d = ImageDraw.Draw(im)
    cell = H / 190  # 窓の高さ 190 mm
    for i, (z, c) in enumerate(((0.012, PINK), (0.035, CYAN), (0.095, (255, 214, 120)), (0.155, CYAN), (0.178, PINK))):
        y = z * 1000 * cell
        r = 44
        d.ellipse([W / 2 - r, y - r, W / 2 + r, y + r], fill=tuple(int(v * .22) for v in c), outline=c, width=7)
        d.text((W / 2, y + 2), str((4, 2, 1, 3, 5)[i]), font=font(F_HEAVY, 54), fill=WHITE, anchor="mm")
    return down(im)


glow.put("lines", lines(), X, 748)
# リールの奥が見える所（黒）
glow.save("ta_slot_glow")


# ---------------------------------------------------------------------------
# リールの帯。1 コマ 0.122 m × 0.060 m
# ---------------------------------------------------------------------------
reel = Sheet(uv, "reel", 1024, 1024, (206, 202, 192))


def cell(name):
    W, H = 1024, 504
    im = vgrad(W, H, [(0, (212, 208, 198)), (0.5, (222, 219, 210)), (1, (212, 208, 198))])
    if name == "r7":  # 7 の後ろだけ薄く色を敷いて、遠くからも見分けられるようにする
        im = vgrad(W, H, [(0, (226, 196, 188)), (0.5, (236, 216, 208)), (1, (226, 196, 188))])
    o = pic("sym_" + name)
    k = min(W * .90 / o.width, H * (.94 if name in ("r7",) else .86) / o.height)
    o = o.resize((int(o.width * k), int(o.height * k)), Image.Resampling.LANCZOS)
    x, y = (W - o.width) / 2, (H - o.height) / 2
    drop_shadow(im, o, x + 6, y + 4, 12, 0.45)
    over(im, tone(o, 0.96), x, y)
    d = ImageDraw.Draw(im)
    for x in (10, W - 14):
        d.rectangle([x, 0, x + 4, H], fill=(150, 146, 138))
    return down(im)


for i, n in enumerate(("r7", "br", "bl", "sk", "ch", "rp", "dm")):
    reel.put(n, cell(n), (i % 2) * 512, (i // 2) * 256 + 2)
reel.put("rim", Image.new("RGB", (500, 240), (24, 24, 27)), 518, 776)
reel.save("ta_slot_reel")

metal_sheet(uv, "ta_slot_mtl",
            label([("NEON SEVENS", 58), ("型式 NS-07", 42), ("AC 100V  50/60Hz", 38), ("製造番号 00777", 40)], (150, 152, 156), (28, 28, 30)),
            label([("ご注意", 68), ("メダルは専用のものを", 38), ("お使いください", 38), ("台をたたいたり", 38), ("揺らしたりしないでください", 34), ("18歳未満の利用は禁止", 40)], (214, 216, 220), (26, 27, 30)))
json.dump(uv, open(os.path.join(TEX, "slot_uv.json"), "w", encoding="utf-8", newline="\n"), indent=1)
print("ok")
