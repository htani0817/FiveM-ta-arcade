# -*- coding: utf-8 -*-
# パチスロとパチンコで共通の筐体（コインプッシャーと同じ作り。幅 0.62 m・高さ 1.79 m）
# 原点は床の中心、正面は -Y。build_slot.py と build_pachi.py が使う
import math
from mathutils import Matrix, Vector

from kit import ART, GLASS, GLOW, MTL, rounded, slope

WEAK = 4  # 弱く光る面の材質番号（絵・札・ボタン）
SX, ST = 0.310, 0.022          # 側板の外の面と厚み
IX = SX - ST                   # 側板の内の面
FACE = -0.255                  # 盤面のまわりの面（y）
BELLY = -0.300                 # 下の前板の面（y）
HEAD = -0.320                  # 看板の面（y）
BACK = 0.237                   # 背中の面（y）
OUTLINE = rounded([(-0.315, 0.045, 0.02), (0.250, 0.045, 0.02), (0.250, 1.790, 0.04), (-0.300, 1.790, 0.03), (-0.335, 1.760, 0.02), (-0.335, 1.535, 0.02),
                   (-0.270, 1.475, 0.04), (-0.270, 0.965, 0.03), (-0.465, 0.835, 0.022), (-0.465, 0.770, 0.025), (-0.315, 0.630, 0.05)])
FRONT = Matrix(((1, 0, 0), (0, 0, -1), (0, 1, 0)))  # lathe を正面（-Y）へ向ける
ON_FACE = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))  # 斜めの面の上に frame を組むとき


def side_panels(b):
    # 絵の中心を胴の中心（操作盤の張り出しを除く）に合わせる。左右の板で絵は鏡写しにしない
    yc, L, z0, H = -0.030, 0.870, 0.045, 1.745
    u0, v0, u1, v1 = b.R("side", ART)
    for sx in (-1, 1):
        def uvf(p, sx=sx):
            s = 0.5 + sx * (p[0] - yc) / L
            return (u0 + (u1 - u0) * s, v0 + (v1 - v0) * (p[1] - z0) / H)
        b.poly([OUTLINE], lambda p: Vector((sx * SX, p[0], p[1])), uvf, ART, (sx, 0, 0))
        m0, n0, m1, n1 = b.R("coat", MTL)
        b.poly([OUTLINE], lambda p: Vector((sx * IX, p[0], p[1])), lambda p: (m0 + (m1 - m0) * (p[0] + .5), n0 + (n1 - n0) * p[1] / 1.8), MTL, (-sx, 0, 0))
        # 縁の黒いモール（合板の小口に打ち込む T モール）
        a, c = SX + 0.0015, IX - 0.0015
        prof = [(-0.003, a), (0.002, a), (0.0055, a - 0.004), (0.0075, (a + c) / 2), (0.0055, c + 0.004), (0.002, c), (-0.003, c)]
        b.sweep(OUTLINE, prof[::-1], lambda p, w: Vector((sx * w, p.x, p.y)), "rubber")
        for y, z in ((-0.280, 0.10), (0.215, 0.10), (0.215, 0.90), (-0.425, 0.80), (0.215, 1.74), (-0.300, 1.56), (-0.295, 1.74), (-0.235, 1.10), (-0.235, 1.40)):
            b.screw((sx * SX, y, z), (sx, 0, 0), 0.0055, "steel")


def feet(b):
    # 蹴込みとアジャスター
    b.grid((-IX, -0.275, 0.028), (2 * IX, 0, 0), (0, 0, 0.066), 2, 1, "plastic", MTL, (0, -1, 0))
    b.grid((-IX, BELLY, 0.094), (2 * IX, 0, 0), (0, 0.026, 0), 2, 1, "plastic", MTL, (0, 0, -1))
    for sx in (-1, 1):
        for y in (-0.235, 0.195):
            b.cyl((sx * 0.245, y, 0.006), "Z", 0.024, 0.012, "rubber", 16, bev=0.004)
            b.cyl((sx * 0.245, y, 0.030), "Z", 0.008, 0.040, "steel", 8)
            b.cyl((sx * 0.245, y, 0.022), "Z", 0.013, 0.008, "steel", 6)


