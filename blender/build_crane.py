# -*- coding: utf-8 -*-
# クレーンゲーム「NEON CLAW」の台と、動く部品（梁・台車・ワイヤー・爪・レバー・カプセル）を作って書き出す
# 使い方: blender -b --python-exit-code 1 --python build_crane.py [-- 書き出し先]
# 台の正面は -Y、原点は床の中心。寸法は 1 単位 1 m。中の寸法は shared/crane_physics.lua の P.Geo を読んで合わせる
import bpy, json, math, os, re, sys
from mathutils import Matrix, Quaternion, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import common
from common import add_bounds, convert_obj_to_drawable
import kit
from kit import ART, GLASS, GLOW, MTL, B3, finish, flat, mk, reflect, rounded, slope, spline, tube

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "stream")
BLEND = os.path.join(OUT if ARGS else HERE, "ta_crane.blend")
kit.UV = json.load(open(os.path.join(HERE, "tex", "crane_uv.json"), encoding="utf-8"))
WEAK, SHELL, FILL = 4, 5, 6  # 弱く光る面・カプセルの殻・カプセルの縁と中身
kit.SHEET.update({WEAK: "glow", SHELL: "shell", FILL: "fill"})
common.reset_scene()

LUA = open(os.path.join(HERE, "..", "shared", "crane_physics.lua"), encoding="utf-8").read()
GEO = re.sub(r"--.*", "", LUA[LUA.index("P.Geo"):].split("}", 1)[0])
G = {k: float(v) for k, v in re.findall(r"(\w+)\s*=\s*(-?[\d.]+)", GEO)}
PILE = [float(v) for v in re.findall(r"-?[\d.]+(?:e-?\d+)?", re.search(r"\{\s*(-?[^{}]+)\}", open(os.path.join(HERE, "..", "shared", "crane_piles.lua"), encoding="utf-8").read()).group(1))]
assert len(PILE) == int(G["count"]) * 7, len(PILE)

HX, ST = 0.425, 0.022              # 側板の外の面と厚み
IX = HX - ST
FACE, BACK, TOP = -0.385, 0.425, 1.985
DZ0, DZ1 = 0.846, 0.905            # 操作盤の手前と奥の高さ
DY = -0.600
WIN = (-0.335, 0.372, 0.928, 1.672)  # 横の窓（y0, y1, z0, z1）
GX, GY = 0.392, -0.372             # 横のガラスと前のガラスの位置
CEIL = 1.742
CX, CY, WL = G["chuteX"], G["chuteY"], G["wall"]
OUTX = (-0.372, CX - WL - 0.004)   # 取り出し口の左右
OUTZ = (0.300, 0.515)
STICK, BTN = (-0.200, 0.100), (0.200, 0.100)  # 操作盤の上の場所（x, 面に沿って奥へ）
UP = Matrix.Identity(3)
TOFRONT = Matrix(((1, 0, 0), (0, 0, -1), (0, 1, 0)))
ON_FACE = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
DECK, DLEN = slope((DY, DZ0), (FACE, DZ1))
LEDS = [(0.4, range(24)), (1.5, range(7, 19)), (3.0, range(10, 17))]


def lit(b, x0, x1, z0, z1, y, name, crop=None, w=0.010, d=0.010, nx=4, nz=2, led=None, screws=(), mat=WEAK):
    """クロムの枠に入った、後ろから光る絵"""
    b.grid((x0, y - 0.003, z0), (x1 - x0, 0, 0), (0, 0, z1 - z0), nx, nz, b.R(name, mat, crop), mat, (0, -1, 0))
    o = 0.0
    if led:
        o = 0.005
        for mn, mx in (((x0 - o, z0 - o), (x1 + o, z0)), ((x0 - o, z1), (x1 + o, z1 + o)), ((x0 - o, z0), (x0, z1)), ((x1, z0), (x1 + o, z1))):
            b.cube((mn[0], y - 0.0065, mn[1]), (mx[0], y + 0.001, mx[1]), led, 0, mat=GLOW, skip=("y+",))
    b.frame(x0 - o, x1 + o, z0 - o, z1 + o, y, w, d, "chrome", min(0.003, w * 0.3))
    for x, z in screws:
        b.screw((x, y - d, z), (0, -1, 0), 0.0036, "steel")


# ---------------------------------------------------------------------------
# 台
# ---------------------------------------------------------------------------
def sides(b):
    z = 0.905
    low = rounded([(FACE, 0.045, 0.02), (BACK, 0.045, 0.02), (BACK, z), (FACE, z), (DY, DZ0 + 0.004, 0.018), (DY, 0.785, 0.03), (FACE, 0.660, 0.05)])
    high = rounded([(FACE, z), (BACK, z), (BACK, TOP, 0.035), (FACE, TOP, 0.035)])
    win = rounded([(WIN[0], WIN[2], 0.02), (WIN[1], WIN[2], 0.02), (WIN[1], WIN[3], 0.02), (WIN[0], WIN[3], 0.02)])
    u0, v0, u1, v1 = b.R("side", ART)
    c0, d0, c1, d1 = b.R("coat", MTL)
    # 絵は胴（操作盤の張り出しを除く）の中心に合わせる。左右の板で鏡写しにしない
    yc, L = 0.020, 1.240
    for sx in (-1, 1):
        def art_uv(p):
            return (u0 + (u1 - u0) * (0.5 + sx * (p[0] - yc) / L), v0 + (v1 - v0) * (p[1] - 0.045) / 1.06)

        def coat_uv(p):
            return (c0 + (c1 - c0) * (p[0] - FACE) / (BACK - FACE), d0 + (d1 - d0) * (p[1] - z) / (TOP - z))
        put = lambda p, x=sx * HX: Vector((x, p[0], p[1]))
        b.poly([low], put, art_uv, ART, (sx, 0, 0))
        b.poly([high, win], put, coat_uv, MTL, (sx, 0, 0))
        b.poly([high, win], lambda p: Vector((sx * IX, p[0], p[1])), coat_uv, MTL, (-sx, 0, 0))
        # 縁を回る樹脂のモール
        k = min(i for i, p in enumerate(low) if p[0] < FACE - 1e-6)
        ring = [p for p in high if p[1] > z + 1e-6] + [(FACE, z + 0.004)] + low[k:] + [p for p in low[:k] if p[1] < z - 1e-6]  # 上から手前へ下り、底を回って背中へ
        b.sweep(ring, [(-0.001, -0.0125), (0.0030, -0.0105), (0.0045, 0), (0.0030, 0.0105), (-0.001, 0.0125)], lambda p, w: Vector((sx * (HX - ST / 2) + w, p[0], p[1])), "chrome")
        # 窓のアルミの縁（外へ少し出る）と、内側の切り口
        b.sweep(win, [(0.012, 0), (0.012, 0.004), (0.010, 0.006), (0.001, 0.006), (-0.0015, 0.004), (-0.0015, -ST)], lambda p, w: Vector((sx * (HX + w), p[0], p[1])), "alu")
        for y, zz in [(WIN[0] - 0.006, q) for q in (0.99, 1.30, 1.61)] + [(WIN[1] + 0.006, q) for q in (0.99, 1.30, 1.61)]:
            b.screw((sx * (HX + 0.006), y, zz), (sx, 0, 0), 0.0030, "steel")
        # 看板の横の絵
        y0, y1, z0, z1 = -0.330, 0.370, 1.722, 1.952
        a = b.R("header_side", ART)
        r = (a[0], a[1], a[2], a[3]) if sx > 0 else (a[2], a[1], a[0], a[3])
        b.grid((sx * (HX + 0.0012), y0, z0), (0, y1 - y0, 0), (0, 0, z1 - z0), 4, 2, r, ART, (sx, 0, 0))
        b.sweep([(y0, z0), (y1, z0), (y1, z1), (y0, z1)], [(0, 0), (0, 0.004), (0.002, 0.006), (0.008, 0.006), (0.010, 0.004), (0.010, 0)], lambda p, w: Vector((sx * (HX + w), p[0], p[1])), "chrome")
        # 側板の下の通気口
        b.grid((sx * (HX + 0.001), 0.250, 0.095), (0, 0.120, 0), (0, 0, 0.080), 1, 1, "vent", MTL, (sx, 0, 0))
        b.sweep([(0.250, 0.095), (0.370, 0.095), (0.370, 0.175), (0.250, 0.175)], [(0, 0), (0, 0.003), (0.006, 0.003), (0.006, 0)], lambda p, w: Vector((sx * (HX + w), p[0], p[1])), "graphite")


