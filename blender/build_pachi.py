# -*- coding: utf-8 -*-
# パチンコ「NOVA DROP」の台と、動く部品（玉・風車・電チューの羽根・アタッカーの扉・ハンドル）を作って書き出す
# 使い方: blender -b --python-exit-code 1 --python build_pachi.py [-- 書き出し先]
# 台の正面は -Y、原点は床の中心。寸法は 1 単位 1 m
# 盤面の並び（釘・入賞口）は shared/pachi_board.lua が正本。tex/pachi_board.json で受け取る
import bpy, json, math, os, random, sys
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import common
from common import add_bounds, convert_obj_to_drawable
import kit
from kit import ART, GLASS, GLOW, MTL, B3, finish, mk, reflect
import cabinet as cab
from cabinet import FACE, FRONT, IX, ON_FACE, WEAK

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "stream")
BLEND = os.path.join(OUT if ARGS else HERE, "ta_pachi.blend")
kit.UV = json.load(open(os.path.join(HERE, "tex", "pachi_uv.json"), encoding="utf-8"))
BD = json.load(open(os.path.join(HERE, "tex", "pachi_board.json"), encoding="utf-8"))
BOARD = 5
kit.SHEET[WEAK], kit.SHEET[BOARD] = "glow", "board"
common.reset_scene()
random.seed(7)
UP = Matrix.Identity(3)

PX = 0.00075                              # 盤面の 1 px
CZ = 1.250                                # 盤面の中心の高さ
BY = -0.2285                              # 盤面の板の表
NAIL = -0.2455                            # 釘の頭の先
CUP = -0.2425                             # 入賞口の前の面
LCD_Y = -0.205                            # 液晶の面
HX, HZ = 0.206, 0.2085                    # 盤面の窓（半分）
X = lambda x: (x - BD["cx"]) * PX
Z = lambda y: CZ - (y - BD["cy"]) * PX
Q = lambda x, y: (X(x), Z(y))
P3 = lambda p, w: Vector((p[0], w, p[1]))  # sweep の (x, z) と奥行き
LCD = (170, 132, 390, 258)                # 液晶の見える範囲（px）
BODY = [(158, 269), (157, 121), (280, 101.5), (403, 121), (402, 269)]  # 液晶のまわりの飾りの外形
ATK = (350, 461, 446, 475.5)              # アタッカーの口
OUTM = (246, 528, 314, 545)               # アウト口
HINGE = [(427, 398), (445, 398)]          # 電チューの羽根の軸
HANDLE = (0.215, -0.440, 0.715)
TRAY = (-0.262, 0.085, 0.066, 0.200)      # 上皿の口（操作盤の斜面の上の x0, x1, s0, s1）
TRAY_D = 0.030
PUSH, LEND, RET = (0.165, 0.118), (0.246, 0.146), (0.246, 0.090)
NUM = {"hits": (-0.195, -0.135, "t_hits"), "balls": (-0.055, 0.055, "t_balls"), "spins": (0.135, 0.205, "t_spins")}
NUM_Z = (0.974, 1.006)
LENS_W, LENS_H = 0.040, 0.066
LENS = [(sx * 0.2475, 1.085 + i * 0.082, n) for sx in (-1, 1) for i, n in enumerate(("lens_b", "lens_v", "lens_p", "lens_v", "lens_b"))]
DECK = None


def wall(b, path, yf, t, name, yb=BY, closed=True, mat=MTL):
    """線に沿って立つ帯（内側の壁・前の縁・外側の壁）"""
    b.sweep(path, [(0, yb), (0, yf), (t, yf), (t, yb)], P3, name, mat, closed)


