# -*- coding: utf-8 -*-
# クレーンゲーム NEON CLAW のテクスチャを作る（numpy と Pillow）。立体の絵は make_arcade_art.py が描いた tex/src/*.png を使う
#   py -3.13 make_crane_textures.py
# 出力: tex/ta_crane_art_d|n|s.dds … 印刷した絵（側板の下・看板の横・操作盤）
#       tex/ta_crane_glow_d.dds    … 光る面（看板・奥の壁・下の絵・床・ボタン・札）
#       tex/ta_crane_mtl_d|n|s.dds … 金属・樹脂（make_pusher_textures.py を先に走らせておく）
#       tex/ta_crane_shell_d|s.dds … カプセルの殻（透ける。色 5 つと透明）
#       tex/ta_crane_fill_d.dds    … カプセルの縁と中身（箱・札束）
#       tex/crane_uv.json          … アトラスの中の場所。build_crane.py が UV に使う
import json, os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from texkit import *

uv = {}
PINK, CYAN, AMBER, WHITE = (255, 96, 150), (110, 205, 255), (255, 190, 90), (238, 241, 248)


def neon(im, draw_fn, col, r=14, k=1.6):
    """ネオン管の線（白い芯と色のにじみ）。draw_fn(d, 色, 太さの倍率) が線を描く"""
    ly = Image.new("RGBA", im.size, (*col, 0))
    d = ImageDraw.Draw(ly)
    draw_fn(d, (*col, 255), 1.0)
    draw_fn(d, (*(int(c + (255 - c) * 0.75) for c in col), 255), 0.45)
    bloom(im, ly, 0, 0, r, k, 60)
    over(im, ly, 0, 0)


def shadowed(im, g, x, y, r=30, k=0.9, lo=150, t=0.95):
    drop_shadow(im, g, x, y, 22, 1.0)
    bloom(im, g, x, y, r, k, lo)
    over(im, tone(g, t), x, y)


# ---------------------------------------------------------------------------
# 印刷した絵
# ---------------------------------------------------------------------------
art = Sheet(uv, "art", 2048, 2048, INK)


# 側板の下: 1.030 m × 0.880 m（奥行 × 高さ）。左右の板で前後が入れ替わるので、大事な絵は中央に寄せる
def side_art():
    W, H = 1400, 1196
    im = two_glow(W, H, (W * .16, H * .55, 620, (90, 8, 46)), (W * .84, H * .50, 640, (8, 52, 112)))
    im = rays(im, W * .5, H * .40, 15, (60, 70, 120), 700, 0.5)
    c = pic("caps", crop=False)
    c = c.resize((1240, 1240), Image.LANCZOS)
    a = np.asarray(c.getchannel("A")).astype(np.float32)
    xx = np.linspace(0, 1, 1240)[None]
    a *= np.interp(xx, [0, .10, .90, 1], [0, 1, 1, 0])  # 左右の端は地へ溶かす
    c.putalpha(Image.fromarray(a.astype(np.uint8)))
    over(im, tone(c, 1.0), 80, -10)
    for q, col in ((26, PINK), (44, CYAN)):
        neon(im, lambda d, cc, k: d.line([(0, H - q), (W, H - q)], fill=cc, width=max(1, int(6 * k))), col, 10, 0.8)
    return im


art.put("side", side_art(), 0, 0)