def feet(b):
    for x in (-0.355, 0.355):
        for y in (-0.310, 0.350):
            b.lathe((x, y, 0), UP, [(0.0001, 0.0), (0.030, 0.0), (0.030, 0.010), (0.024, 0.016), (0.012, 0.018), (0.012, 0.050)], "rubber", 14)
    b.grid((-IX, FACE + 0.012, 0.045), (2 * IX, 0, 0), (0, BACK - FACE - 0.02, 0), 1, 1, "dark", MTL, (0, 0, -1))
    b.grid((-IX, FACE + 0.012, 0.045), (2 * IX, 0, 0), (0, 0, 0.060), 6, 1, "steel", MTL, (0, -1, 0))  # けこみ
    b.rail(-IX, IX, FACE + 0.004, 0.105, 0.006, "chrome", 8, 90, 300)


def flap_at():
    """取り出し口の蓋の置き方と高さ"""
    return Matrix.Translation((0, FACE + 0.004, OUTZ[1] - 0.006)) @ Matrix.Rotation(math.radians(13), 4, "X"), OUTZ[1] - OUTZ[0] - 0.052


def front(b):
    """下の前面: 左に取り出し口とお金の口、右に光る絵"""
    y = FACE
    z0, z1 = 0.105, 0.700
    u0, v0, u1, v1 = b.R("coat", MTL)
    outer = [(-IX, z0), (IX, z0), (IX, z1), (-IX, z1)]
    hole = [(OUTX[0], OUTZ[0]), (OUTX[0], OUTZ[1]), (OUTX[1], OUTZ[1]), (OUTX[1], OUTZ[0])]
    b.poly([outer, hole], lambda p: Vector((p[0], y, p[1])), lambda p: (u0 + (u1 - u0) * (p[0] + IX) / (2 * IX), v0 + (v1 - v0) * (p[1] - z0) / (z1 - z0)), MTL, (0, -1, 0))
    # 光る絵（扉）
    x0, x1, a, c = -0.112, 0.378, 0.140, 0.672
    lit(b, x0, x1, a, c, y, "belly", (0, 0.02, 1, 0.98), 0.013, 0.012, 4, 4, "led", [(q, z) for q in (x0 - 0.011, x1 + 0.011) for z in (a + 0.02, (a + c) / 2, c - 0.02)])
    b.lathe((x1 - 0.030, y - 0.003, a - 0.0205), TOFRONT, [(0.0095, 0), (0.0095, 0.004), (0.0080, 0.006), (0.0001, 0.006)], "chrome", 16)
    # 取り出し口: 枠・中・はね上げの蓋（少し開いた煙色の板）
    X0, X1 = OUTX
    b.frame(X0, X1, OUTZ[0], OUTZ[1], y, 0.014, 0.014, "chrome", 0.004)
    b.cube((X0 - 0.002, y - 0.004, OUTZ[1] + 0.024), (X1 + 0.002, y + 0.001, OUTZ[1] + 0.056), "t_out", 0.002, mat=WEAK, skip=("y+", "y-"), crop=(0, 0, 0.02, 1))
    b.grid((X0, y - 0.0042, OUTZ[1] + 0.025), (X1 - X0, 0, 0), (0, 0, 0.030), 1, 1, "t_out", WEAK, (0, -1, 0))
    b.frame(X0 - 0.002, X1 + 0.002, OUTZ[1] + 0.024, OUTZ[1] + 0.056, y, 0.005, 0.007, "chrome", 0.0015)
    yb = CY - WL - 0.002
    zt = G["chuteEnd"]
    b.grid((X0, y, OUTZ[0]), (X1 - X0, 0, 0), (0, yb - y, 0.085), 4, 4, "rubber", MTL, (0, -1, 3))
    for sx, x in ((1, X0), (-1, X1)):
        b.poly([[(y, OUTZ[0]), (y, OUTZ[1]), (yb, OUTZ[1]), (yb, OUTZ[0] + 0.085)]], lambda p: Vector((x, p[0], p[1])), lambda p: b.flat_uv("graphite", p), MTL, (sx, 0, 0))
    b.grid((X0, y + 0.001, OUTZ[1] - 0.004), (X1 - X0, 0, 0), (0, 0.030, 0), 2, 1, "graphite", MTL, (0, 0, -1))
    b.cube((X0 + 0.008, y + 0.006, OUTZ[1] - 0.012), (X1 - 0.008, y + 0.014, OUTZ[1] - 0.004), "led", 0, mat=GLOW)
    m, h = flap_at()

    def flap():  # 透ける板は guard
        b.cube((X0 + 0.005, -0.003, -h - 0.004), (X1 - 0.005, 0.003, -h + 0.012), "chrome", 0.0015)
        b.cube((X0 + 0.005, -0.003, -0.010), (X1 - 0.005, 0.003, 0.002), "chrome", 0.0015)
    b.at(m, flap)
    # 注意書き（取り出し口の下）
    b.cube((-0.345, y - 0.0015, 0.135), (-0.185, y, 0.265), "plate_note", 0, skip=("y+",))
    for q, z in ((-0.338, 0.142), (-0.192, 0.142), (-0.338, 0.258), (-0.192, 0.258)):
        b.screw((q, y - 0.0015, z), (0, -1, 0), 0.0028, "steel")
    # お金の口
    x0, x1, a, c = X0, X1, 0.588, 0.688
    b.cube((x0, y - 0.006, a), (x1, y, c), "graphite", 0.003, 2, skip=("y+",))
    b.frame(x0, x1, a, c, y - 0.001, 0.005, 0.009, "chrome", 0.0015)
    b.cube((x0 + 0.014, y - 0.026, a + 0.018), (x0 + 0.112, y - 0.004, a + 0.050), "plastic", 0.006, 2, skip=("y+",))
    b.cube((x0 + 0.022, y - 0.0275, a + 0.031), (x0 + 0.104, y - 0.020, a + 0.036), "led_cyan", 0.001, mat=GLOW, skip=("y+",))
    b.cube((x0 + 0.026, y - 0.0285, a + 0.0325), (x0 + 0.100, y - 0.020, a + 0.0345), "dark", 0, skip=("y+",))
    b.grid((x0 + 0.014, y - 0.0068, a + 0.062), (0.098, 0, 0), (0, 0, 0.022), 1, 1, "t_slot", WEAK, (0, -1, 0))
    b.lathe((x1 - 0.042, y - 0.006, (a + c) / 2), TOFRONT, [(0.030, 0), (0.030, 0.003), (0.027, 0.006), (0.0001, 0.006)], "chrome", 24)
    b.cube((x1 - 0.0440, y - 0.0135, (a + c) / 2 - 0.015), (x1 - 0.0400, y - 0.010, (a + c) / 2 + 0.015), "dark", 0, skip=("y+",))