def well(b, r, yf, yb, name="dark"):
    """px の長方形の口の、奥へ続く壁と突き当たり"""
    x0, x1, z0, z1 = X(r[0]), X(r[2]), Z(r[3]), Z(r[1])
    d = yb - yf
    for o, ex, ey, n in (((x0, yf, z1), (x1 - x0, 0, 0), (0, d, 0), (0, 0, -1)), ((x0, yf, z0), (x1 - x0, 0, 0), (0, d, 0), (0, 0, 1)),
                         ((x0, yf, z0), (0, d, 0), (0, 0, z1 - z0), (1, 0, 0)), ((x1, yf, z0), (0, d, 0), (0, 0, z1 - z0), (-1, 0, 0)), ((x0, yb, z0), (x1 - x0, 0, 0), (0, 0, z1 - z0), (0, -1, 0))):
        b.grid(o, ex, ey, 1, 1, name, MTL, n)


def rect(r):
    return [Q(r[0], r[1]), Q(r[2], r[1]), Q(r[2], r[3]), Q(r[0], r[3])]


def cup(b, pts, plate, lab):
    """上の開いた受け口。pts は左上から左右の壁と底を回る px の列、lab は札の範囲"""
    o = [Q(*p) for p in pts]
    c = Vector((sum(p[0] for p in o) / len(o), sum(p[1] for p in o) / len(o)))
    inn = [tuple(Vector(p) + (c - Vector(p)).normalized() * 0.0009) for p in o]
    b.sweep(o, [(0, CUP), (0, BY)], P3, "chrome", closed=False)
    b.sweep(inn, [(0, BY), (0, CUP)], P3, "dark", closed=False)
    u = b.R("chrome", MTL)
    b.poly([o], lambda p: P3(p, CUP), lambda p: b.flat_uv("chrome", p), MTL, (0, -1, 0))
    b.poly([o], lambda p: P3(p, BY - 0.0003), lambda p: b.flat_uv("dark", p), MTL, (0, -1, 0))
    b.rail(o[0][0], o[-1][0], CUP, o[0][1], 0.0009, "chrome", 6)
    b.grid((X(lab[0]), CUP - 0.0004, Z(lab[3])), (X(lab[2]) - X(lab[0]), 0, 0), (0, 0, Z(lab[1]) - Z(lab[3])), 1, 1, plate, WEAK, (0, -1, 0))


def arc(r, a0, a1, n):
    """盤面の中心からの円弧（角度は右が 0 度、下へ回る）。r は数か、角度の関数"""
    f = r if callable(r) else lambda a: r
    return [Q(BD["cx"] + f(a) * math.cos(math.radians(a)), BD["cy"] + f(a) * math.sin(math.radians(a))) for a in (a0 + (a1 - a0) * i / n for i in range(n + 1))]


# --- 動く部品（原点は回る軸の、盤面の上の点） --------------------------------
def ball(b, c=(0, 0, 0), seg=12, ring=5, d=(0, -1, 0), cut=1.0):
    r = BD["ballR"] * PX
    m = Vector(d).to_track_quat("Z", "Y").to_matrix()
    lo = -math.pi / 2 if cut >= 1 else -math.pi / 2 + math.pi * (1 - cut)
    b.lathe(c, m, [(max(1e-5, r * math.cos(a)), r * math.sin(a)) for a in (lo + (math.pi / 2 - lo) * i / ring for i in range(ring + 1))], "chrome", seg)


def windmill(b):
    d = Matrix.Rotation(2 * math.pi / 5, 4, "Y")
    m = Matrix.Identity(4)
    for i in range(5):
        def blade():
            pts = [(-0.0008, 0.0015), (0.0010, 0.0015), (0.0030, 0.0068), (0.0014, 0.0076), (-0.0006, 0.0058)]
            b.poly([pts], lambda p: P3(p, -0.0150), lambda p: b.flat_uv("led_cyan", p, WEAK), WEAK, (0, -1, 0))
            b.sweep(pts, [(0, -0.0150), (0, -0.0020)], P3, "led_cyan", WEAK)
        b.at(m, blade)
        m = m @ d
    b.lathe((0, 0, 0), FRONT, [(0.0026, 0), (0.0026, 0.0158), (0.0019, 0.0168), (0.00001, 0.0170)], "chrome", 10)