def tray(b, z0=0.120, z1=0.196, ox=0.205):
    """払い出し口と、手前へ張り出した受け皿"""
    y = BELLY
    for mn, mx in (((-IX, 0.094), (IX, z0)), ((-IX, z1), (IX, 0.222)), ((-IX, z0), (-ox, z1)), ((ox, z0), (IX, z1))):
        b.grid((mn[0], y, mn[1]), (mx[0] - mn[0], 0, 0), (0, 0, mx[1] - mn[1]), 3, 1, "graphite", MTL, (0, -1, 0))
    b.frame(-ox, ox, z0, z1, y, 0.011, 0.009, "chrome", 0.003)
    yb = -0.170
    b.grid((-ox, y, z1), (2 * ox, 0, 0), (0, yb - y, 0), 4, 2, "steel", MTL, (0, 0, -1))
    b.grid((-ox, yb, z0 + 0.03), (2 * ox, 0, 0), (0, 0, z1 - z0 - 0.03), 4, 1, "dark", MTL, (0, -1, 0))
    b.grid((-ox, y, z0), (2 * ox, 0, 0), (0, yb - y, 0.03), 4, 2, "steel", MTL, (0, 0, 1))
    for sx in (-1, 1):
        b.poly([[(y, z0), (y, z1), (yb, z1), (yb, z0 + 0.03)]], lambda p: Vector((sx * ox, p[0], p[1])), lambda p: b.flat_uv("steel", p), MTL, (-sx, 0, 0))
    b.cube((-ox + 0.01, y + 0.010, z1 - 0.007), (ox - 0.01, y + 0.020, z1 + 0.001), "led", 0, mat=WEAK)
    y0, z = y - 0.010, z0 - 0.004
    inner = [(y0 + 0.006, z + 0.004), (y0 - 0.044, z - 0.012), (y0 - 0.068, z - 0.009), (y0 - 0.079, z + 0.004), (y0 - 0.084, z + 0.030)]
    outer = [(p[0] - 0.0005, p[1] - 0.004) for p in inner[:3]] + [(y0 - 0.083, z + 0.002), (y0 - 0.088, z + 0.030)]
    hx = ox + 0.004
    for prof, sgn in ((inner, 1), (outer, -1)):
        u0, v0, u1, v1 = b.R("steel", MTL)
        for k in range(4):
            (ya, za), (yb2, zb) = prof[k], prof[k + 1]
            b.grid((-hx, ya, za), (2 * hx, 0, 0), (0, yb2 - ya, zb - za), 6, 1, (u0, v0 + (v1 - v0) * k / 4, u1, v0 + (v1 - v0) * (k + 1) / 4), MTL, Vector((0, zb - za, ya - yb2)) * sgn)
    b.rail(-hx, hx, y0 - 0.086, z + 0.032, 0.0050, "chrome", 10)
    for sx in (-1, 1):
        pts = [(y0 + 0.008, z + 0.042), (y0 + 0.008, z - 0.002)] + outer[1:] + [(y0 - 0.086, z + 0.037), (y0 - 0.055, z + 0.046)]
        for w, o in ((hx + 0.004, sx), (hx, -sx)):
            b.poly([pts], lambda p: Vector((sx * w, p[0], p[1])), lambda p: b.flat_uv("steel", p), MTL, (o, 0, 0))
        b.sweep(pts, [(0, hx), (0.0008, hx + 0.002), (0, hx + 0.004)], lambda p, w: Vector((sx * w, p.x, p.y)), "chrome")


def lit_panel(b, x0, x1, z0, z1, y, name, crop=None, w=0.010, d=0.010, screws=(), mat=WEAK, nx=4, nz=2, led=None):
    """クロムの枠に入った、後ろから光る絵。led を指定すると枠の内側に光る線を回す"""
    b.grid((x0, y - 0.003, z0), (x1 - x0, 0, 0), (0, 0, z1 - z0), nx, nz, b.R(name, mat, crop), mat, (0, -1, 0))
    o = 0.0
    if led:
        o = 0.005
        for mn, mx in (((x0 - o, z0 - o), (x1 + o, z0)), ((x0 - o, z1), (x1 + o, z1 + o)), ((x0 - o, z0), (x0, z1)), ((x1, z0), (x1 + o, z1))):
            b.cube((mn[0], y - 0.0065, mn[1]), (mx[0], y + 0.001, mx[1]), led, 0, mat=GLOW, skip=("y+",))
    b.frame(x0 - o, x1 + o, z0 - o, z1 + o, y, w, d, "chrome", min(0.003, w * 0.3))
    for x, z in screws:
        b.screw((x, y - d, z), (0, -1, 0), 0.0034, "steel")