def deck(b):
    y0 = DY
    b.grid((-IX, FACE, 0.672), (2 * IX, 0, 0), (0, y0 - FACE, 0.113), 4, 2, "plastic", MTL, (0, -1, -1))
    b.grid((-IX, FACE, 0.672), (2 * IX, 0, 0), (0, 0, 0.034), 4, 1, "coat", MTL, (0, -1, 0))
    b.grid((-IX, y0, 0.785), (2 * IX, 0, 0), (0, 0, DZ0 - 0.785), 4, 1, "nose", ART, (0, -1, 0))
    b.rail(-IX, IX, y0, 0.7855, 0.005, "chrome", 8, 90, 300)
    b.rail(-IX, IX, y0 + 0.0015, DZ0 - 0.0025, 0.0055, "chrome", 8, 50, 240)

    def f():
        b.grid((-IX, 0, 0), (2 * IX, 0, 0), (0, DLEN, 0), 8, 3, "deck", ART, (0, 0, 1))
        # レバーの座（黒い樹脂の皿とゴムの蛇腹）
        x, s = STICK
        b.lathe((x, s, 0), UP, [(0.044, -0.001), (0.044, 0.004), (0.041, 0.007), (0.034, 0.007), (0.031, 0.004)], "chrome", 32)
        b.lathe((x, s, 0), UP, [(0.031, 0.004), (0.029, 0.009), (0.025, 0.007), (0.023, 0.013), (0.019, 0.011), (0.017, 0.017), (0.009, 0.018)], "rubber", 24)
        # ボタン
        x, s = BTN
        b.lathe((x, s, 0), UP, [(0.047, -0.001), (0.047, 0.004), (0.043, 0.009), (0.036, 0.009), (0.033, 0.004), (0.0325, -0.002)], "chrome", 36)
        b.lathe((x, s, 0), UP, [(0.0318, 0.000), (0.0318, 0.013), (0.0300, 0.0165)], "btn_drop", 32, WEAK)
        b.cyl((x, s, 0.0160), "Z", 0.0300, 0.001, "btn_drop", 32, WEAK, ends=(0, 1))
        # 数字の窓（1 プレイの料金と残り時間）
        for x0, x1, nm in ((-0.125, 0.020, "t_price"), (0.035, 0.125, "t_time")):
            s0, s1 = 0.152, 0.186
            b.grid((x0, s0, 0.0022), (x1 - x0, 0, 0), (0, s1 - s0, 0), 1, 1, "window", WEAK, (0, 0, 1))
            b.at(ON_FACE, lambda: b.frame(x0, x1, s0, s1, 0, 0.004, 0.006, "chrome", 0.0012))
            c = (x0 + x1) / 2
            b.grid((c - 0.034, s1 + 0.0055, 0.0015), (0.068, 0, 0), (0, 0.0138, 0), 1, 1, nm, WEAK, (0, 0, 1))
        for x in (-0.385, 0.385):
            for s in (0.018, DLEN - 0.018):
                b.screw((x, s, 0), (0, 0, 1), 0.0045, "steel")
    b.at(DECK, f)
    b.rail(-IX, IX, FACE, DZ1 + 0.001, 0.004, "chrome", 6, 90, 270)


def glasshouse(b):
    """前のガラスのまわり: 柱・光の線・ガラス・扉の金具"""
    z0, z1 = 0.905, 1.690
    x = 0.372
    outer = [(-IX, z0), (IX, z0), (IX, z1), (-IX, z1)]
    hole = [(-x, 0.930), (-x, 1.668), (x, 1.668), (x, 0.930)]
    for y, o in ((FACE, -1), (GY + 0.004, 1)):
        b.poly([outer, hole], lambda p: Vector((p[0], y, p[1])), lambda p: b.flat_uv("coat", p), MTL, (0, o, 0))
    b.frame(-x, x, 0.930, 1.668, FACE, 0.007, 0.007, "alu", 0.002)
    for o, ex, n in (((-x, FACE, 0.930), (2 * x, 0, 0), (0, 0, 1)), ((-x, FACE, 1.668), (2 * x, 0, 0), (0, 0, -1))):
        b.grid(o, ex, (0, GY + 0.004 - FACE, 0), 1, 1, "alu", MTL, n)
    for sx in (-1, 1):
        b.grid((sx * x, FACE, 0.930), (0, GY + 0.004 - FACE, 0), (0, 0, 0.738), 1, 1, "alu", MTL, (-sx, 0, 0))
    for sx, nm in ((-1, "led_cyan"), (1, "led_pink")):  # 柱を上下に走る光の線
        c = sx * 0.391
        b.cube((c - 0.0045, FACE - 0.007, 0.936), (c + 0.0045, FACE + 0.001, 1.662), nm, 0.0015, mat=GLOW, skip=("y+",), crop=(0.49, 0.0, 0.51, 0.25))  # 細く切り取る（場所いっぱいに貼ると、縮小した絵で隣の色が混ざる）
        for q in (0.931, 1.667):
            b.cube((c - 0.006, FACE - 0.009, q - 0.005), (c + 0.006, FACE + 0.001, q + 0.005), "chrome", 0.0015)
    b.lathe((x - 0.026, GY - 0.001, 1.000), TOFRONT, [(0.0115, 0), (0.0115, 0.006), (0.0095, 0.008), (0.0001, 0.008)], "chrome", 16)  # ガラスの錠