def wing(b):
    pts = [(-0.0011, -0.0012), (0.0011, -0.0012), (0.0013, 0.0060), (0.0004, 0.0092), (-0.0004, 0.0092), (-0.0013, 0.0060)]
    b.poly([pts], lambda p: P3(p, -0.0145), lambda p: b.flat_uv("led_pink", p, WEAK), WEAK, (0, -1, 0))
    b.sweep(pts, [(0, -0.0145), (0, -0.0010)], P3, "led_pink", WEAK)
    b.lathe((0, 0, 0), FRONT, [(0.0016, 0.0140), (0.0016, 0.0152), (0.00001, 0.0158)], "chrome", 8)


def door(b):
    w, h = X(ATK[2]) - X(ATK[0]) - 0.0006, (ATK[3] - ATK[1]) * PX - 0.0004
    b.cube((-w / 2, -0.0004, 0), (w / 2, 0.0012, h), "chrome", 0.0002)
    b.grid((-w / 2 + 0.0006, -0.0006, 0.0005), (w - 0.0012, 0, 0), (0, 0, h - 0.0010), 1, 1, "p_door", WEAK, (0, -1, 0))


def handle(b):
    """ハンドル。軸は手前（-Y）向き。止まっているとき指掛けの 1 つが左上に来る"""
    b.lathe((0, 0, 0), FRONT, [(0.0300, 0.004), (0.0300, 0.012), (0.0330, 0.016)], "rubber", 28)
    b.lathe((0, 0, 0), FRONT, [(0.0330, 0.016), (0.0375, 0.018), (0.0385, 0.022), (0.0385, 0.034), (0.0370, 0.038), (0.0330, 0.0395)], "chrome", 36)
    b.lathe((0, 0, 0), FRONT, [(0.0330, 0.0395), (0.0325, 0.044), (0.0290, 0.053), (0.0220, 0.0595), (0.0125, 0.0632), (0.0115, 0.0620)], "coat", 32)
    b.lathe((0, 0, 0), FRONT, [(0.0115, 0.0620), (0.0100, 0.0640), (0.0050, 0.0655), (0.00001, 0.0660)], "chrome", 24)
    for a in (130, 40, -45):
        m = Matrix.Rotation(-math.radians(a), 4, "Y")

        def fin():
            pts = [(0.034, -0.0085), (0.0440, -0.0050), (0.0510, 0.0000), (0.0520, 0.0035), (0.0490, 0.0058), (0.0420, 0.0060), (0.034, 0.0085)]
            b.poly([pts], lambda p: P3(p, -0.0355), lambda p: b.flat_uv("chrome", p), MTL, (0, -1, 0))
            b.poly([pts], lambda p: P3(p, -0.0205), lambda p: b.flat_uv("chrome", p), MTL, (0, 1, 0))
            b.sweep(pts, [(0, -0.0355), (0.0007, -0.0340), (0.0007, -0.0220), (0, -0.0205)], P3, "chrome")
        b.at(m, fin)


def heap(b):
    """上皿にたまった玉（操作盤の斜面の座標。玉の面は水平になる）"""
    x0, x1, s0, s1 = TRAY
    m = DECK.to_3x3()
    down = m.inverted() @ Vector((0, 1, 0))   # 水平に奥へ
    g = m.inverted() @ Vector((0, -0.35, 0.94))
    p0 = Vector((0, s0 + 0.004, 0.004))
    r = BD["ballR"] * PX
    e = down.normalized()
    b.grid(p0 + Vector((x0 + 0.004, 0, 0)) - g * r * 0.9, (x1 - x0 - 0.008, 0, 0), e * 0.044, 8, 2, "steel", MTL, g)
    for j in range(5):
        n = int((x1 - x0 - 0.012) / (2 * r))
        for i in range(n):
            x = x0 + 0.006 + r + i * 2 * r + (r if j % 2 else 0) * 0.98
            if x > x1 - r - 0.004:
                continue
            h = random.uniform(-0.0016, 0.0016)
            ball(b, Vector((x + random.uniform(-.0004, .0004), 0, 0)) + p0 + e * (r + j * 0.0092) + g * (h - 0.0008 * j), 8, 3, g, 0.55)
    for _ in range(26):  # 上に乗った玉
        ball(b, Vector((random.uniform(x0 + 0.02, x1 - 0.02), 0, 0)) + p0 + e * random.uniform(0.012, 0.034) + g * 0.0075, 8, 4, g, 0.7)


