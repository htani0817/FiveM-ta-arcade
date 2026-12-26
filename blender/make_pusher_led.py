# コインプッシャーの数字（7 セグメント）の画像を作る。0〜9 を横に並べた白い画像で、色はゲーム側で掛ける
#   py -3.13 blender/make_pusher_led.py
# client/pusher.lua の CELLS と並びを合わせる
from pathlib import Path
from PIL import Image, ImageDraw

W, H, S = 128, 192, 4          # 1 桁の大きさと、なめらかにするための倍率
OUT = Path(__file__).resolve().parent.parent / 'html' / 'img' / 'pusher_led.png'
L, R, T, B = 24, 104, 14, 178  # 桁の外枠
TH, GAP, SLANT = 17, 2.5, 0.07 # 線の太さ・すき間・傾き
MID = (T + B) / 2
SEGS = {
    'a': ('h', T + TH / 2), 'g': ('h', MID), 'd': ('h', B - TH / 2),
    'f': ('v', L + TH / 2, T + TH / 2, MID), 'b': ('v', R - TH / 2, T + TH / 2, MID),
    'e': ('v', L + TH / 2, MID, B - TH / 2), 'c': ('v', R - TH / 2, MID, B - TH / 2),
}
DIGITS = ['abcdef', 'bc', 'abged', 'abgcd', 'fgbc', 'afgcd', 'afgedc', 'abc', 'abcdefg', 'abcdfg']


def poly(name):
    s, h = SEGS[name], TH / 2
    if s[0] == 'h':
        y, x0, x1 = s[1], L + h + GAP, R - h - GAP
        pts = [(x0, y), (x0 + h, y - h), (x1 - h, y - h), (x1, y), (x1 - h, y + h), (x0 + h, y + h)]
    else:
        x, y0, y1 = s[1], s[2] + GAP, s[3] - GAP
        pts = [(x, y0), (x + h, y0 + h), (x + h, y1 - h), (x, y1), (x - h, y1 - h), (x - h, y0 + h)]
    return [((x - (y - MID) * SLANT) * S, y * S) for x, y in pts]


mask = Image.new('L', (W * S * 10, H * S), 0)
for i, segs in enumerate(DIGITS):
    cell = Image.new('L', (W * S, H * S), 0)
    d = ImageDraw.Draw(cell)
    for c in segs:
        d.polygon(poly(c), fill=255)
    mask.paste(cell, (i * W * S, 0))
mask = mask.resize((W * 10, H), Image.LANCZOS)
img = Image.new('RGBA', mask.size, (255, 255, 255, 0))
img.putalpha(mask)
img.save(OUT, optimize=True)
print(OUT.name, img.size)