def header(b):
    y, z0, z1 = FACE, 1.690, TOP
    b.grid((-IX, y, z0), (2 * IX, 0, 0), (0, 0, z1 - z0 - 0.006), 4, 2, "coat", MTL, (0, -1, 0))
    lit(b, -0.388, 0.388, 1.722, 1.957, y, "marquee", (0.005, 0.01, 0.995, 0.99), 0.010, 0.014, 6, 2, None, [(q, z) for q in (-0.393, 0.393) for z in (1.735, 1.84, 1.944)], GLOW)
    b.cube((-0.398, y - 0.008, 1.7015), (0.398, y + 0.001, 1.7095), "led_amber", 0.002, mat=GLOW, skip=("y+",))
    # 屋根と背中
    b.grid((-IX, y, TOP - 0.004), (2 * IX, 0, 0), (0, BACK - y, 0), 4, 4, "coat", MTL, (0, 0, 1))
    for x in (-0.25, 0.25):
        b.cube((x - 0.075, 0.05, TOP - 0.005), (x + 0.075, 0.23, TOP + 0.004), "vent", 0.002, skip=("z-",))
    b.grid((-IX, BACK - 0.006, 0.045), (2 * IX, 0, 0), (0, 0, TOP - 0.049), 4, 8, "graphite", MTL, (0, 1, 0))
    b.cube((-0.300, BACK - 0.008, 0.180), (0.300, BACK - 0.001, 0.780), "coat", 0.003, skip=("y-",))
    b.cube((-0.110, BACK - 0.002, 0.560), (0.110, BACK + 0.001, 0.720), "vent", 0, skip=("y-",))
    b.cube((0.140, BACK - 0.002, 0.260), (0.260, BACK + 0.001, 0.340), "plate_serial", 0, skip=("y-",))
    b.lathe((-0.270, BACK - 0.001, 0.480), Matrix(((1, 0, 0), (0, 0, 1), (0, -1, 0))), [(0.011, 0), (0.011, 0.004), (0.0001, 0.004)], "chrome", 14)