# --- 台 -----------------------------------------------------------------------
def deck_parts(b):
    global DECK
    m, L = cab.deck_shell(b, None)
    DECK = m
    x0, x1, s0, s1 = TRAY
    c = 0.018
    hole = [(x0 + c, s0), (x1 - c, s0), (x1 - c * .3, s0 + c * .3), (x1, s0 + c), (x1, s1 - c), (x1 - c * .3, s1 - c * .3), (x1 - c, s1), (x0 + c, s1), (x0 + c * .3, s1 - c * .3), (x0, s1 - c), (x0, s0 + c), (x0 + c * .3, s0 + c * .3)]
    S3 = lambda p, w: Vector((p[0], p[1], w))

    def f():
        u0, v0, u1, v1 = b.R("deck", ART)
        b.poly([[(-IX, 0), (IX, 0), (IX, L), (-IX, L)], hole], lambda p: S3(p, 0), lambda p: (u0 + (u1 - u0) * (p[0] + IX) / (2 * IX), v0 + (v1 - v0) * p[1] / L), ART, (0, 0, 1))
        # 上皿: 丸い縁と、内側の壁・底
        b.sweep(hole, [(0.0090, 0.0), (0.0085, 0.0085), (0.0060, 0.0115), (0.0025, 0.0115), (0, 0.0090), (0, -TRAY_D)][::-1], S3, "chrome")
        b.poly([hole], lambda p: S3(p, -TRAY_D), lambda p: b.flat_uv("steel", p), MTL, (0, 0, 1))
        for i in range(7):  # 底の溝
            s = s0 + 0.016 + i * (s1 - s0 - 0.032) / 6
            b.cube((x0 + 0.014, s - 0.0018, -TRAY_D), (x1 - 0.014, s + 0.0018, -TRAY_D + 0.0016), "alu", 0.0007, skip=("z-",))
        # 払い出し口（奥の壁）
        b.cube((-0.125, s1 - 0.004, -0.024), (-0.055, s1 + 0.001, -0.003), "dark", 0.001)
        b.cube((-0.129, s1 - 0.0050, -0.003), (-0.051, s1 + 0.001, 0.0005), "chrome", 0.0008)
        # チャンスボタン
        x, s = PUSH
        b.lathe((x, s, 0), UP, [(0.0480, -0.001), (0.0480, 0.004), (0.0455, 0.0075), (0.0400, 0.0085), (0.0375, 0.0060), (0.0370, 0.002)], "chrome", 40)
        b.lathe((x, s, 0), UP, [(0.0370, 0.002), (0.0365, 0.0045), (0.0355, 0.002)], "led_rose", 36, GLOW)
        b.cyl((x, s, 0.0080), "Z", 0.0350, 0.0150, "btn_push", 36, WEAK, bev=0.0040, ends=(0, 1))
        # 球貸・返却
        for (x, s), n in ((LEND, "btn_lend"), (RET, "btn_ret")):
            b.lathe((x, s, 0), UP, [(0.0200, -0.001), (0.0200, 0.003), (0.0185, 0.0050), (0.0155, 0.0050), (0.0148, 0.001)], "chrome", 26)
            b.cyl((x, s, 0.0040), "Z", 0.0142, 0.0080, n, 24, WEAK, bev=0.0016, ends=(0, 1))
        for x in (0.108, 0.278):
            for s in (0.040, 0.205):
                b.screw((x, s, 0), (0, 0, 1), 0.0034, "steel")
    b.at(m, f)
    # ハンドルの台座
    hx, hy, hz = HANDLE
    b.cube((hx - 0.060, -0.305, hz - 0.052), (hx + 0.060, hy + 0.004, hz + 0.056), "coat", 0.008, 2, skip=("y+",))
    b.lathe((hx, hy + 0.004, hz), FRONT, [(0.0440, 0), (0.0440, 0.003), (0.0415, 0.006), (0.0310, 0.006), (0.0300, 0.010)], "chrome", 36)
    for sx in (-1, 1):
        for q in (-0.042, 0.046):
            b.screw((hx + sx * 0.050, hy + 0.004, hz + q), (0, -1, 0), 0.0032, "steel")
    b.lathe((-0.150, -0.452, 0.803), FRONT, [(0.0095, 0), (0.0095, 0.002), (0.0080, 0.0035), (0.0001, 0.0035)], "chrome", 16)  # 扉の錠