# 看板の横: 0.700 m × 0.236 m
def header_side():
    W, H = 1200, 404
    im = two_glow(W, H, (W * .25, H * .5, 420, (10, 60, 130)), (W * .75, H * .5, 420, (120, 10, 60)))
    g = pic("logo_crane", 1040)
    shadowed(im, g, (W - g.width) // 2, (H - g.height) // 2)
    return im


art.put("header_side", header_side(), 0, 1206)


# 操作盤の印刷: 0.800 m × 0.215 m。奥が上。中央の左にレバー、右にボタン
def deck_art():
    W, H = 1600, 430
    im = two_glow(W, H, (W * .22, H * .5, 420, (8, 44, 92)), (W * .78, H * .5, 420, (92, 10, 44)), (8, 9, 14))
    d = ImageDraw.Draw(im)
    f, s = font(F_JP, 27), font(F_JP, 23)
    px = lambda x: int((x + .400) * 2000)
    # レバーの座（十字の矢印）
    cx, cy = px(-0.200), H - 200
    for ax, ay, t in ((0, -1, "奥"), (0, 1, "手前"), (-1, 0, "左"), (1, 0, "右")):
        x, y = cx + ax * 128, cy + ay * 128
        p = (-ay, ax)
        d.polygon([(x + ax * 24, y + ay * 24), (x + p[0] * 22, y + p[1] * 22), (x - p[0] * 22, y - p[1] * 22)], fill=CYAN)
        tx, ty = (x + 58, y) if ax == 0 else (x + ax * 54, y)
        d.text((tx, ty), t, font=s, fill=(196, 206, 224), anchor="mm")
    # ボタンの座
    cx = px(0.200)
    neon(im, lambda dd, cc, k: dd.ellipse([cx - 124, cy - 124, cx + 124, cy + 124], outline=cc, width=max(2, int(7 * k))), PINK, 14, 1.0)
    d = ImageDraw.Draw(im)
    d.text((cx, cy + 162), "アームを下ろす", font=f, fill=WHITE, anchor="mm")
    # 遊び方
    x0, x1 = px(-0.082), px(0.082)
    d.rounded_rectangle([x0, 186, x1, H - 22], 14, fill=(14, 16, 24), outline=(96, 104, 124), width=2)
    for i, (n, t) in enumerate((("1", "レバーで動かす"), ("2", "正面と横から狙う"), ("3", "ボタンで下ろす"), ("4", "穴に落ちたら獲得"))):
        y = 220 + i * 51
        d.ellipse([x0 + 18, y - 18, x0 + 54, y + 18], fill=(PINK if i % 2 else CYAN))
        d.text((x0 + 36, y - 1), n, font=font(F_HEAVY, 24), fill=(12, 14, 20), anchor="mm")
        d.text((x0 + 68, y), t, font=s, fill=WHITE, anchor="lm")
    return im


art.put("deck", deck_art(), 0, 1616)


def nose_art():
    W, H = 1600 // 2, 60
    im = bar(W, H, [(0, (22, 24, 32)), (0.5, (12, 13, 18)), (1, (6, 7, 10))])
    g = Image.new("L", (W * 2, H * 2), 0)
    spaced(ImageDraw.Draw(g), (W, H), "CAPSULE CATCHER", font(F_BOLD, 46), 22, fill=230)
    g = down(g)
    im.paste((186, 190, 200), (0, 0), g)
    return im, g


im, g = nose_art()
art.put("nose", im, 1210, 1206, metal=g)
art.save("ta_crane_art", relief=True)

# ---------------------------------------------------------------------------
# 光る面
# ---------------------------------------------------------------------------
glow = Sheet(uv, "glow", 2048, 2048)


# 看板: 0.790 m × 0.240 m
def marquee():
    W, H = 1680, 510
    im = two_glow(W, H, (W * .22, H * .5, 560, (6, 60, 150)), (W * .78, H * .5, 560, (150, 8, 66)), (6, 6, 14))
    im = rays(im, W * .5, H * .5, 26, (90, 100, 170), 900, 0.55)
    g = pic("logo_crane", 1500)
    y = (H - g.height) // 2 - 8
    shadowed(im, g, (W - g.width) // 2, y, 40, 1.2)
    for q, col in ((22, CYAN), (H - 22, PINK)):
        neon(im, lambda d, cc, k: d.line([(60, q), (W - 60, q)], fill=cc, width=max(2, int(9 * k))), col, 16, 1.2)
    return im


glow.put("marquee", marquee(), 0, 0)


# 奥の壁: 0.786 m × 0.780 m。手前にカプセルと爪が来るので、暗めで細かくしない
def back_wall():
    W, H = 1010, 1002
    im = two_glow(W, H, (W * .25, H * .30, 480, (10, 60, 140)), (W * .75, H * .34, 480, (130, 10, 70)), (9, 9, 22))
    im = rays(im, W * .5, H * .42, 18, (80, 90, 160), 700, 0.45)
    for r, col, w in ((330, CYAN, 9), (366, PINK, 6)):
        neon(im, lambda d, cc, k: d.ellipse([W / 2 - r, H * .42 - r, W / 2 + r, H * .42 + r], outline=cc, width=max(2, int(w * k))), col, 18, 1.1)
    g = pic("logo_crane", 900)
    shadowed(im, g, (W - g.width) // 2, int(H * .42 - g.height / 2), 26, 0.8, t=0.8)
    a = np.asarray(im).astype(np.float32) * np.interp(np.linspace(0, 1, H), [0, .12, .75, 1], [.55, 1, 1, .7])[:, None, None]
    return Image.fromarray(a.astype(np.uint8), "RGB")


glow.put("back", back_wall(), 0, 520)


# 下の光る絵: 0.480 m × 0.560 m
def belly():
    W, H = 860, 1004
    im = two_glow(W, H, (W * .2, H * .3, 520, (10, 56, 130)), (W * .85, H * .6, 560, (120, 8, 60)), (6, 7, 14))
    im = rays(im, W * .5, H * .30, 22, (90, 100, 170), 700, 0.5)
    c = pic("caps", crop=False).resize((1000, 1000), Image.LANCZOS)
    over(im, tone(c, 1.05), -70, 4)
    return im


glow.put("belly", belly(), 1020, 520)


def light_floor():
    """カプセルの下で白く光る床。端ほど少し暗い"""
    W, H = 480, 448
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    k = np.clip(1.1 - 0.35 * np.hypot((xx - W / 2) / W * 2, (yy - H / 2) / H * 2), 0, 1)[..., None]
    a = np.array((150, 158, 184), np.float32) * k + rng.normal(0, 0.7, (H, W, 1))
    im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGB")
    d = ImageDraw.Draw(im)
    for i in range(1, 6):  # 樹脂の板の継ぎ目
        d.line([(W * i / 6, 0), (W * i / 6, H)], fill=(118, 126, 150))
        d.line([(0, H * i / 6), (W, H * i / 6)], fill=(118, 126, 150))
    return im


glow.put("floor", light_floor(), 0, 1540, 2)


def tag(w, h, text, col=(226, 232, 244), size=0.62, bg=INK, f=F_JP):
    im = Image.new("RGB", (w * 2, h * 2), bg)
    spaced(ImageDraw.Draw(im), (w, h), text, font(f, h * 2 * size), 4, fill=col)
    return down(im)


X, Y = 490, 1540
glow.put("btn_drop", button((220, 26, 84), (255, 140, 176), "", WHITE), X, Y)
glow.put("t_out", tag(420, 64, "景品取り出し口", WHITE, 0.60, (120, 12, 52)), X + 200, Y)
glow.put("t_price", tag(256, 52, "1 プレイ"), X + 200, Y + 72)
glow.put("t_time", tag(256, 52, "残り時間"), X + 462, Y + 72)
glow.put("t_slot", tag(256, 52, "お支払い"), X + 200, Y + 132)
glow.put("window", Image.new("RGB", (64, 64), (5, 6, 9)), X + 462, Y + 132, 8)
glow.put("lamp", bar(120, 60, [(0, (150, 180, 255)), (0.5, (240, 246, 255)), (1, (150, 180, 255))]), X + 540, Y + 132, 8)
glow.put("led", bar(800, 24, [(0, (190, 208, 236)), (0.5, (250, 250, 255)), (1, (190, 208, 236))]), X, Y + 204, 6)
glow.put("led_pink", bar(800, 24, [(0, (210, 20, 90)), (0.5, (255, 120, 170)), (1, (210, 20, 90))]), X, Y + 236, 6)
glow.put("led_cyan", bar(800, 24, [(0, (0, 130, 230)), (0.5, (140, 226, 255)), (1, (0, 130, 230))]), X, Y + 268, 6)
glow.put("led_amber", bar(800, 24, [(0, (220, 100, 10)), (0.5, (255, 206, 120)), (1, (220, 100, 10))]), X, Y + 300, 6)
glow.save("ta_crane_glow")

# ---------------------------------------------------------------------------
# カプセル。殻は透ける絵（縦 = ふちから頂点へ）、縁と中身は透けない絵
# ---------------------------------------------------------------------------
COLORS = ((226, 24, 52), (20, 96, 226), (240, 120, 10), (30, 168, 62), (128, 44, 214))  # 赤・青・橙・緑・紫
W, H = 256, 128
uv["shell"] = {"size": [W, H]}
sh = np.zeros((H, W, 4), np.float32)
for i, (c, a) in enumerate([((218, 232, 244), 0.13)] + [(c, 0.56) for c in COLORS]):
    x = i * 40
    v = np.linspace(1, 0, H)[:, None]            # 上 = 頂点、下 = ふち
    sh[:, x:x + 40, :3] = np.clip(rgb(c) * (0.82 + 0.30 * v[..., None]), 0, 1)
    sh[:, x:x + 40, 3] = a + 0.16 * (1 - v) ** 3  # ふちの近くは樹脂が厚く見える
    uv["shell"]["clear" if i == 0 else "c%d" % i] = [x + 4, 4, 32, H - 8]
write_dds("ta_crane_shell_d", sh, fmt="DXT5")
write_dds("ta_crane_shell_s", np.ones((16, 16, 3), np.float32) * np.array([1.0, 1.0, 0.5], np.float32))

fill = Sheet(uv, "fill", 512, 256)
for i, c in enumerate(COLORS):  # ふちの輪
    fill.put("r%d" % (i + 1), bar(48, 32, [(0, tuple(int(v * .75) for v in c)), (.5, tuple(int(v + (255 - v) * .30) for v in c)), (1, tuple(int(v * .75) for v in c))]), i * 52, 0, 4)


def gift():
    n = 256
    im = vgrad(n, n, [(0, (250, 206, 96)), (1, (206, 140, 34))]).convert("RGB")
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, n - 1, n - 1], outline=(150, 96, 20), width=8)
    d.rectangle([n * .40, 0, n * .60, n], fill=(196, 20, 54))
    d.rectangle([0, n * .40, n, n * .60], fill=(196, 20, 54))
    d.rectangle([n * .42, 0, n * .45, n], fill=(255, 110, 130))
    d.rectangle([0, n * .42, n, n * .45], fill=(255, 110, 130))
    return down(im)


def cash():
    w, h = 384, 256
    im = Image.new("RGB", (w, h), (176, 204, 168))
    d = ImageDraw.Draw(im)
    d.rectangle([12, 12, w - 13, h - 13], outline=(44, 104, 62), width=8)
    d.ellipse([w * .34, h * .18, w * .66, h * .82], outline=(44, 104, 62), width=8, fill=(204, 224, 196))
    d.text((w / 2, h / 2), "$", font=font(F_BOLD, 118), fill=(36, 92, 54), anchor="mm")
    d.rectangle([w * .74, 0, w * .86, h], fill=(238, 232, 214))
    d.rectangle([w * .74, 0, w * .75, h], fill=(196, 150, 60))
    d.rectangle([w * .85, 0, w * .86, h], fill=(196, 150, 60))
    return down(im)


def cash_side():
    w, h = 192, 64
    a = np.ones((h, w, 3), np.float32) * np.array((196, 212, 190), np.float32)
    a *= (0.78 + 0.22 * (np.arange(h) % 4 < 2))[:, None, None]
    im = Image.fromarray(a.astype(np.uint8), "RGB")
    ImageDraw.Draw(im).rectangle([w * .74, 0, w * .86, h], fill=(238, 232, 214))
    return im


fill.put("gift", gift(), 0, 40)
fill.put("cash", cash(), 136, 40)
fill.put("cash_side", cash_side(), 136, 176)
fill.save("ta_crane_fill")

metal_sheet(uv, "ta_crane_mtl",
            label([("NEON CLAW", 58), ("型式 NC-54", 42), ("AC 100V  50/60Hz", 38), ("製造番号 00054", 40)], (150, 152, 156), (28, 28, 30)),
            label([("ご注意", 68), ("台をたたいたり", 38), ("揺らしたりしないでください", 34), ("取り出し口に手を", 38), ("入れないでください", 38)], (232, 200, 40), (24, 22, 16)))
json.dump(uv, open(os.path.join(TEX, "crane_uv.json"), "w", encoding="utf-8", newline="\n"), indent=1)
print("ok")