def chamber(b):
    """ガラスの中: 床・落とし口・奥の壁・天井・灯り・レール"""
    fl = G["floor"]
    y0, y1, xx = GY + 0.004, G["y1"] + 0.010, GX + 0.010
    u0, v0, u1, v1 = b.R("floor", WEAK)
    fx, fy, tx, ty = -xx, y0, xx, y1
    place = lambda p: Vector((p[0], p[1], fl))
    uvf = lambda p: (u0 + (u1 - u0) * (p[0] - fx) / (tx - fx), v0 + (v1 - v0) * (p[1] - fy) / (ty - fy))
    # 光る床。左手前は落とし口なので抜く。ガラス際は、カプセルが爪の届く所まで転がるように、物理計算と同じ傾斜にする
    a, c = CX + WL, CY + WL
    sw, grade = G["slopeW"], G["slopeH"] / G["slopeW"]
    ix0, ix1, iy0, iy1 = G["x0"] + sw, G["x1"] - sw, G["y0"] + sw, G["y1"] - sw  # 平らな所の端
    rise = lambda p: max(0.0, ix0 - p[0], p[0] - ix1, iy0 - p[1], p[1] - iy1) * grade

    def patch(pts, n=(0, 0, 1), z=None):
        q = [Vector((p[0], p[1], fl + (rise(p) if z is None else z[i]))) for i, p in enumerate(pts)]
        f = b.bm.faces.new([b.bm.verts.new(v) for v in q])
        f.normal_update()
        f.material_index = WEAK
        for lp, p in zip(f.loops, pts):
            lp[b.uv].uv = uvf(p)
        if f.normal.dot(Vector(n)) < 0:
            f.normal_flip()

    for (p, q) in (((a, iy0), (ix1, c)), ((ix0, c), (ix1, iy1))):
        b.grid((p[0], p[1], fl), (q[0] - p[0], 0, 0), (0, q[1] - p[1], 0), 6, 4, (*uvf(p), *uvf(q)), WEAK, (0, 0, 1))
    patch([(a, fy), (ix1, fy), (ix1, iy0), (a, iy0)])
    patch([(ix0, iy1), (ix1, iy1), (ix1, ty), (ix0, ty)])
    patch([(fx, c), (ix0, c), (ix0, iy1), (fx, iy1)])
    patch([(ix1, iy0), (tx, iy0), (tx, iy1), (ix1, iy1)])
    for x, y, ox, oy in ((ix1, iy0, tx, fy), (ix1, iy1, tx, ty), (ix0, iy1, fx, ty)):  # 角は斜めに合わせる
        k = min(abs(ox - x), abs(oy - y))
        m = (x + math.copysign(k, ox - x), y + math.copysign(k, oy - y))
        patch([(x, y), (ox, y), *([(ox, oy)] if abs(oy - y) < abs(ox - x) else []), m])
        patch([(x, y), (x, oy), *([(ox, oy)] if abs(ox - x) < abs(oy - y) else []), m])
    # 傾斜の下のすき間をふさぐ（ガラスの外と、落とし口の側から見える）
    for p, q, n in (((a, fy), (tx, fy), (0, -1, 0)), ((tx, fy), (tx, ty), (1, 0, 0)), ((fx, c), (fx, ty), (-1, 0, 0))):
        ends = [p, *((ix1, fy) for _ in "1" if n[1]), *(((tx, y) for y in (iy0, iy1)) if n[0] > 0 else ()), *(((fx, iy1),) if n[0] < 0 else ()), q]
        for e, g in zip(ends, ends[1:]):
            patch([e, g, g, e], n, (0.0, 0.0, rise(g), rise(e)))
    patch([(a, fy), (a, iy0), (a, fy)], (-1, 0, 0), (0.0, 0.0, rise((a, fy))))
    patch([(fx, c), (ix0, c), (fx, c)], (0, -1, 0), (0.0, 0.0, rise((fx, c))))
    # 落とし口の囲いの縁（透明な板は guard。上の縁だけ色つきで光る）
    t = G["wallTop"]
    b.cube((CX - WL, y0, t - 0.005), (CX + WL, CY + WL, t), "led_amber", 0.0015, mat=GLOW)
    b.cube((-xx, CY - WL, t - 0.005), (CX - WL, CY + WL, t), "led_amber", 0.0015, mat=GLOW)
    b.cube((CX - WL - 0.001, y0, fl - 0.002), (CX + WL + 0.001, CY + WL + 0.001, fl + 0.006), "chrome", 0.0015)
    b.cube((-xx, CY - WL - 0.001, fl - 0.002), (CX - WL, CY + WL + 0.001, fl + 0.006), "chrome", 0.0015)
    b.cube((CX - WL, CY - WL, fl), (CX + WL, CY + WL, t + 0.004), "chrome", 0.002)
    # 落とし口の筒（下へ行くほど暗い）
    x0, x1, yb, z = -GX, CX - WL, CY - WL, 0.300
    for o, ex, n in (((x0, y0, z), (0, yb - y0, 0), (1, 0, 0)), ((x1, y0, z), (0, yb - y0, 0), (-1, 0, 0)), ((x0, yb, z), (x1 - x0, 0, 0), (0, -1, 0)), ((x0, y0, OUTZ[1]), (x1 - x0, 0, 0), (0, 1, 0))):
        zz = fl - o[2]
        b.grid(o, ex, (0, 0, zz), 3, 6, "graphite", MTL, n)
    # 奥の壁
    lit(b, -GX + 0.004, GX - 0.004, fl, CEIL - 0.004, y1, "back", (0.0, 0.02, 1.0, 0.98), 0.004, 0.006, 6, 6)
    # 柱の裏と、レールの上の壁
    for sx in (-1, 1):
        b.grid((sx * (GX + 0.008), y0, WIN[3] + 0.002), (0, y1 - y0, 0), (0, 0, CEIL - WIN[3]), 4, 1, "graphite", MTL, (-sx, 0, 0))
        # y の向きのレール（断面が溝の形のアルミ）
        x = sx * 0.366
        b.cube((x - 0.014, y0, G["rail"] + 0.024), (x + 0.014, y1 - 0.006, G["rail"] + 0.036), "alu", 0.0015)
        b.cube((x - sx * 0.004 - 0.004, y0, G["rail"] + 0.004), (x - sx * 0.004 + 0.004, y1 - 0.006, G["rail"] + 0.026), "steel", 0.0015)
        for y in (y0 + 0.02, 0.0, y1 - 0.03):
            b.cube((x + sx * 0.006, y - 0.012, G["rail"] + 0.028), (x + sx * 0.030, y + 0.012, CEIL), "graphite", 0.002)
    b.grid((-xx, y0, CEIL), (2 * xx, 0, 0), (0, y1 - y0, 0), 4, 4, "graphite", MTL, (0, 0, -1))
    b.grid((-xx, y0, 1.668), (2 * xx, 0, 0), (0, 0, CEIL - 1.668), 4, 1, "graphite", MTL, (0, 1, 0))
    # 天井の灯り（前と奥に 1 本ずつ）
    for y in (y0 + 0.030, y1 - 0.040):
        b.cube((-0.330, y - 0.016, CEIL - 0.012), (0.330, y + 0.016, CEIL), "alu", 0.003, skip=("z+",))
        b.cube((-0.320, y - 0.010, CEIL - 0.017), (0.320, y + 0.010, CEIL - 0.010), "led", 0.003, mat=GLOW, skip=("z+",))


# ---------------------------------------------------------------------------
# 台のガラス。原点は台と同じ
# ゲームは透ける物を遠い順に描き、ガラスは描いた所の奥を塗りつぶさせない。台と 1 つのモデルにすると、原点（床）がどのカプセルより遠いので
# ガラスが先に描かれ、奥のカプセルの殻が全部消える。台から分けて「最後に描く」印を付け、カプセルのあとに描かせる
# ---------------------------------------------------------------------------
def window(b):
    """前と左右のガラス（遊んでいる本人の画面では消す）"""
    x = 0.372
    b.grid((-x, GY, 0.930), (2 * x, 0, 0), (0, 0, 0.738), 1, 1, "white", GLASS, (0, -1, 0))
    for sx in (-1, 1):
        b.grid((sx * GX, WIN[0] - 0.012, WIN[2] - 0.012), (0, WIN[1] - WIN[0] + 0.024, 0), (0, 0, WIN[3] - WIN[2] + 0.024), 1, 1, "white", GLASS, (sx, 0, 0))


def guard(b):
    """落とし口の囲いの板と、取り出し口の蓋の板"""
    fl, t, y0, xx, c = G["floor"], G["wallTop"], GY + 0.004, GX + 0.010, CY + WL
    b.grid((CX - WL, y0, fl - 0.02), (0, c - y0, 0), (0, 0, t - fl + 0.02), 1, 1, "white", GLASS, (-1, 0, 0))
    b.grid((CX + WL, y0, fl), (0, c - y0, 0), (0, 0, t - fl), 1, 1, "white", GLASS, (1, 0, 0))
    b.grid((-xx, CY - WL, fl - 0.02), (xx + CX + WL, 0, 0), (0, 0, t - fl + 0.02), 1, 1, "white", GLASS, (0, -1, 0))
    b.grid((-xx, CY + WL, fl), (xx + CX + WL, 0, 0), (0, 0, t - fl), 1, 1, "white", GLASS, (0, 1, 0))
    m, h = flap_at()
    b.at(m, lambda: b.grid((OUTX[0] + 0.005, 0, -h), (OUTX[1] - OUTX[0] - 0.010, 0, 0), (0, 0, h), 1, 1, "white", GLASS, (0, -1, 0)))


def machine():
    b = B3()
    for f in (sides, feet, front, deck, glasshouse, header, chamber):
        f(b)
    return b