def face(b):
    """盤面のまわりの面: 窓・数字の窓・左右のランプ"""
    y = FACE
    u0, v0, u1, v1 = b.R("coat", MTL)
    z0, z1 = 0.962, 1.478
    outer = [(-IX, z0), (IX, z0), (IX, z1), (-IX, z1)]
    a, c = CZ - HZ, CZ + HZ
    hole = [(-HX, a), (-HX, c), (HX, c), (HX, a)]
    b.poly([outer, hole], lambda p: P3(p, y), lambda p: (u0 + (u1 - u0) * (p[0] + IX) / (2 * IX), v0 + (v1 - v0) * (p[1] - z0) / (z1 - z0)), MTL, (0, -1, 0))
    b.frame(-HX, HX, a, c, y, 0.011, 0.011, "chrome", 0.004)
    for o, ex, n in (((-HX, y, c), (2 * HX, 0, 0), (0, 0, -1)), ((-HX, y, a), (2 * HX, 0, 0), (0, 0, 1)), ((-HX, y, a), (0, 0, 2 * HZ), (1, 0, 0)), ((HX, y, a), (0, 0, 2 * HZ), (-1, 0, 0))):
        b.grid(o, ex, (0, BY - y, 0), 4, 1, "graphite", MTL, n)
    b.grid((-HX, y + 0.002, a), (2 * HX, 0, 0), (0, 0, 2 * HZ), 1, 1, "mirror", GLASS, (0, -1, 0))
    # 数字の窓
    for wa, wb, nm in NUM.values():
        b.grid((wa, y - 0.001, NUM_Z[0]), (wb - wa, 0, 0), (0, 0, NUM_Z[1] - NUM_Z[0]), 1, 1, "window", GLOW, (0, -1, 0))
        b.frame(wa, wb, NUM_Z[0], NUM_Z[1], y, 0.0035, 0.006, "alu", 0.0012)
        c0 = (wa + wb) / 2
        b.grid((c0 - 0.030, y - 0.0012, 1.0125), (0.060, 0, 0), (0, 0, 0.0131), 1, 1, nm, WEAK, (0, -1, 0))
    # スピーカーの網（数字の窓の間）
    for x in (-0.095, 0.095):
        b.grid((x - 0.026, y - 0.0012, 0.978), (0.052, 0, 0), (0, 0, 0.036), 1, 1, "mesh", MTL, (0, -1, 0))
        b.frame(x - 0.026, x + 0.026, 0.978, 1.014, y, 0.004, 0.005, "chrome", 0.0015)
    # 左右のランプ（斜めの平行四辺形。左右で対称）
    for x, z, n in LENS:
        w, h, k = LENS_W / 2, LENS_H / 2, 0.009 * (1 if x > 0 else -1)
        ps = [(x - w, z - h - k), (x + w, z - h + k), (x + w, z + h + k), (x - w, z + h - k)]
        lu0, lv0, lu1, lv1 = b.R(n, WEAK)
        b.poly([ps], lambda p: P3(p, y - 0.0045), lambda p: (lu0 + (lu1 - lu0) * (p[0] - x + w) / (2 * w), lv0 + (lv1 - lv0) * (p[1] - z + h + abs(k)) / (2 * h + 2 * abs(k))), WEAK, (0, -1, 0))
        b.sweep(ps, [(0, y), (0, y - 0.007), (0.0012, y - 0.0085), (0.0035, y - 0.0085), (0.0045, y - 0.007), (0.0045, y)], P3, "chrome")
    cab.neon_edges(b, 0.985, 1.458)