def belly_panel(b):
    """下の光る絵。art は 1080 × 800（ほかの大きさなら crop で合わせる）"""
    y = BELLY
    b.grid((-IX, y, 0.222), (2 * IX, 0, 0), (0, 0, 0.420), 4, 4, "coat", MTL, (0, -1, 0))
    x, z0, z1 = 0.262, 0.240, 0.618
    s = [(q * (x + 0.012), z) for q in (-1, 1) for z in (z0 + 0.02, (z0 + z1) / 2, z1 - 0.02)]
    lit_panel(b, -x, x, z0, z1, y, "belly", (0, 0.013, 1, 0.987), 0.013, 0.012, s, nz=4, led="led")


def deck_shell(b, top_uv="deck", nose="nose"):
    """操作盤の下・鼻先・上の斜めの面。上の面の座標（x = 横、y = 奥へ、z = 外へ）を返す"""
    y0 = -0.450
    b.grid((-IX, BELLY, 0.641), (2 * IX, 0, 0), (0, y0 - BELLY, 0.134), 4, 2, "plastic", MTL, (0, -1, -1))
    b.grid((-IX, y0, 0.775), (2 * IX, 0, 0), (0, 0, 0.056), 4, 1, nose, ART, (0, -1, 0))
    b.rail(-IX, IX, y0, 0.7755, 0.005, "chrome", 8, 90, 300)
    b.rail(-IX, IX, y0 + 0.0015, 0.8315, 0.0055, "chrome", 8, 50, 240)
    m, L = slope((y0, 0.834), (-0.258, 0.962))
    if top_uv:
        b.at(m, lambda: b.grid((-IX, 0, 0), (2 * IX, 0, 0), (0, L, 0), 8, 3, top_uv, ART, (0, 0, 1)))
    b.rail(-IX, IX, FACE, 0.963, 0.004, "chrome", 6, 90, 270)
    return m, L


def neon_edges(b, z0=0.980, z1=1.462):
    """盤面の左右の縁を上下に走る光の線"""
    for sx, nm in ((-1, "led_pink"), (1, "led_cyan")):
        x = sx * (IX - 0.0075)
        b.cube((x - 0.0045, FACE - 0.007, z0), (x + 0.0045, FACE + 0.001, z1), nm, 0.0015, mat=GLOW, skip=("y+",))
        for q in (z0 - 0.005, z1 + 0.005):
            b.cube((x - 0.006, FACE - 0.009, q - 0.005), (x + 0.006, FACE + 0.001, q + 0.005), "chrome", 0.0015)


def header(b, crop=(0, 0.04, 1, 0.96)):
    # 看板の下の斜めの面（スピーカーの網が 2 つと、手元を照らす灯り）
    m, L = slope((HEAD, 1.536), (FACE, 1.474))

    def under():
        b.grid((-IX, 0, 0), (2 * IX, 0, 0), (0, L, 0), 4, 1, "coat", MTL, (0, 0, -1))
        r = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
        for x in (-0.185, 0.185):
            b.grid((x - 0.070, 0.020, -0.0012), (0.140, 0, 0), (0, 0.048, 0), 1, 1, "mesh", MTL, (0, 0, -1))
            b.at(r, lambda: b.frame(x - 0.070, x + 0.070, 0.020, 0.068, 0, 0.006, 0.005, "alu", 0.0015))
        b.grid((-0.085, 0.034, -0.0030), (0.170, 0, 0), (0, 0.018, 0), 1, 1, "led", GLOW, (0, 0, -1))
        b.at(r, lambda: b.frame(-0.085, 0.085, 0.034, 0.052, 0, 0.005, 0.005, "chrome", 0.0015))
    b.at(m, under)
    y = HEAD
    b.grid((-IX, y, 1.534), (2 * IX, 0, 0), (0, 0, 0.232), 2, 2, "coat", MTL, (0, -1, 0))
    s = [(q * 0.279, z) for q in (-1, 1) for z in (1.575, 1.650, 1.725)]
    lit_panel(b, -0.262, 0.262, 1.546, 1.756, y, "marquee", crop, 0.012, 0.013, s, mat=WEAK, led="led")
    b.grid((-IX, y, 1.766), (2 * IX, 0, 0), (0, 0.035, 0.012), 2, 1, "coat", MTL, (0, -1, 1))
    b.grid((-IX, -0.285, 1.778), (2 * IX, 0, 0), (0, BACK + 0.285, 0), 2, 2, "coat", MTL, (0, 0, 1))