# ---------------------------------------------------------------------------
# 動く部品。原点は、梁と台車 = 台車の下の面の中心（z = rail）、爪の胴 = 爪の付け根の中心
# ---------------------------------------------------------------------------
def bridge(b):
    w = 0.344
    for y in (-0.034, 0.034):
        b.cyl((0, y, 0.030), "X", 0.0065, 2 * w, "chrome", 12, ends=(0, 0))
    b.cube((-w, -0.0035, 0.056), (w, 0.0035, 0.066), "alu", 0.001)       # 配線の受け
    for sx in (-1, 1):
        x = sx * w
        b.cube((x - 0.012, -0.056, 0.006), (x + 0.012, 0.056, 0.048), "graphite", 0.003, 2)
        for y in (-0.040, 0.040):                                       # レールに乗る車
            b.cyl((x + sx * 0.0145, y, 0.012), "X", 0.0105, 0.007, "plastic", 14, bev=0.0015)
        for y in (-0.034, 0.034):
            b.screw((x - sx * 0.012, y, 0.030), (-sx, 0, 0), 0.0080, "steel")
        b.cube((x - 0.008, -0.020, 0.048), (x + 0.008, 0.020, 0.062), "red", 0.002)
    for i in range(26):                                                 # ケーブルを通す樹脂の鎖
        x = -w + 0.02 + i * 0.0245
        if x > w - 0.02:
            break
        b.cube((x, -0.010, 0.067), (x + 0.020, 0.010, 0.079), "plastic", 0.002)


def trolley(b):
    b.cube((-0.052, -0.050, 0.000), (0.052, 0.050, 0.007), "steel", 0.002, 2)
    b.cube((-0.046, -0.047, 0.007), (0.046, 0.047, 0.050), "graphite", 0.004, 2)
    b.cube((-0.047, -0.030, 0.050), (-0.004, 0.030, 0.076), "plastic", 0.004, 2)   # 電動機の箱
    b.cyl((0.022, 0, 0.060), "Y", 0.019, 0.052, "steel", 20, bev=0.002)           # 巻き取りの筒
    for y in (-0.028, 0.028):
        b.cyl((0.022, y, 0.060), "Y", 0.024, 0.003, "chrome", 20)
    b.lathe((0, 0, 0), UP, [(0.0065, -0.004), (0.0105, -0.004), (0.0125, -0.001), (0.0125, 0.002)], "chrome", 18)
    b.cyl((0, 0, -0.0035), "Z", 0.0065, 0.001, "dark", 12, ends=(1, 0))
    for x in (-0.042, 0.042):
        for y in (-0.040, 0.040):
            b.screw((x, y, 0.0), (0, 0, -1), 0.0040, "chrome")
    b.cube((-0.012, -0.0515, 0.022), (0.012, -0.047, 0.034), "led_cyan", 0.001, mat=GLOW, skip=("y+",))
    b.cube((-0.012, 0.047, 0.022), (0.012, 0.0515, 0.034), "led_cyan", 0.001, mat=GLOW, skip=("y-",))


WIRE = 0.32


def wire(b):
    """巻いた線の入った黒い被覆（らせんの陰影は 6 角の断面をねじって出す）"""
    n, r = 40, 0.0042
    ps = [Vector((0, 0, WIRE * i / n)) for i in range(n + 1)]
    u0, v0, u1, v1 = b.R("steel", MTL)
    rows = [[b.bm.verts.new(p + Vector((r * math.cos(a), r * math.sin(a), 0))) for a in (2 * math.pi * k / 5 + i * 0.32 for k in range(5))] for i, p in enumerate(ps)]
    for i in range(n):
        for k in range(5):
            f = b.bm.faces.new((rows[i][k], rows[i][(k + 1) % 5], rows[i + 1][(k + 1) % 5], rows[i + 1][k]))
            f.material_index = MTL
            for lp, (s, t) in zip(f.loops, ((k, i), (k + 1, i), (k + 1, i + 1), (k, i + 1))):
                lp[b.uv].uv = (u0 + (u1 - u0) * s / 5, v0 + (v1 - v0) * (t % 8) / 8 if t % 8 or t == i else v1)


HUBTOP = 0.078  # 爪の付け根からワイヤーの下の端まで


def hub(b):
    h = G["hub"]
    b.lathe((0, 0, 0), UP, [(0.0001, -0.022), (0.014, -0.022), (0.018, -0.018), (0.0185, -0.010), (0.026, -0.008), (h - 0.002, -0.004), (h, 0.000), (h, 0.006)], "graphite", 28)
    b.lathe((0, 0, 0), UP, [(h, 0.006), (h, 0.042), (h - 0.003, 0.047), (0.020, 0.052), (0.013, 0.054), (0.011, 0.060), (0.0085, 0.062), (0.0085, 0.074), (0.0060, HUBTOP), (0.0040, HUBTOP)], "chrome", 28)
    b.lathe((0, 0, 0), UP, [(h + 0.0004, 0.0145), (h + 0.0014, 0.0155), (h + 0.0014, 0.0195), (h + 0.0004, 0.0205)], "led_cyan", 28, GLOW)
    b.lathe((0, 0, 0), UP, [(0.0001, -0.0265), (0.008, -0.0265), (0.011, -0.022)], "chrome", 16)
    for k in range(3):  # 爪の付け根の耳（奥・左手前・右手前）
        a = math.radians(90 + 120 * k)

        def ear():
            for y in (-0.0078, 0.0078):
                b.cube((0.016, y - 0.0016, -0.012), (G["pivot"] + 0.009, y + 0.0016, 0.006), "steel", 0.0012)
            b.cyl((G["pivot"], 0, 0), "Y", 0.0042, 0.021, "chrome", 10, bev=0.001)
        b.at(Matrix.Rotation(a, 4, "Z"), ear)


def finger(b):
    """爪 1 本。原点 = 軸。+x = 外、-z = 下。閉じきった形で、開くときは軸で外へ回す"""
    p = G["pivot"]
    e, t = (G["elbowR"] - p, G["elbowZ"]), (G["tipR"] - p, G["tipZ"])
    d = Vector((t[0] - e[0], t[1] - e[1])).normalized()
    path = spline([(0, 0, 0.004), (0.020, 0, -0.012), (e[0] * 0.86, 0, e[1] * 0.80), (e[0] * 1.00, 0, e[1] - 0.016), (e[0] + d.x * 0.050, 0, e[1] + d.y * 0.050), (t[0] - d.x * 0.012, 0, t[1] - d.y * 0.012)], 0.010)
    tube(b, path, flat(0.0095, 0.0062, 0.0012), "chrome", (0, 1, 0), mat=MTL)
    # 先のへら（黒いゴムをかぶせた、内へ曲がった板）
    a = Vector((t[0] - d.x * 0.034, 0, t[1] - d.y * 0.034))
    c = Vector((t[0], 0, t[1]))
    tube(b, [a, a.lerp(c, 0.5), c, c + Vector((-0.006, 0, -0.0015))], flat(0.0150, 0.0078, 0.0020), "rubber", (0, 1, 0), mat=MTL)
    b.cyl((0, 0, 0), "Y", 0.0070, 0.0115, "steel", 14, bev=0.001)