def board(b):
    """盤面: 板・レール・釘・役物・入賞口"""
    h = 0.209
    u0, v0, u1, v1 = b.R("board", BOARD)
    half = [(-HX, CZ - HZ), (HX, CZ - HZ), (HX, CZ + HZ), (-HX, CZ + HZ)]
    inner = [tuple(Vector(Q(*p)) * 1 + (Vector(Q(280, 195)) - Vector(Q(*p))).normalized() * 0.003) for p in BODY]
    b.poly([half, inner, rect(ATK), rect(OUTM)], lambda p: P3(p, BY), lambda p: (u0 + (u1 - u0) * (p[0] + h) / (2 * h), v0 + (v1 - v0) * (p[1] - CZ + h) / (2 * h)), BOARD, (0, -1, 0))
    # 外レールと、外側の発射レーン（200 度の所で盤面へ入る）
    t = 2.2 * PX
    wall(b, arc(BD["wall"], 204, 556, 88), -0.2475, t, "chrome", closed=False)
    lane = lambda a: 273 if a < 198 else 273 - 17 * kit.smooth((a - 198) / 14)
    wall(b, arc(lane, 108, 212, 30), -0.2475, t, "chrome", closed=False)
    wall(b, arc(BD["wall"] - 5, 150, 194, 12), -0.2440, 1.6 * PX, "alu", closed=False)  # 内側のレール
    # 返しゴム
    r = BD["rubber"]
    b.lathe((X(r["x"]), BY, Z(r["y"])), FRONT, [(r["r"] * PX, 0), (r["r"] * PX, 0.0125), (r["r"] * PX - 0.001, 0.0135), (0.0035, 0.0135)], "rubber", 18)
    b.screw((X(r["x"]), BY - 0.0133, Z(r["y"])), (0, -1, 0), 0.0038, "chrome")
    # 釘
    n = BY - NAIL
    for q in BD["nails"]:
        b.lathe((X(q["x"]), BY, Z(q["y"])), FRONT, [(0.0011, 0), (0.0011, n - 0.0032), (0.0021, n - 0.0024), (0.0021, n - 0.0012), (0.0013, n - 0.0002), (0.00001, n)], "brass", 8)
    # 液晶のまわりの飾り
    yf = -0.2445
    o = [Q(*p) for p in BODY]
    x0, x1, z0, z1 = X(LCD[0]), X(LCD[2]), Z(LCD[3]), Z(LCD[1])
    b.poly([o, rect(LCD)], lambda p: P3(p, yf), lambda p: b.flat_uv("graphite", p), MTL, (0, -1, 0))
    b.sweep(o, [(-0.0016, yf), (-0.0016, yf - 0.0014), (-0.0004, yf - 0.0020), (0.0004, yf - 0.0014), (0.0004, BY)], P3, "chrome")
    b.sweep(o, [(-0.0052, yf), (-0.0047, yf - 0.0016), (-0.0035, yf - 0.0020), (-0.0024, yf - 0.0016), (-0.0020, yf)], P3, "led_cyan", GLOW)
    b.frame(x0, x1, z0, z1, yf, 0.0030, 0.0030, "chrome", 0.001)
    well(b, LCD, yf, LCD_Y + 0.0001, "graphite")
    b.grid((x0, LCD_Y, z0), (x1 - x0, 0, 0), (0, 0, z1 - z0), 1, 1, b.R("lcd_idle", WEAK, (0, 0, 1, 1)), WEAK, (0, -1, 0))
    b.grid((-0.0270, yf - 0.0008, Z(125.5)), (0.0540, 0, 0), (0, 0, 0.0128), 1, 1, "crest", WEAK, (0, -1, 0))
    b.frame(-0.0270, 0.0270, Z(125.5), Z(125.5) + 0.0128, yf, 0.0012, 0.0022, "chrome", 0.0005)
    for sx in (-1, 1):
        b.dome((sx * 0.0420, yf, Z(122.5)), (0, -1, 0), 0.0036, 0.0030, "lens_p", WEAK, 10, 2)
        for y in (150, 195, 240):
            b.screw((sx * 0.0868, yf, Z(y)), (0, -1, 0), 0.0016, "steel")
    # 入賞口
    cup(b, [(271, 376), (271, 389), (275, 396), (285, 396), (289, 389), (289, 376)], "p_heso", (272.5, 378.5, 287.5, 389.75))
    cup(b, [(427, 400), (427, 410), (431, 417), (441, 417), (445, 410), (445, 400)], "p_denchu", (428.5, 401.5, 443.5, 412.75))
    cup(b, [(196, 458), (196, 467), (200, 473), (208, 473), (212, 467), (212, 458)], "p_general", (197.5, 459.5, 210.5, 469.25))
    # アタッカー
    ax0, ax1, az0, az1 = X(ATK[0]), X(ATK[2]), Z(ATK[3]), Z(ATK[1])
    well(b, ATK, BY, -0.200)
    b.grid((ax0 + 0.002, -0.2004, az1 - 0.0030), (ax1 - ax0 - 0.004, 0, 0), (0, 0, 0.0018), 1, 1, "led_rose", GLOW, (0, -1, 0))
    b.frame(ax0, ax1, az0, az1, BY, 0.0014, 0.0008, "chrome", 0.0003)
    b.grid((ax0, BY - 0.0012, Z(482)), (ax1 - ax0, 0, 0), (0, 0, 0.0038), 1, 1, "p_attack", WEAK, (0, -1, 0))
    for sx in (-1, 1):  # 両端の金物
        c = X(398) + sx * (ax1 - ax0 + 0.0060) / 2
        b.cube((c - 0.0016, BY - 0.0030, Z(482)), (c + 0.0016, BY, Z(459)), "chrome", 0.0006, skip=("y+",))
    # アウト口
    well(b, OUTM, BY, -0.200)
    b.frame(X(OUTM[0]), X(OUTM[2]), Z(OUTM[3]), Z(OUTM[1]), BY, 0.0016, 0.0030, "chrome", 0.0008)
    # 盤面の四隅のねじ
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.screw((sx * 0.193, BY, CZ + sz * 0.196), (0, -1, 0), 0.0050, "steel")