def roof(b):
    # 天板の上: 放熱の網と、店の人を呼ぶ塔型のランプ
    z = 1.778
    b.cube((-0.150, 0.010, z - 0.0005), (0.150, 0.190, z + 0.0055), "graphite", 0.002)
    b.grid((-0.140, 0.020, z + 0.0068), (0.280, 0, 0), (0, 0.160, 0), 2, 1, "vent", MTL, (0, 0, 1), tile=True)
    for x in (-0.144, 0.144):
        for y in (0.016, 0.184):
            b.screw((x, y, z + 0.0055), (0, 0, 1), 0.0035, "steel")
    up = Matrix.Identity(3)
    c = (0, -0.190, z)
    b.lathe(c, up, [(0.050, 0), (0.050, 0.005), (0.047, 0.008), (0.035, 0.008), (0.033, 0.011), (0.033, 0.030), (0.030, 0.032)], "chrome", 28)
    for z0, nm in ((0.032, "lamp"), (0.072, "lamp_red")):
        b.lathe(c, up, [(0.0290, z0), (0.0295, z0 + 0.002), (0.0295, z0 + 0.034), (0.0290, z0 + 0.036)], nm, 28, GLOW)
        b.lathe(c, up, [(0.0290, z0 + 0.036), (0.0315, z0 + 0.0365), (0.0315, z0 + 0.0395), (0.0290, z0 + 0.040)], "chrome", 28)
    b.lathe(c, up, [(0.0315, 0.112), (0.0315, 0.116), (0.0280, 0.122), (0.0180, 0.126), (0.0001, 0.127)], "chrome", 28)


def back(b):
    y = BACK
    b.grid((-IX, y, 0.045), (2 * IX, 0, 0), (0, 0, 1.733), 3, 8, "plastic", MTL, (0, 1, 0), tile=True)
    b.cube((-0.245, y - 0.002, 0.12), (0.245, y + 0.006, 0.86), "coat", 0.002)
    b.cube((-0.245, y - 0.002, 0.93), (0.245, y + 0.006, 1.70), "coat", 0.002)
    for z in (0.22, 1.50):
        b.at(Matrix.Rotation(math.pi, 4, "Z"), lambda: b.frame(-0.15, 0.15, z, z + 0.12, -y - 0.006, 0.009, 0.004, "steel", 0.001))
        b.grid((-0.15, y + 0.0078, z), (0.30, 0, 0), (0, 0, 0.12), 1, 1, "vent", MTL, (0, 1, 0))
    for z in (0.55, 1.28):
        b.cyl((0.21, y + 0.008, z), "Y", 0.011, 0.012, "chrome", 12)
    b.cube((-0.270, y - 0.002, 0.065), (-0.200, y + 0.008, 0.105), "dark", 0.002)
    b.grid((0.08, y + 0.0078, 0.40), (0.09, 0, 0), (0, 0, 0.09), 1, 1, tuple(b.R("plate_serial", MTL)[i] for i in (2, 1, 0, 3)), MTL, (0, 1, 0))
    b.grid((-IX, -0.270, 0.050), (2 * IX, 0, 0), (0, 0.50, 0), 1, 1, "wood", MTL, (0, 0, -1))


def body_dry(c, n):
    """雪も雨の濡れも乗せない面: 看板の下に入る上向きの面（操作盤・受け皿・台の中）"""
    return n.z > 0.05 and abs(c.x) < IX + 0.001 and c.z < 1.52


# 当たり判定の箱
BOUNDS = [((-SX, -0.315, 0.0), (SX, 0.250, 0.640)), ((-SX, -0.465, 0.640), (SX, 0.250, 0.900)), ((-SX, -0.275, 0.900), (SX, 0.250, 1.500)), ((-SX, -0.335, 1.500), (SX, 0.250, 1.790)),
          ((-0.215, -0.400, 0.100), (0.215, -0.300, 0.150))]
# 手元と盤面を照らす灯り（看板の下）。雪よけで自然光を受けない面が昼に沈む分を補う。(強さ, 点ける時)
LED = dict(pos=(0.0, -0.40, 1.46), color=(1.0, 0.95, 0.90), falloff=0.9, exponent=2.0, leds=[(0.35, range(24)), (1.2, range(7, 19)), (2.4, range(10, 17))])