def stick(b):
    b.lathe((0, 0, 0), UP, [(0.0065, 0.010), (0.0062, 0.018), (0.0050, 0.024), (0.0050, 0.066), (0.0075, 0.068), (0.0075, 0.074)], "chrome", 16)
    r, c = 0.0200, 0.090
    b.lathe((0, 0, 0), UP, [(max(0.0002, r * math.cos(a)), c + r * math.sin(a)) for a in (math.radians(-68 + 158 * i / 11) for i in range(12))], "red", 24)


# ---------------------------------------------------------------------------
# カプセル。上半分は透明、下半分は色つき。中身: g = 箱（アイテム）、m = 札束（現金）
# ---------------------------------------------------------------------------
def shell(b, col, seg, ring, r, out, z0=0.0):
    """殻の半球を 2 つ。out = 1 で外の面、-1 で内の面"""
    for s, nm in ((1, "clear"), (-1, col)):
        u0, v0, u1, v1 = b.R(nm, SHELL)
        rows = []
        for i in range(ring + 1):
            t = i / ring * math.pi / 2
            rows.append([(r * math.cos(t) * math.cos(2 * math.pi * k / seg), r * math.cos(t) * math.sin(2 * math.pi * k / seg), s * r * math.sin(t)) for k in range(seg)])
        for i in range(ring):
            for k in range(seg):
                q = [rows[i][k], rows[i][(k + 1) % seg], rows[i + 1][(k + 1) % seg], rows[i + 1][k]]
                uv = [(u0, v0 + (v1 - v0) * i / ring), (u1, v0 + (v1 - v0) * i / ring), (u1, v0 + (v1 - v0) * (i + 1) / ring), (u0, v0 + (v1 - v0) * (i + 1) / ring)]
                if i == ring - 1:
                    q, uv = q[:3], uv[:3]
                    q[2] = (0, 0, s * r)
                c = sum((Vector(p) for p in q), Vector()) / len(q)
                f = b.bm.faces.new([b.bm.verts.new(p) for p in q])
                f.normal_update()
                f.material_index = SHELL
                for lp, w in zip(f.loops, uv):
                    lp[b.uv].uv = w
                if f.normal.dot(c) * out < 0:
                    f.normal_flip()


def contents(b, kind):
    if kind == "g":
        s = 0.0265
        b.at(Euler3(12, -9, 25) @ Matrix.Translation((0, 0, -0.008)), lambda: b.cube((-s, -s, -s * 0.9), (s, s, s * 0.9), "gift", 0.0015, mat=FILL))
    elif kind == "m":
        x, y, z = 0.043, 0.024, 0.009
        def f():
            for sg in (-1, 1):
                b.grid((-x, -y * sg, z * sg), (2 * x, 0, 0), (0, 2 * y * sg, 0), 1, 1, "cash", FILL, (0, 0, sg))
                b.grid((-x, sg * y, -z), (2 * x, 0, 0), (0, 0, 2 * z), 1, 1, "cash_side", FILL, (0, sg, 0))
                b.grid((sg * x, -y, -z), (0, 2 * y, 0), (0, 0, 2 * z), 1, 1, b.R("cash_side", FILL, (0, 0, 0.7, 1)), FILL, (sg, 0, 0))
        b.at(Euler3(8, 14, 20) @ Matrix.Translation((0, 0, -0.008)), f)


def Euler3(x, y, z):
    return Matrix.Rotation(math.radians(z), 4, "Z") @ Matrix.Rotation(math.radians(y), 4, "Y") @ Matrix.Rotation(math.radians(x), 4, "X")


R = G["r"]


def capsule(b, col, kind, seg=18, ring=4):
    # 透ける面は並べた順に描かれるので、中の面 → 外の面の順に足す
    contents(b, kind)
    if ring > 2:
        shell(b, "c%d" % col, seg, ring, R - 0.0022, -1)
    shell(b, "c%d" % col, seg, ring, R - 0.0004, 1)
    prof = [(R - 0.0030, -0.0030), (R + 0.0006, -0.0030), (R + 0.0012, 0.0), (R + 0.0006, 0.0030), (R - 0.0030, 0.0030)] if ring > 2 else [(R + 0.0008, -0.0032), (R + 0.0008, 0.0032)]
    b.lathe((0, 0, 0), UP, prof, "r%d" % col, seg, FILL)


def heap(b, n):
    """遠くの台に使う、止まったままのカプセルの山。下にある順に n 個（shared/crane_physics.lua の P.stack と同じ選び方）。原点は台と同じ"""
    low = sorted(range(int(G["count"])), key=lambda i: (PILE[i * 7 + 2], i))[:n]
    # 殻は並べた順に描かれるので、奥の下から足す（手前から描くと、奥の殻が消える）
    for i in sorted(low, key=lambda i: (-PILE[i * 7 + 1], PILE[i * 7 + 2])):
        x, y, z, qx, qy, qz, qw = PILE[i * 7:i * 7 + 7]
        b.at(Matrix.Translation((x, y, z)) @ Quaternion((qw, qx, qy, qz)).to_matrix().to_4x4(), lambda: capsule(b, i % 5 + 1, "gm"[i % 2], 10, 2))


def idle(b):
    """遠くの台に使う、奥で待つ爪とレバー。原点は台と同じ"""
    x, y = G["homeX"], G["homeY"]
    b.at(Matrix.Translation((0, y, G["rail"])), lambda: bridge(b))
    b.at(Matrix.Translation((x, y, G["rail"])), lambda: trolley(b))
    b.at(Matrix.Translation((x, y, G["top"])), lambda: hub(b))
    b.at(Matrix.Translation((x, y, G["top"] + HUBTOP)) @ Matrix.Diagonal((1, 1, (G["rail"] - G["top"] - HUBTOP) / WIRE, 1)), lambda: wire(b))
    for k in range(3):
        b.at(Matrix.Translation((x, y, G["top"])) @ Matrix.Rotation(math.radians(90 + 120 * k), 4, "Z") @ Matrix.Translation((G["pivot"], 0, 0)) @ Matrix.Rotation(-G["rest"], 4, "Y"), lambda: finger(b))
    b.at(DECK @ Matrix.Translation((*STICK, 0)), lambda: stick(b))