def machine():
    b = B3()
    cab.side_panels(b)
    cab.feet(b)
    cab.tray(b)
    cab.belly_panel(b)
    deck_parts(b)
    face(b)
    board(b)
    cab.header(b)
    cab.roof(b)
    cab.back(b)
    return b


def compact(b, mats):
    """使っている材質だけを残す（使わない材質を書き出すと、その分の描画の命令が増える）"""
    used = sorted({f.material_index for f in b.bm.faces})
    for f in b.bm.faces:
        f.material_index = used.index(f.material_index)
    return [mats[i] for i in used]


def is_dry(name, c, n):
    return True if name != "ta_pachi_machine" else cab.body_dry(c, n)


T = Matrix.Translation
machine_b = machine()
glow = lambda n, k: mk(n, "emissive.sps", {"DiffuseSampler": "ta_pachi_glow_d"}, {"emissiveMultiplier": k})
MATS = [reflect("ta_pachi_art", "ta_pachi_art", reflectivePower=0.35, specularIntensityMult=0.6), reflect("ta_pachi_mtl", "ta_pachi_mtl", reflectivePower=0.7), glow("ta_pachi_glow", 5.0),
        mk("ta_pachi_glass", "glass_env.sps", {"DiffuseSampler": "ta_pusher_glass_d", "BumpSampler": "ta_pusher_flat_n", "SpecSampler": "ta_pusher_glass_s"}, {"specularFalloffMult": 400.0, "bumpiness": 0.1}), glow("ta_pachi_glow2", 2.0),
        mk("ta_pachi_board", "emissive.sps", {"DiffuseSampler": "ta_pachi_board_d"}, {"emissiveMultiplier": 1.4})]
AT = {"windmill": [(X(w["x"]), BY, Z(w["y"])) for w in BD["windmills"]], "wing": [(X(x), BY, Z(y)) for x, y in HINGE], "door": (X(398), BY, Z(ATK[3]) + 0.0002), "handle": HANDLE}
WING = (25.0, -35.0)  # 左の羽根の角度（閉じ・開き）。右は逆

obs = [finish(machine_b, "ta_pachi_machine", MATS, is_dry, body=True)]
for nm, f in (("ball", ball), ("windmill", windmill), ("wing", wing), ("door", door), ("handle", handle)):
    b = B3()
    f(b)
    obs.append(finish(b, "ta_pachi_" + nm, compact(b, MATS), is_dry, ao=False))
b = B3()  # 上皿の玉（原点は台と同じ）
b.at(DECK, lambda: heap(b))
obs.append(finish(b, "ta_pachi_heap", compact(b, MATS), is_dry, ao=False))
b = B3()  # 遠くの台に使う、止まったままの部品のまとめ（原点は台と同じ）
for p in AT["windmill"]:
    b.at(T(p), lambda: windmill(b))
for p, s in zip(AT["wing"], (1, -1)):
    b.at(T(p) @ Matrix.Rotation(math.radians(WING[0] * s), 4, "Y"), lambda: wing(b))
b.at(T(AT["door"]), lambda: door(b))
b.at(T(AT["handle"]), lambda: handle(b))
obs.append(finish(b, "ta_pachi_still", compact(b, MATS), is_dry, ao=False))

stats = {}
for o in obs:
    c = [v.co for v in o.data.vertices]
    stats[o.name] = {"tris": len(o.data.polygons), "min": [round(min(v[i] for v in c), 4) for i in range(3)], "max": [round(max(v[i] for v in c), 4) for i in range(3)]}
# 動く部品を置く場所（client/pachi.lua の表と tests/check.js がこの値を見る）
R = lambda t: [round(v, 5) for v in t]
stats["layout"] = {"board": {"cx": BD["cx"], "cy": BD["cy"], "z": CZ, "px": PX, "ball": -0.2345}, "windmill": [R(p) for p in AT["windmill"]], "wing": [R(p) for p in AT["wing"]], "wingAngle": WING, "door": R(AT["door"]), "handle": R(HANDLE),
                   "lcd": R((X(LCD[0]), X(LCD[2]), Z(LCD[3]), Z(LCD[1]), LCD_Y)), "num": {k: R((v[0], v[1], *NUM_Z)) for k, v in NUM.items()}, "lens": [R(q[:2]) for q in LENS], "lensSize": [LENS_W, LENS_H], "face": FACE,
                   "push": R(DECK @ Vector((*PUSH, 0.0160))), "normal": R(DECK.col[2][:3])}
print(json.dumps(stats))
if ARGS:  # 見た目の確認用（Sollumz の形にする前のメッシュ）
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "raw.blend"), copy=True)

for o in obs[1:]:
    kit.crop_textures(o)
names = [o.name for o in obs]
draws = [convert_obj_to_drawable(o) for o in obs]
for d, n in zip(draws, names):
    d.name = n
kit.add_leds(draws[0], *(cab.LED[k] for k in ("pos", "color", "falloff", "exponent", "leds")))
add_bounds(draws[0], cab.BOUNDS, "METAL_SOLID_MEDIUM")
common.make_ytyp("ta_pachi", draws, {n: 80.0 if n == "ta_pachi_machine" else 60.0 if n == "ta_pachi_still" else 20.0 for n in names})
common.export(OUT)
json.dump(stats, open(os.path.join(OUT if ARGS else HERE, "pachi_stats.json"), "w", newline="\n"), indent=1)
common.save_blend(BLEND)
print("done")