def is_dry(name, c, n):
    """雪も雨も乗せない面: 動く部品のすべてと、台の中・操作盤・ひさしの下"""
    if name != "ta_crane_machine":
        return True
    inside = abs(c.x) < HX - 0.001 and FACE + 0.002 < c.y < BACK - 0.008 and 0.1 < c.z < 1.97
    desk = c.y < FACE + 0.01 and 0.1 < c.z < 0.95
    return inside or desk or (n.z > 0.2 and c.z < 1.9)


def compact(b, mats):
    """使っている材質だけを残す（使わない材質を書き出すと、その分の描画の命令が増える）"""
    used = sorted({f.material_index for f in b.bm.faces})
    for f in b.bm.faces:
        f.material_index = used.index(f.material_index)
    return [mats[i] for i in used]


def tilt():
    m = DECK.copy()
    m.translation = (0, 0, 0)
    return m


glow = lambda n, k: mk(n, "emissive.sps", {"DiffuseSampler": "ta_crane_glow_d"}, {"emissiveMultiplier": k})
MATS = [reflect("ta_crane_art", "ta_crane_art", reflectivePower=0.35, specularIntensityMult=0.6), reflect("ta_crane_mtl", "ta_crane_mtl", reflectivePower=0.7), glow("ta_crane_glow", 5.0),
        mk("ta_crane_glass", "glass_env.sps", {"DiffuseSampler": "ta_pusher_glass_d", "BumpSampler": "ta_pusher_flat_n", "SpecSampler": "ta_pusher_glass_s"}, {"specularFalloffMult": 400.0, "bumpiness": 0.1}), glow("ta_crane_glow2", 1.8),
        mk("ta_crane_shell", "glass_env.sps", {"DiffuseSampler": "ta_crane_shell_d", "BumpSampler": "ta_pusher_flat_n", "SpecSampler": "ta_crane_shell_s"}, {"specularFalloffMult": 300.0, "bumpiness": 0.1}),
        mk("ta_crane_fill", "emissive.sps", {"DiffuseSampler": "ta_crane_fill_d"}, {"emissiveMultiplier": 0.6})]

def clear_red(o):
    """透ける面は頂点カラーの赤を 1 に戻す（雪は不透明な面にしか積もらない。0 のままだと空の明かりを受けず、殻が暗くなる）"""
    me = o.data
    clear = [i for i, m in enumerate(me.materials) if m.name.startswith(("ta_crane_glass", "ta_crane_shell"))]
    for p in me.polygons:
        if p.material_index in clear:
            for li in p.loop_indices:
                me.color_attributes[0].data[li].color_srgb = (1.0, 1.0, 1.0, 1.0)


obs = [finish(machine(), "ta_crane_machine", MATS, is_dry, body=True)]
assert not any(p.material_index == GLASS for p in obs[0].data.polygons), "台にガラスを残さない（奥のカプセルが消える）"
names = [MATS[p.material_index].name for p in obs[0].data.polygons]
for i in reversed(range(len(MATS))):
    if MATS[i].name not in names:
        obs[0].data.materials.pop(index=i)  # 使わない材質を外す。後ろの番号は Blender が詰める
assert names == [obs[0].data.materials[p.material_index].name for p in obs[0].data.polygons]
PARTS = [("bridge", bridge), ("trolley", trolley), ("wire", wire), ("hub", hub), ("finger", finger), ("stick", lambda b: b.at(tilt(), lambda: stick(b)))]
PARTS += [("cap_%s%d" % (k, c), lambda b, k=k, c=c: capsule(b, c, k)) for k in "gm" for c in range(1, 6)]
PARTS += [("window", window), ("guard", guard), ("idle", idle)]
HEAPS = (7, 20, 34, 50)  # 残りの数との対応は client/crane.lua の setHeap
PARTS += [("heap_%d" % (k + 1), lambda b, n=n: heap(b, n)) for k, n in enumerate(HEAPS)]
for nm, fn in PARTS:
    b = B3()
    fn(b)
    soft = nm.startswith("cap")
    obs.append(finish(b, "ta_crane_" + nm, compact(b, MATS), is_dry, ao=False, weld=True))
    clear_red(obs[-1])

stats = {}
for o in obs:
    c = [v.co for v in o.data.vertices]
    stats[o.name] = {"tris": len(o.data.polygons), "min": [round(min(v[i] for v in c), 4) for i in range(3)], "max": [round(max(v[i] for v in c), 4) for i in range(3)]}
# 動く部品や数字を置く場所（client/crane.lua の表と tests/check.js がこの値を見る）
P = lambda x, s, h=0.0: [round(v, 4) for v in (DECK @ Vector((x, s, h)))]
stats["layout"] = {"stick": P(*STICK), "button": P(*BTN, 0.017), "normal": [round(v, 4) for v in DECK.col[2][:3]], "price": P(-0.0525, 0.169, 0.003), "time": P(0.080, 0.169, 0.003),
                   "hubTop": HUBTOP, "wire": WIRE, "outlet": [round((OUTX[0] + OUTX[1]) / 2, 4), round(FACE + 0.075, 4), round(OUTZ[0] + 0.024 + R, 4)], "pay": [round(OUTX[0] + 0.063, 4), round(FACE - 0.03, 4), 0.622]}
print(json.dumps(stats))
if ARGS:  # 見た目の確認用（Sollumz の形にする前のメッシュ）
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "raw.blend"), copy=True)
    if "raw" in ARGS:
        sys.exit(0)

for o in obs[1:]:
    kit.crop_textures(o)
names = [o.name for o in obs]
draws = [convert_obj_to_drawable(o) for o in obs]
for d, n in zip(draws, names):
    d.name = n
kit.add_leds(draws[0], (0.0, -0.05, 1.68), (1.0, 0.96, 0.92), 1.0, 2.0, LEDS)
add_bounds(draws[0], [((-HX, FACE, 0.0), (HX, BACK, TOP)), ((-HX, DY, 0.700), (HX, FACE, DZ1))], "METAL_SOLID_MEDIUM")
common.make_ytyp("ta_crane", draws, {n: 80.0 if n == "ta_crane_machine" else 60.0 if n in ("ta_crane_idle", "ta_crane_window", "ta_crane_guard") or n.startswith("ta_crane_heap") else 20.0 for n in names},
                 last=("ta_crane_window", "ta_crane_guard"))
common.export(OUT)
json.dump(stats, open(os.path.join(OUT if ARGS else HERE, "crane_stats.json"), "w", newline="\n"), indent=1)
common.save_blend(BLEND)
print("done")
