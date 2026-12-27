# -*- coding: utf-8 -*-
# コインプッシャーを Blender で組み立て、Sollumz で FiveM 用に書き出す
# 先に py -3.13 make_pusher_textures.py でテクスチャを作ってから:
#   （絵の元から作り直すときは make_pusher_art.py の頭の手順）
#   blender -b --python build_pusher.py -- [書き出し先]
#   （書き出し先を省くと ../stream と ./ta_pusher.blend。--factory-startup を付けると Sollumz の依存が読めない）
# 出力: ta_pusher_machine.ydr（筐体）, ta_pusher_plate.ydr（押し板）, ta_pusher_coin.ydr（コイン 1 枚）,
#       ta_pusher_ball_a|b|c.ydr（玉。緑・青・紫）,
#       ta_pusher_pile.ydr（遊んでいない台に置くコインの山）, ta_pusher_chair.ydr（椅子）, ta_pusher.ytyp
# 正面は -Y、原点は床の中心。盤面の寸法は pusher_layout.json（shared/pusher_field.lua から書き出したもの）を使う
import bpy, bmesh, json, math, os, random, sys
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import common
from common import add_bounds, convert_obj_to_drawable
import kit
from kit import ART, GLASS, GLOW, MTL, B3, area2, circle, finish, flat, mk, reflect, rounded, slope, smooth, spline, tube

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(ARGS[0]) if ARGS else os.path.join(os.path.dirname(HERE), "stream")
BLEND = os.path.join(OUT if ARGS else HERE, "ta_pusher.blend")
TEX = os.path.join(HERE, "tex")
os.makedirs(OUT, exist_ok=True)
UV = json.load(open(os.path.join(TEX, "pusher_uv.json"), encoding="utf-8"))
FIELD = json.load(open(os.path.join(HERE, "pusher_layout.json"), encoding="utf-8"))
G = FIELD["geo"]
kit.UV = UV
rnd = random.Random(7)

# 筐体の中の灯り（天井の内側の LED）。中の物は雪が積もらないよう自然光の値を 0 にしてあり（finish の説明）、
# そのままだと昼に暗く沈むので、外が明るい時間ほど強く光らせる。(強さ, 点ける時)
LED_POS, LED_COLOR, LED_FALLOFF, LED_EXPONENT = (0.0, -0.10, 1.58), (1.0, 0.95, 0.86), 1.0, 2.0
LEDS = [(0.4, range(24)), (1.5, range(7, 19)), (3.0, range(10, 17))]
# 椅子も全部の面を雪よけにしたので、昼だけ座った人の頭の上から弱く照らす。届くのは 1.6m まで（床は照らさない）
CHAIR_LED = dict(pos=(0.0, -0.05, 1.75), color=(1.0, 0.97, 0.93), falloff=1.6, exponent=2.0, leds=[(0.8, range(7, 19))])

common.reset_scene()

# 筐体の大きさ
SX, ST = 0.400, 0.028          # 側板の外の面と厚み
IX = SX - ST                   # 側板の内の面
BACK = G["back"]               # 奥の壁
BED, TOP = G["bed"], G["top"]
EDGE = BACK - G["edge"]        # 下の台の手前の端（模型の y）
OPEN = BACK - G["openFrom"]    # ここから手前が溝
HW, GX = G["halfW"], G["sideX"]


# ---------------------------------------------------------------------------
# 筐体
# ---------------------------------------------------------------------------
OUTLINE = rounded([(-0.395, 0.045, 0.02), (0.480, 0.045, 0.02), (0.480, 2.080, 0.05), (-0.400, 2.080, 0.03), (-0.462, 2.030, 0.03), (-0.462, 1.760, 0.02),
                   (-0.375, 1.655, 0.05), (-0.375, 1.000, 0.03), (-0.500, 0.932, 0.022), (-0.500, 0.800, 0.03), (-0.395, 0.510, 0.10)])
WINDOW = rounded([(-0.325, 1.050, 0.03), (0.225, 1.050, 0.03), (0.225, 1.600, 0.03), (-0.325, 1.600, 0.03)])


def side_panels(b):
    y0, L, z0, H = -0.505, 1.0, 0.045, 2.04
    u0, v0, u1, v1 = b.R("side", ART)
    for sx in (-1, 1):
        def uvf(p, sx=sx):
            s = (p[0] - y0) / L
            s = s if sx > 0 else 1 - s
            return (u0 + (u1 - u0) * s, v0 + (v1 - v0) * (p[1] - z0) / H)
        b.poly([OUTLINE, WINDOW], lambda p: Vector((sx * SX, p[0], p[1])), uvf, ART, (sx, 0, 0))
        m0, n0, m1, n1 = b.R("coat", MTL)
        b.poly([OUTLINE, WINDOW], lambda p: Vector((sx * IX, p[0], p[1])), lambda p: (m0 + (m1 - m0) * (p[0] + .5), n0 + (n1 - n0) * p[1] / 2.1), MTL, (-sx, 0, 0))
        # 縁の黒いモール（合板の小口に打ち込む T モール。丸くふくらむ）
        a, c = SX + 0.0015, IX - 0.0015
        prof = [(-0.003, a), (0.002, a), (0.0055, a - 0.004), (0.0075, (a + c) / 2), (0.0055, c + 0.004), (0.002, c), (-0.003, c)]
        b.sweep(OUTLINE, prof[::-1], lambda p, w: Vector((sx * w, p.x, p.y)), "rubber")
        # 窓のガラスを押さえるアルミの縁
        prof = [(0.012, SX), (0.011, SX + 0.004), (0.002, SX + 0.0045), (-0.007, SX + 0.002), (-0.009, SX - 0.004), (-0.009, IX), (0.0, IX - 0.002)]
        path = WINDOW
        rows_place = lambda p, w: Vector((sx * w, p.x, p.y))
        b.sweep(path, prof[::-1], rows_place, "alu")
        # 横のガラス
        g0, h0, g1, h1 = b.R("white", MTL)
        for dx, o in ((SX - 0.010, sx),):
            b.poly([WINDOW], lambda p: Vector((sx * dx, p[0], p[1])), lambda p: (g0 + (g1 - g0) * (p[0] + .5), h0 + (h1 - h0) * (p[1] - 1)), GLASS, (o, 0, 0))
        # 側板を留める飾りねじ
        for y, z in ((-0.350, 0.10), (0.440, 0.10), (0.440, 0.98), (-0.450, 0.88), (0.440, 1.66), (-0.425, 1.80), (-0.425, 2.00), (0.440, 2.02), (0.300, 1.62), (0.300, 1.03)):
            b.screw((sx * SX, y, z), (sx, 0, 0), 0.006, "steel")


def lower_front(b):
    # 蹴込みとアジャスター
    b.grid((-IX, -0.345, 0.030), (2 * IX, 0, 0), (0, 0, 0.075), 2, 1, "plastic", MTL, (0, -1, 0))
    b.grid((-IX, -0.385, 0.105), (2 * IX, 0, 0), (0, 0.040, 0), 2, 1, "plastic", MTL, (0, 0, -1))
    for sx in (-1, 1):
        for y in (-0.300, 0.400):
            b.cyl((sx * 0.330, y, 0.006), "Z", 0.026, 0.012, "rubber", 16, bev=0.004)
            b.cyl((sx * 0.330, y, 0.030), "Z", 0.008, 0.040, "steel", 8)
            b.cyl((sx * 0.330, y, 0.022), "Z", 0.014, 0.008, "steel", 6)
    # 前の扉（印刷した厚い板。まわりに 3mm のすき間）
    b.grid((-IX, -0.374, 0.105), (2 * IX, 0, 0), (0, 0, 0.415), 1, 1, "dark", MTL, (0, -1, 0))
    x0, x1, z0, z1, yf = -IX + 0.004, IX - 0.004, 0.110, 0.508, -0.388
    b.cube((x0, yf + 0.0016, z0), (x1, -0.374, z1), "coat", 0.004, 2)
    b.grid((x0 + 0.0045, yf, z0 + 0.0045), (x1 - x0 - 0.009, 0, 0), (0, 0, z1 - z0 - 0.009), 6, 4, "front", ART, (0, -1, 0))
    # 硬貨の扉: 鋼の枠 → 奥まった扉 → 錠・返却ボタン・返却口
    b.frame(-0.115, 0.115, 0.170, 0.440, yf, 0.016, 0.010, "steel", 0.003)
    b.cube((-0.1125, yf - 0.006, 0.1725), (0.1125, yf + 0.004, 0.4375), "plastic", 0.003, 2)
    for z in (0.215, 0.395):  # 蝶番
        b.cyl((-0.1165, yf - 0.011, z), "Z", 0.006, 0.050, "chrome", 10)
        for k in (-0.0085, 0.0085):
            b.cyl((-0.1165, yf - 0.011, z + k), "Z", 0.0064, 0.001, "dark", 10)
    for x in (-0.050, 0.050):  # 硬貨の投入の口（使わないので封の板が付く）と返却ボタン
        b.cube((x - 0.032, yf - 0.012, 0.330), (x + 0.032, yf - 0.005, 0.415), "steel", 0.002, 2)
        b.cube((x - 0.0025, yf - 0.0135, 0.350), (x + 0.0025, yf - 0.011, 0.395), "dark", 0.0008)
        b.cube((x - 0.014, yf - 0.018, 0.334), (x + 0.014, yf - 0.011, 0.346), "red", 0.002, 2)
        for q in (-0.025, 0.025):
            b.screw((x + q, yf - 0.012, 0.408), (0, -1, 0), 0.0035)
    b.frame(-0.040, 0.040, 0.205, 0.262, yf - 0.006, 0.007, 0.006, "chrome", 0.002)
    b.grid((-0.040, yf - 0.0078, 0.205), (0.080, 0, 0), (0, 0, 0.057), 1, 1, "dark", MTL, (0, -1, 0))
    b.grid((-0.040, yf - 0.0115, 0.258), (0.080, 0, 0), (0, 0.004, -0.048), 1, 1, "steel", MTL, (0, -1, 0))
    for z in (0.235, 0.305):
        b.lathe((0.088, yf - 0.006, z), Matrix(((1, 0, 0), (0, 0, -1), (0, 1, 0))), [(0.013, 0), (0.013, 0.005), (0.011, 0.007), (0.0085, 0.007), (0.0080, 0.004), (0.0001, 0.004)], "chrome", 14)
        b.cube((0.0868, yf - 0.0115, z - 0.005), (0.0892, yf - 0.0095, z + 0.005), "dark", 0)
    # 扉の四すみのねじと、注意書きの銘板
    for x in (x0 + 0.018, x1 - 0.018):
        for z in (z0 + 0.018, z1 - 0.018):
            b.screw((x, yf, z), (0, -1, 0), 0.0065, "steel")
    b.cube((0.205, yf - 0.0018, 0.255), (0.315, yf + 0.001, 0.365), "steel", 0.001)
    b.grid((0.208, yf - 0.0033, 0.258), (0.104, 0, 0), (0, 0, 0.104), 1, 1, "plate_note", MTL, (0, -1, 0))


def payout(b):
    # 払い出し口のある斜めの面。中央が開いていて、奥に落とし口、手前に受け皿
    m, L = slope((-0.385, 0.514), (-0.487, 0.796))
    ox, s0, s1 = 0.292, 0.050, 0.225

    def face():
        for mn, mx in (((-IX, 0), (IX, s0)), ((-IX, s1), (IX, L)), ((-IX, s0), (-ox, s1)), ((ox, s0), (IX, s1))):
            b.grid((mn[0], mn[1], 0), (mx[0] - mn[0], 0, 0), (0, mx[1] - mn[1], 0), 2, 1, "graphite", MTL, (0, 0, 1))
        # 開口部の縁（クロムの押し出し材）。面の座標で枠を組む
        r = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
        b.at(r, lambda: b.frame(-ox, ox, s0, s1, 0, 0.014, 0.009, "chrome", 0.003))
        b.at(r, lambda: b.frame(-ox - 0.014, ox + 0.014, s0 - 0.014, s1 + 0.014, 0, 0.005, 0.004, "coat", 0.0015))
        for x in (-ox - 0.045, ox + 0.045):
            for s in (0.024, L - 0.030):
                b.screw((x, s, 0), (0, 0, 1), 0.006, "steel")
    b.at(m, face)
    lo, hi = m @ Vector((0, s0, 0)), m @ Vector((0, s1, 0))
    # 口の中: 天井・横・奥から手前へ下る鋼の斜面
    yb = -0.240
    b.grid((-ox, hi.y, hi.z), (2 * ox, 0, 0), (0, yb - hi.y, 0.02), 4, 2, "steel", MTL, (0, 0, -1))
    b.grid((-ox, yb, lo.z + 0.040), (2 * ox, 0, 0), (0, 0, hi.z + 0.02 - lo.z - 0.040), 4, 1, "steel", MTL, (0, -1, 0))
    b.grid((-ox, lo.y, lo.z), (2 * ox, 0, 0), (0, yb - lo.y, 0.040), 6, 2, "bed", MTL, (0, 0, 1))
    for sx in (-1, 1):
        b.bm.faces.ensure_lookup_table()
        b.poly([[(lo.y, lo.z), (hi.y, hi.z), (yb, hi.z + 0.02), (yb, lo.z + 0.040)]], lambda p: Vector((sx * ox, p[0], p[1])), lambda p: b.flat_uv("steel", p), MTL, (-sx, 0, 0))
    # 口の上の明かり
    b.cube((-ox + 0.01, hi.y + 0.012, hi.z - 0.010), (ox - 0.01, hi.y + 0.026, hi.z + 0.001), "led", 0, mat=GLOW)
    # 受け皿（曲げたステンレス。手前の縁は丸めてある）
    y0, z0 = lo.y - 0.004, lo.z - 0.004
    inner = [(y0, z0 + 0.002), (y0 - 0.060, z0 - 0.016), (y0 - 0.088, z0 - 0.012), (y0 - 0.100, z0 + 0.004), (y0 - 0.106, z0 + 0.034)]
    outer = [(p[0] - 0.0005, p[1] - 0.004) for p in inner[:3]] + [(y0 - 0.104, z0 + 0.002), (y0 - 0.110, z0 + 0.034)]
    hx = ox + 0.006
    for prof, sgn, nm in ((inner, 1, "bed"), (outer, -1, "steel")):
        u0, v0, u1, v1 = b.R(nm, MTL)
        for k in range(4):
            (ya, za), (yb2, zb) = prof[k], prof[k + 1]
            n = Vector((0, zb - za, ya - yb2)) * sgn
            b.grid((-hx, ya, za), (2 * hx, 0, 0), (0, yb2 - ya, zb - za), 6, 1, (u0, v0 + (v1 - v0) * k / 4, u1, v0 + (v1 - v0) * (k + 1) / 4), MTL, n)
    b.rail(-hx, hx, y0 - 0.108, z0 + 0.036, 0.0055, "chrome", 10)
    for sx in (-1, 1):
        pts = [(y0 + 0.006, z0 + 0.046)] + [(y0 + 0.006, z0 - 0.004)] + outer[1:] + [(y0 - 0.108, z0 + 0.042), (y0 - 0.070, z0 + 0.052)]
        for w, o in ((hx + 0.004, sx), (hx, -sx)):
            b.poly([pts], lambda p: Vector((sx * w, p[0], p[1])), lambda p: b.flat_uv("steel", p), MTL, (o, 0, 0))
        b.sweep(pts, [(0, hx), (0.0008, hx + 0.002), (0, hx + 0.004)], lambda p, w: Vector((sx * w, p.x, p.y)), "chrome")
    # 受け皿を支える腕
    for x in (-0.18, 0.18):
        b.cube((x - 0.012, y0 - 0.055, z0 - 0.030), (x + 0.012, y0 + 0.012, z0 - 0.018), "steel", 0.002)


def deck(b):
    # 操作部の前の帯
    b.grid((-IX, -0.488, 0.794), (2 * IX, 0, 0), (0, 0, 0.136), 4, 1, "deckfront", ART, (0, -1, 0))
    b.rail(-IX, IX, -0.488, 0.796, 0.005, "chrome", 8, 90, 270)
    b.rail(-IX, IX, -0.4855, 0.9285, 0.006, "chrome", 6, 60, 240)
    m, L = slope((-0.485, 0.931), (-0.3655, 1.001))

    def f():
        b.grid((-IX, 0, 0), (2 * IX, 0, 0), (0, L, 0), 8, 2, "deck", ART, (0, 0, 1))
        k = 0.744 / 2080
        c = L / 2
        bx = (2080 / 2 - 330) * k
        flat = Matrix.Identity(3)
        # 光る押しボタン: 縁の輪 → すき間 → 丸い頭
        for x, nm in ((-bx, "btn_in"), (bx, "btn_out")):
            b.lathe((x, c + 0.008, 0), flat, [(0.0375, 0), (0.0375, 0.004), (0.0345, 0.0075), (0.0305, 0.0075), (0.0290, 0.003), (0.0288, 0.001)], "chrome", 24)
            b.cyl((x, c + 0.008, 0.0065), "Z", 0.0280, 0.013, nm, 24, GLOW, bev=0.004, ends=(0, 1))
        # 狙いのつまみ: 座 → 滑り止めの付いた胴 → 上の面と指針
        b.lathe((0, c, 0), flat, [(0.040, 0), (0.040, 0.003), (0.037, 0.005), (0.034, 0.005)], "chrome", 28)
        seg = 48
        prof = [(0.0335, 0.003), (0.0335, 0.007), (0.0300, 0.012), (0.0285, 0.028), (0.0260, 0.0315), (0.0205, 0.0325), (0.0200, 0.0310), (0.0001, 0.0310)]
        u0, v0, u1, v1 = b.R("plastic", MTL)
        rows = [[b.bm.verts.new(Vector((0, c, 0)) + Vector((math.sin(2 * math.pi * j / seg), math.cos(2 * math.pi * j / seg), 0)) * (r - (0.0014 if i in (2, 3) and j % 2 else 0)) + Vector((0, 0, h))) for j in range(seg)] for i, (r, h) in enumerate(prof)]
        for i in range(len(prof) - 1):
            nm = "chrome" if i in (4, 5) else "alu" if i == 6 else "plastic"
            u0, v0, u1, v1 = b.R(nm, MTL)
            for j in range(seg):
                fc = b.bm.faces.new((rows[i][j], rows[i + 1][j], rows[i + 1][(j + 1) % seg], rows[i][(j + 1) % seg]))
                fc.material_index = MTL
                for lp, (s, t) in zip(fc.loops, ((j, i), (j, i + 1), (j + 1, i + 1), (j + 1, i))):
                    if i == 6:
                        q = lp.vert.co - Vector((0, c, 0))
                        lp[b.uv].uv = ((u0 + u1) / 2 + q.x * 20 * (u1 - u0), (v0 + v1) / 2 + q.y * 20 * (v1 - v0))
                    else:
                        lp[b.uv].uv = (u0 + (u1 - u0) * s / seg, v0 + (v1 - v0) * t / 7)
        b.cube((-0.0016, c + 0.006, 0.0308), (0.0016, c + 0.0190, 0.0322), "white", 0.0004)
        # メダルの投入口: 鋳物の座に、縦の細い口と受けの溝
        cx = (2080 / 2 - 690) * k
        for x in (-cx, cx):
            y = c + 0.006
            b.cube((x - 0.019, y - 0.030, -0.001), (x + 0.019, y + 0.030, 0.004), "chrome", 0.0025, 2)
            b.cube((x - 0.010, y - 0.024, 0.003), (x + 0.010, y + 0.024, 0.0150), "steel", 0.003, 2)
            b.cube((x - 0.0022, y - 0.0200, 0.0140), (x + 0.0022, y + 0.0205, 0.0162), "dark", 0)
            for q in (-1, 1):
                for e in (-1, 1):
                    b.screw((x + q * 0.0145, y + e * 0.0245, 0.004), (0, 0, 1), 0.0026)
        for x in (-IX + 0.016, IX - 0.016):
            for s in (0.022, L - 0.022):
                b.screw((x, s, 0), (0, 0, 1), 0.0045, "steel")
    b.at(m, f)


def front_glass(b):
    # 前のガラス扉（アルミの枠）。左に蝶番、右に錠
    y = -0.3560
    x0, x1, z0, z1 = -IX + 0.026, IX - 0.026, 1.026, 1.622
    b.frame(x0, x1, z0, z1, y, 0.024, 0.016, "alu", 0.004)
    b.frame(x0 + 0.0018, x1 - 0.0018, z0 + 0.0018, z1 - 0.0018, y - 0.001, 0.005, 0.0185, "rubber", 0.0015)
    b.frame(x0, x1, z0, z1, y, 0.024, 0.006, "coat", 0.001, out=1)
    b.grid((x0, y - 0.006, z0), (x1 - x0, 0, 0), (0, 0, z1 - z0), 1, 1, "white", GLASS, (0, -1, 0))
    for z in (1.12, 1.53):
        b.cyl((-IX + 0.004, y - 0.018, z), "Z", 0.0055, 0.060, "chrome", 10)
    b.lathe((IX - 0.014, y - 0.016, 1.324), Matrix(((1, 0, 0), (0, 0, -1), (0, 1, 0))), [(0.0095, 0), (0.0095, 0.003), (0.0075, 0.0045), (0.0065, 0.0045), (0.006, 0.003), (0.0001, 0.003)], "chrome", 14)
    b.cube((IX - 0.0150, y - 0.0207, 1.3205), (IX - 0.0130, y - 0.0188, 1.3275), "dark", 0)
    # ガラスの下の内側の壁（操作部の裏）
    b.grid((-IX, -0.350, 0.80), (2 * IX, 0, 0), (0, 0, 0.202), 4, 2, "plastic", MTL, (0, 1, 0))


def header(b):
    # 看板の下の斜めの面（スピーカーの網が 2 つ）
    m, L = slope((-0.4530, 1.7560), (-0.3725, 1.6500))

    def under():
        b.grid((-IX, 0, 0), (2 * IX, 0, 0), (0, L, 0), 4, 1, "coat", MTL, (0, 0, -1))
        r = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
        for x in (-0.215, 0.215):
            b.at(Matrix.Translation((0, 0, -0.0012)), lambda: b.grid((x - 0.090, 0.030, 0), (0.180, 0, 0), (0, 0.074, 0), 1, 1, "mesh", MTL, (0, 0, -1)))
            b.at(r, lambda: b.frame(x - 0.090, x + 0.090, 0.030, 0.104, 0, 0.007, 0.005, "alu", 0.0015))
    b.at(m, under)
    # 光る看板: 黒い箱 → クロムの枠 → 白く光る線 → 絵の入った乳白の板
    y = -0.4460
    x0, x1, z0, z1 = -0.340, 0.340, 1.782, 2.010
    b.grid((-IX, y - 0.004, 1.752), (2 * IX, 0, 0), (0, 0, 0.292), 2, 2, "coat", MTL, (0, -1, 0))
    b.grid((x0, y - 0.0075, z0), (x1 - x0, 0, 0), (0, 0, z1 - z0), 4, 2, b.R("marquee", GLOW, (0, 0.11, 1, 0.89)), GLOW, (0, -1, 0))
    b.frame(x0, x1, z0, z1, y - 0.004, 0.004, 0.010, "coat", 0.001)
    for mn, mx in (((x0 - 0.010, z0 - 0.010), (x1 + 0.010, z0 - 0.004)), ((x0 - 0.010, z1 + 0.004), (x1 + 0.010, z1 + 0.010)),
                   ((x0 - 0.010, z0 - 0.004), (x0 - 0.004, z1 + 0.004)), ((x1 + 0.004, z0 - 0.004), (x1 + 0.010, z1 + 0.004))):
        b.cube((mn[0], y - 0.0125, mn[1]), (mx[0], y - 0.003, mx[1]), "led", 0, mat=GLOW, skip=("y+",))
    b.frame(x0 - 0.010, x1 + 0.010, z0 - 0.010, z1 + 0.010, y - 0.004, 0.014, 0.013, "chrome", 0.004)
    for x in (x0 - 0.017, x1 + 0.017):  # 絵の板を外すためのねじ
        for z in (z0 + 0.03, (z0 + z1) / 2, z1 - 0.03):
            b.screw((x, y - 0.017, z), (0, -1, 0), 0.0036, "steel")
    # 看板の上の折り返しと天板
    b.grid((-IX, y - 0.004, 2.042), (2 * IX, 0, 0), (0, 0.050, 0.034), 2, 1, "coat", MTL, (0, -1, 1))
    b.grid((-IX, -0.400, 2.076), (2 * IX, 0, 0), (0, 0.878, 0), 2, 2, "coat", MTL, (0, 0, 1))


def roof(b):
    # 天板の上: 熱を逃がす網、前の表示灯（店の人を呼ぶ・当たりを知らせる塔型のランプ）、吊り金具
    b.cube((-0.190, 0.080, 2.0755), (0.190, 0.330, 2.0815), "graphite", 0.002)
    b.grid((-0.178, 0.092, 2.0828), (0.356, 0, 0), (0, 0.226, 0), 2, 1, "vent", MTL, (0, 0, 1), tile=True)
    for x in (-0.182, 0.182):
        for y in (0.088, 0.322):
            b.screw((x, y, 2.0815), (0, 0, 1), 0.004, "steel")
    up = Matrix.Identity(3)
    c = (0, -0.300, 2.076)
    b.lathe(c, up, [(0.052, 0), (0.052, 0.005), (0.049, 0.008), (0.036, 0.008), (0.034, 0.011), (0.034, 0.022), (0.031, 0.024)], "chrome", 28)
    for z0, nm in ((0.024, "lamp"), (0.064, "lamp_red")):
        b.lathe(c, up, [(0.0300, z0), (0.0305, z0 + 0.002), (0.0305, z0 + 0.034), (0.0300, z0 + 0.036)], nm, 28, GLOW)
        b.lathe(c, up, [(0.0300, z0 + 0.036), (0.0325, z0 + 0.0365), (0.0325, z0 + 0.0395), (0.0300, z0 + 0.040)], "chrome", 28)
    b.lathe(c, up, [(0.0325, 0.104), (0.0325, 0.108), (0.0290, 0.114), (0.0180, 0.118), (0.0001, 0.119)], "chrome", 28)
    for sx in (-1, 1):
        for y in (-0.20, 0.38):
            x = sx * 0.330
            b.cube((x - 0.022, y - 0.016, 2.0755), (x + 0.022, y + 0.016, 2.0790), "steel", 0.001)
            b.lathe((x, y, 2.096), Matrix(((0, 0, 1), (1, 0, 0), (0, 1, 0))), [(0.0095, -0.004), (0.0170, -0.004), (0.0185, 0), (0.0170, 0.004), (0.0095, 0.004), (0.0080, 0), (0.0095, -0.004)], "steel", 18)


def back(b):
    y = 0.468
    b.grid((-IX, y, 0.045), (2 * IX, 0, 0), (0, 0, 2.031), 3, 8, "plastic", MTL, (0, 1, 0), tile=True)
    b.cube((-0.31, y - 0.002, 0.12), (0.31, y + 0.006, 0.94), "coat", 0.002)   # 下の点検扉
    b.cube((-0.31, y - 0.002, 1.02), (0.31, y + 0.006, 1.98), "coat", 0.002)   # 上の点検扉
    for z in (0.24, 1.72):
        b.at(Matrix.Rotation(math.pi, 4, "Z"), lambda: b.frame(-0.18, 0.18, z, z + 0.14, -y - 0.006, 0.010, 0.004, "steel", 0.001))
        b.grid((-0.18, y + 0.0078, z), (0.36, 0, 0), (0, 0, 0.14), 1, 1, "vent", MTL, (0, 1, 0))
    b.cyl((0.27, y + 0.008, 0.60), "Y", 0.012, 0.012, "chrome", 12)
    b.cyl((0.27, y + 0.008, 1.50), "Y", 0.012, 0.012, "chrome", 12)
    b.cube((-0.355, y - 0.002, 0.070), (-0.285, y + 0.008, 0.112), "dark", 0.002)
    b.grid((0.10, y + 0.0078, 0.44), (0.10, 0, 0), (0, 0, 0.10), 1, 1, tuple(b.R("plate_serial", MTL)[i] for i in (2, 1, 0, 3)), MTL, (0, 1, 0))
    b.grid((-IX, -0.34, 0.050), (2 * IX, 0, 0), (0, 0.81, 0), 1, 1, "wood", MTL, (0, 0, -1))


# ---------------------------------------------------------------------------
# ガラスの中
# ---------------------------------------------------------------------------
def chamber(b):
    ztop = 1.636
    # 奥の壁。下は押し板が通るすき間
    xs = (-HW, 0.0, HW)
    zs = (TOP + 0.006, 1.180, 1.300, 1.450, 1.620)
    u0, v0, u1, v1 = b.R("backwall", ART)
    kx, kz = (u1 - u0) / (2 * HW), (v1 - v0) / (zs[-1] - zs[0])
    for xa, xb in zip(xs, xs[1:]):
        for za, zb in zip(zs, zs[1:]):
            b.grid((xa, BACK, za), (xb - xa, 0, 0), (0, 0, zb - za), 1, 1,
                   (u0 + (xa + HW) * kx, v0 + (za - zs[0]) * kz, u0 + (xb + HW) * kx, v0 + (zb - zs[0]) * kz), ART, (0, -1, 0))
    b.grid((-IX, BACK - 0.001, 1.618), (2 * IX, 0, 0), (0, 0, ztop - 1.618), 2, 1, "coat", MTL, (0, -1, 0))
    b.cube((-HW, BACK - 0.003, TOP + 0.0035), (HW, BACK + 0.006, TOP + 0.0095), "chrome", 0.001)
    b.grid((-HW, BACK + 0.120, BED), (2 * HW, 0, 0), (0, 0, 0.040), 1, 1, "dark", MTL, (0, -1, 0))
    b.grid((-HW, BACK + 0.120, BED + 0.040), (2 * HW, 0, 0), (0, -0.120, 0), 1, 1, "dark", MTL, (0, 0, -1))
    # 横の壁。手前へ低くなり、溝の始まりで終わる
    wall = rounded([(BACK, BED), (BACK, 1.618), (0.205, 1.618, 0.03), (0.165, 1.150, 0.08), (OPEN, 1.066, 0.03), (OPEN, BED)])
    iu = b.R("inner", ART)
    for sx in (-1, 1):
        def uvf(p):
            return (iu[0] + (iu[2] - iu[0]) * (p[0] - OPEN) / 0.384, iu[1] + (iu[3] - iu[1]) * (p[1] - BED) / 0.640)
        b.poly([wall], lambda p: Vector((sx * HW, p[0], p[1])), uvf, ART, (-sx, 0, 0))
        b.poly([wall], lambda p: Vector((sx * (HW + 0.010), p[0], p[1])), uvf, ART, (sx, 0, 0))
        b.sweep(wall[1:-1], [(-0.001, HW - 0.002), (0.0025, HW - 0.0005), (0.004, HW + 0.005), (0.0025, HW + 0.0105), (-0.001, HW + 0.012)],
                lambda p, w: Vector((sx * w, p.x, p.y)), "chrome", closed=False)
        # 壁のふちに沿う水色の光の線
        nu = b.R("neon", GLOW)
        line = [Vector((BACK - 0.004, 1.600)), Vector((0.2235, 1.600)), Vector((0.1810, 1.1390)), Vector((OPEN + 0.012, 1.0580))]
        for i, (p, q) in enumerate(zip(line, line[1:])):
            def side(k, w):  # 線の角を継ぎ目なく曲げる
                a = (line[k] - line[k - 1]).normalized() if k else (line[1] - line[0]).normalized()
                c = (line[k + 1] - line[k]).normalized() if k < len(line) - 1 else a
                m = Vector((-(a + c).y, (a + c).x)).normalized()
                return line[k] + m * w / m.dot(Vector((-a.y, a.x)))
            ps = [side(i, -0.003), side(i + 1, -0.003), side(i + 1, 0.003), side(i, 0.003)]
            b.quad([(sx * (HW - 0.0012), v.x, v.y) for v in ps], [(nu[0], nu[1]), (nu[2], nu[1]), (nu[2], nu[3]), (nu[0], nu[3])], GLOW, Vector((-sx, 0, 0)))
        # 壁と側板のあいだの奥
        b.grid((sx * HW, BACK, BED), (sx * (IX - HW), 0, 0), (0, 0, ztop - BED), 1, 4, "coat", MTL, (0, -1, 0))
        # 横の棚（溝の外）。前後に長い光る帯が付く
        xa, xb = sx * HW, sx * IX
        zs = 1.010
        b.grid((xa, -0.350, zs), (xb - xa, 0, 0), (0, BACK + 0.350, 0), 1, 6, "graphite", MTL, (0, 0, 1))
        b.cube((sx * (HW + 0.034), -0.330, zs), (sx * (HW + 0.050), 0.270, zs + 0.007), "alu", 0.002)
        b.cube((sx * (HW + 0.037), -0.326, zs + 0.0060), (sx * (HW + 0.047), 0.266, zs + 0.0085), "led", 0, mat=GLOW, skip=("z-",))
        b.cube((xa - sx * 0.0018, -0.345, zs - 0.012), (xa + sx * 0.007, OPEN, zs + 0.006), "chrome", 0.0025, 2)
        # 溝: 7cm 弱の口。中は暗く落ち込み、内側のふちは丸めた金物
        gx = sx * GX
        d = 0.10
        b.grid((xa, -0.350, BED - d), (0, OPEN + 0.350, 0), (0, 0, zs - BED + d), 4, 1, "plastic", MTL, (-sx, 0, 0))
        b.grid((gx, EDGE, BED - d), (0, OPEN - EDGE, 0), (0, 0, d), 4, 1, "plastic", MTL, (sx, 0, 0))
        b.grid((gx, OPEN, BED - d), (xa - gx, 0, 0), (0, 0, d), 1, 1, "plastic", MTL, (0, -1, 0))
        b.grid((gx, -0.350, BED - d + 0.002), (xa - gx, 0, 0), (0, OPEN + 0.350, 0), 1, 3, "dark", MTL, (0, 0, 1))
        b.grid((gx, -0.350, BED - d), (0, EDGE + 0.350, 0), (0, 0, d - 0.004), 2, 1, "steel", MTL, (-sx, 0, 0))
        b.grid((gx + sx * 0.0015, -0.350, BED - d), (0, EDGE + 0.350, 0), (0, 0, d - 0.004), 2, 1, "steel", MTL, (sx, 0, 0))
        b.cube((gx - sx * 0.0014, -0.348, BED - 0.007), (gx + sx * 0.0030, EDGE, BED - 0.0035), "chrome", 0.0006)
        b.cube((gx - sx * 0.0008, EDGE + 0.002, BED - 0.006), (gx + sx * 0.0015, OPEN, BED - 0.0002), "chrome", 0.0012, 2)
    # 下の台（濃紺の硬い板）。溝の所だけ幅が狭い
    u0, v0, u1, v1 = b.R("bed", MTL)

    def bed_uv(xa, xb, ya, yb):
        return (u0 + (u1 - u0) * (xa + HW) / (2 * HW), v0 + (v1 - v0) * (ya - EDGE) / 0.56, u0 + (u1 - u0) * (xb + HW) / (2 * HW), v0 + (v1 - v0) * (yb - EDGE) / 0.56)
    b.grid((-GX, EDGE, BED), (2 * GX, 0, 0), (0, OPEN - EDGE, 0), 10, 6, bed_uv(-GX, GX, EDGE, OPEN), MTL, (0, 0, 1))
    b.grid((-HW, OPEN, BED), (2 * HW, 0, 0), (0, BACK + 0.12 - OPEN, 0), 10, 4, bed_uv(-HW, HW, OPEN, BACK + 0.12), MTL, (0, 0, 1))
    # 手前の丸い縁 → 落とし口の斜面
    b.rail(-GX, GX, EDGE, BED - 0.006, 0.006, "chrome", 5, 90, 200)
    b.grid((-GX, EDGE - 0.0055, BED - 0.072), (2 * GX, 0, 0), (0, 0, 0.065), 6, 1, "nose", ART, (0, -1, 0))
    b.grid((-GX, -0.350, 0.836), (2 * GX, 0, 0), (0, EDGE + 0.345, 0.092), 8, 3, "bed", MTL, (0, 0, 1))
    # 天井と明かり
    b.grid((-IX, -0.352, ztop), (2 * IX, 0, 0), (0, BACK + 0.352, 0), 2, 2, "coat", MTL, (0, 0, -1))
    b.cube((-0.330, -0.338, ztop - 0.016), (0.330, -0.306, ztop), "alu", 0.003)
    b.cube((-0.322, -0.333, ztop - 0.0175), (0.322, -0.311, ztop - 0.012), "led", 0, mat=GLOW, skip=("z+",))
    for sx in (-1, 1):  # 前の隅の縦の光る棒
        b.cube((sx * (IX - 0.020), -0.340, 1.020), (sx * (IX - 0.001), -0.322, ztop - 0.02), "alu", 0.003)
        ux = b.R("led", GLOW)
        b.quad([(sx * (IX - 0.0216), -0.337, 1.03), (sx * (IX - 0.0216), -0.325, 1.03), (sx * (IX - 0.0216), -0.325, ztop - 0.03), (sx * (IX - 0.0216), -0.337, ztop - 0.03)],
               [(ux[0], ux[1]), (ux[0], ux[3]), (ux[2], ux[3]), (ux[2], ux[1])], GLOW, Vector((-sx, 0, 0)))


# 「抽選まで 玉あと N 個」の札。N はゲームの中で描く（場所は client/pusher.lua の cells.need と揃える）
def next_sign(b):
    z0, z1, y = 1.274, 1.338, BACK - 0.0030
    b.cube((-0.160, y, z0), (0.160, BACK + 0.001, z1), "coat", 0.0012)
    b.frame(-0.157, 0.157, z0 + 0.003, z1 - 0.003, y + 0.0005, 0.005, 0.0055, "chrome", 0.0015)
    a, h = 1.282, 0.048
    b.grid((-0.1445, y - 0.0015, a), (0.188, 0, 0), (0, 0, h), 1, 1, "next_l", GLOW, (0, -1, 0))
    b.grid((0.0485, y - 0.0015, a), (0.036, 0, 0), (0, 0, h), 1, 1, "window", GLOW, (0, -1, 0))
    b.frame(0.0505, 0.0825, a + 0.002, a + h - 0.002, y - 0.0002, 0.002, 0.0025, "alu", 0.0006)
    b.grid((0.0890, y - 0.0015, a), (0.036, 0, 0), (0, 0, h), 1, 1, "next_r", GLOW, (0, -1, 0))


# 3 桁の表示の箱。数字はゲームの中で描く（窓の場所は client/pusher.lua の DIGIT と揃える）
def display(b):
    y1, y0 = BACK + 0.002, BACK - 0.060
    b.cube((-0.205, y0, 1.362), (0.205, y1, 1.540), "coat", 0.006, 2)
    b.frame(-0.200, 0.200, 1.3665, 1.5355, y0 + 0.001, 0.007, 0.007, "chrome", 0.002)
    for i in (-1, 0, 1):
        x = i * 0.118
        b.frame(x - 0.050, x + 0.050, 1.378, 1.482, y0 + 0.0005, 0.005, 0.006, "alu", 0.0015)
        b.grid((x - 0.050, y0 - 0.0016, 1.378), (0.100, 0, 0), (0, 0, 0.104), 1, 1, "window", GLOW, (0, -1, 0))
    b.grid((-0.188, y0 - 0.0018, 1.494), (0.170, 0, 0), (0, 0, 0.036), 1, 1, "jp_label", GLOW, (0, -1, 0))
    b.frame(0.004, 0.186, 1.4955, 1.5285, y0 + 0.0005, 0.003, 0.004, "alu", 0.001)
    b.grid((0.004, y0 - 0.0016, 1.4955), (0.182, 0, 0), (0, 0, 0.033), 1, 1, "window", GLOW, (0, -1, 0))
    # 箱の下の払い出し口（当たりのコインが出る）
    b.cube((-0.190, y0 + 0.004, 1.352), (0.190, y0 + 0.012, 1.364), "chrome", 0.002)
    b.grid((-0.186, y0 + 0.012, 1.3602), (0.372, 0, 0), (0, 0.040, 0), 1, 1, "dark", MTL, (0, 0, -1))


def machine():
    b = B3()
    for f in (side_panels, lower_front, payout, deck, front_glass, header, roof, back, chamber, next_sign, display):
        n = len(b.bm.faces)
        f(b)
        print("part %-14s %5d tris" % (f.__name__, sum(len(x.verts) - 2 for x in list(b.bm.faces)[n:])))
    return b


# ---------------------------------------------------------------------------
# 押し板。原点は先の面の下の中央（高さは下の台の面）
# ---------------------------------------------------------------------------
def plate():
    b = B3("plate")
    w, L, h = HW - 0.0015, 0.268, TOP - BED
    u0, v0, u1, v1 = b.R("pushtop", MTL)
    b.grid((-w, 0.005, h), (2 * w, 0, 0), (0, L - 0.005, 0), 8, 4, (u0, v0, u1, v1), MTL, (0, 0, 1))
    b.rail(-w, w, 0.005, h - 0.005, 0.005, "chrome", 5, 90, 180)              # 角の丸い金物
    b.grid((-w, 0.0010, 0.0050), (2 * w, 0, 0), (0, 0, h - 0.0105), 6, 1, "nose", ART, (0, -1, 0))
    b.cube((0.0016 - w, 0.0, 0.0010), (w - 0.0016, 0.006, 0.0055), "chrome", 0.0012)           # コインを押す下の刃
    b.grid((-w, 0, h - 0.0055), (2 * w, 0, 0), (0, 0.001, 0), 1, 1, "chrome", MTL, (0, 0, -1))
    for sx in (-1, 1):
        b.grid((sx * w, 0.002, 0.001), (0, L - 0.002, 0), (0, 0, h - 0.002), 1, 1, "steel", MTL, (sx, 0, 0))
    for x in (-0.24, -0.08, 0.08, 0.24):
        b.screw((x, 0.0010, h * 0.5), (0, -1, 0), 0.0035)
    for f in b.bm.faces:  # 材質は 1 つ
        f.material_index = 0
    return b


# ---------------------------------------------------------------------------
# コイン。原点は中心、表が上
# ---------------------------------------------------------------------------
def coin_into(b, m, seg, bottom=True, rot=0.0, back=False):
    R, T = G["R"], G["T"]
    bv = 0.0006
    prof = [(R - bv, -T / 2), (R, -T / 2 + bv), (R, T / 2 - bv), (R - bv, T / 2)]
    if not bottom:
        prof = prof[1:]
    ring = [[b.bm.verts.new(m @ Vector((r * math.cos(rot + 2 * math.pi * k / seg), r * math.sin(rot + 2 * math.pi * k / seg), h))) for k in range(seg)] for r, h in prof]

    def ruv(name, k, r, flip=1):
        x, y, w, h = UV["coin"][name]
        q = r / R * (w / 2 - 1)
        return ((x + w / 2 + math.cos(2 * math.pi * k / seg) * q * flip) / 512, 1 - (y + h / 2 - math.sin(2 * math.pi * k / seg) * q) / 512)
    ex, ey, ew, eh = UV["coin"]["rim"]
    for i in range(len(prof) - 1):
        rim = abs(prof[i][0] - prof[i + 1][0]) < 1e-9
        for k in range(seg):
            f = b.bm.faces.new((ring[i][k], ring[i][(k + 1) % seg], ring[i + 1][(k + 1) % seg], ring[i + 1][k]))
            up = i > 0
            for lp, (s, t) in zip(f.loops, ((k, i), (k + 1, i), (k + 1, i + 1), (k, i + 1))):
                if rim:
                    lp[b.uv].uv = ((ex + ew * s / seg) / 512, 1 - (ey + 4 + (eh - 8) * (t - i)) / 512)
                else:
                    lp[b.uv].uv = ruv("back" if back else "front", s, prof[t][0]) if up else ruv("back", s, prof[t][0], -1)
    f = b.bm.faces.new(ring[-1])
    for k, lp in enumerate(f.loops):
        lp[b.uv].uv = ruv("back" if back else "front", k, prof[-1][0])
    if bottom:
        f = b.bm.faces.new(ring[0][::-1])
        for k, lp in zip(range(seg - 1, -1, -1), f.loops):
            lp[b.uv].uv = ruv("back", k, prof[0][0], -1)


def coin():
    b = B3()
    coin_into(b, Matrix.Identity(4), 20)
    return b


# 玉。経度と緯度で割った球
def ball_into(b, m, uvr, seg=20, rows=12, mat=0):
    r = G["ball"]
    u0, v0, u1, v1 = uvr
    ring = [[b.bm.verts.new(m @ Vector((r * math.sin(math.pi * i / rows) * math.cos(2 * math.pi * k / seg), r * math.sin(math.pi * i / rows) * math.sin(2 * math.pi * k / seg),
                                        r * math.cos(math.pi * i / rows)))) for k in range(seg)] if 0 < i < rows else [b.bm.verts.new(m @ Vector((0, 0, r if i == 0 else -r)))] for i in range(rows + 1)]
    for i in range(rows):
        for k in range(seg):
            q = [(i, k), (i + 1, k), (i + 1, k + 1), (i, k + 1)]
            if i == 0:
                q = [(0, k + 0.5), q[1], q[2]]
            elif i == rows - 1:
                q = [q[0], (rows, k + 0.5), q[3]]
            f = b.bm.faces.new([ring[a][int(c) % len(ring[a])] for a, c in q])
            f.material_index = mat
            for lp, (a, c) in zip(f.loops, q):
                lp[b.uv].uv = (u0 + (u1 - u0) * c / seg, v1 - (v1 - v0) * a / rows)


def ball():
    b = B3()
    ball_into(b, Matrix.Identity(4), (0, 0, 1, 1))
    return b


def pile():
    """空き台のコインと玉。原点は筐体と同じ。押し板は layout の push の位置"""
    b = B3()
    r = random.Random(11)
    base = [c for c in FIELD["coins"] if c[2] == 0]
    for x, y, l, s in FIELD["coins"]:
        z = (TOP if s == 1 else BED) + G["T"] * (l + 0.5)
        tilt = Matrix.Identity(4)
        if l:  # 下のコインに片側だけ乗っている分は、浮いた側へ傾ける（client/pusher.lua と同じ見せ方）
            near = [Vector((x - c[0], c[1] - y)) for c in base if c[3] == s and math.hypot(c[0] - x, c[1] - y) < 2 * G["R"]]
            v = sum((q.normalized() for q in near), Vector((0, 0))) / max(len(near), 1)
            k = min(v.length, 1.0)
            if k > 0.02:
                tilt = Matrix.Rotation(math.radians(8) * k, 4, Vector((-v.y, v.x, 0)))
                z -= 0.0014 * k
        coin_into(b, Matrix.Translation((x, BACK - y, z)) @ tilt @ Matrix.Rotation(r.uniform(0, 6.283), 4, "Z"), 16, bottom=False, back=r.random() < 0.5)
    for x, y, c, s in FIELD["balls"]:
        spin = Matrix.Rotation(r.uniform(0, 6.283), 4, "Z") @ Matrix.Rotation(r.uniform(0.5, 1.1), 4, "X")
        ball_into(b, Matrix.Translation((x, BACK - y, (TOP if s == 1 else BED) + G["ball"])) @ spin, (0, 0, 1, 1), mat=c)
    return b


# ---------------------------------------------------------------------------
# 椅子。原点は床の中心、座る人は +Y を向く（置くときは台と同じ向き）
# カジノの台の椅子の作り: 円い台座 → 支柱 → 座面の下の機構 → 厚い座面と、板ばねで支えた背もたれ、前へ張り出した足掛け
# ---------------------------------------------------------------------------


def quilt(name, rise, puff):
    """縫い込みの四角の中を、縫い目と縫い目の間だけふくらませる。外側のまわりも縫い目から少し盛り上がる"""
    hx, hy, _, cy = UV["chair"]["geo"][name]["panel"]
    cut = [cy - hy] + UV["chair"]["geo"][name]["lines"] + [cy + hy]

    def f(x, t):
        out = max(abs(x) - hx, abs(t - cy) - hy)
        if out >= 0:
            return rise * smooth(out / 0.035)
        for a, c in zip(cut, cut[1:]):
            if a <= t <= c:
                q = (t - a) / (c - a)
                return puff * (4 * q * (1 - q)) ** 0.6 * smooth((hx - abs(x)) / 0.030)
        return 0.0
    return f, cut


def pad(b, place, top, under, hw, t0, t1, r0, r1, us, cut, prof, name, cover, shell=None):
    """角の丸い厚いクッション。(横 x, 奥行 t, 高さ h) を place が 3 次元に置く
    top・under は上の面・下の面の高さ、hw(t) は半分の幅、us は列の位置（0〜1）、cut は行の区切り
    prof = [(内への寄り, 高さ, 下の面への寄り具合 0〜1, 絵の名前)]。最初の行は上の面の端で、絵の名前の無い行までは上の面の絵が続く"""
    us = [-u for u in us[:0:-1]] + us
    mid, pts = [], [t0 + r0] + [c for c in cut if t0 + r0 + 0.004 < c < t1 - r1 - 0.004] + [t1 - r1]
    for a, c in zip(pts, pts[1:]):
        n = max(1, math.ceil((c - a) / 0.0150))
        mid += [a + (c - a) * k / n for k in range(n)]
    mid = mid[1:]

    def rows(d):
        ang = [math.pi / 2 * k / 5 for k in range(6)]
        lo = [(t0 + r0 - (r0 - d) * math.cos(a), r0 - (r0 - d) * math.sin(a)) for a in ang]
        hi = [(t1 - r1 + (r1 - d) * math.cos(a), r1 - (r1 - d) * math.sin(a)) for a in ang[::-1]]
        return [(t, hw(t) - i) for t, i in lo + [(t, d) for t in mid] + hi]

    def at(x, t, h, s):
        return b.bm.verts.new(place(x, t, top(x, t) * (1 - s) + under(x, t) * s + h))
    n, m = len(us) - 1, len(rows(0)) - 1
    edge = [(0, i) for i in range(n + 1)] + [(j, n) for j in range(1, m + 1)] + [(m, i) for i in range(n - 1, -1, -1)] + [(j, 0) for j in range(m - 1, 0, -1)]
    u0, v0, u1, v1 = b.R(name, 0)

    def uv(x, t):
        return (u0 + (u1 - u0) * (x / cover[0] + 1) / 2, v0 + (v1 - v0) * (t / cover[1] + 1) / 2)

    def sheet(g, uvf, rev=False):
        for j in range(m):
            for i in range(n):
                q = [(j, i), (j, i + 1), (j + 1, i + 1), (j + 1, i)]
                q = q[::-1] if rev else q
                f = b.bm.faces.new([g[a][c][0] for a, c in q])
                for lp, (a, c) in zip(f.loops, q):
                    lp[b.uv].uv = uvf(*g[a][c][1:])
    d, h, s, _ = prof[0]
    g = [[(at(u * w, t, h, s), u * w, t) for u in us] for t, w in rows(d)]
    sheet(g, uv)
    # 縁から下へ、輪を 1 段ずつ下ろす
    ring = [g[j][i] for j, i in edge]
    out = [Vector((us[i] * q[j][1], q[j][0])) for q in (rows(0),) for j, i in edge]
    out = [(o - Vector(r[1:])).normalized() for o, r in zip(out, ring)]
    N, arc, k = len(edge), 0.0, 1
    run = [0.0]
    for i in range(N):
        run.append(run[-1] + (ring[i][0].co - ring[(i + 1) % N][0].co).length)
    first = [Vector(r[1:]) for r in ring]
    while k < len(prof):
        e = k
        while e + 1 < len(prof) and prof[e + 1][3] == prof[k][3]:
            e += 1  # 同じ絵が続く段をまとめる
        seg = [math.hypot(prof[i][0] - prof[i - 1][0], prof[i][1] - prof[i - 1][1]) for i in range(k, e + 1)]
        done = 0.0
        for i, L in zip(range(k, e + 1), seg):
            d, h, s, nm = prof[i]
            q = rows(d)
            new = [(at(us[c] * q[j][1], q[j][0], h, s), us[c] * q[j][1], q[j][0]) for j, c in edge]
            if nm:
                a0, c0, a1, c1 = b.R(nm, 0)
            for a in range(N):
                c = (a + 1) % N
                f = b.bm.faces.new((ring[a][0], new[a][0], new[c][0], ring[c][0]))
                if nm:
                    s0 = run[a] / 0.4 % 1.0
                    s1 = min(1.0, s0 + (run[a + 1] - run[a]) / 0.4)
                    y0, y1 = 1 - done / sum(seg), 1 - (done + L) / sum(seg)
                    w = [(a0 + (a1 - a0) * x, c0 + (c1 - c0) * y) for x, y in ((s0, y0), (s0, y1), (s1, y1), (s1, y0))]
                else:
                    w = [uv(*(first[z] + out[z] * r)) for z, r in ((a, arc), (a, arc + L), (c, arc + L), (c, arc))]
                for lp, x in zip(f.loops, w):
                    lp[b.uv].uv = x
            ring, done, arc = new, done + L, arc + L
        k = e + 1
    if not shell:  # 下の面は平ら
        f = b.bm.faces.new([r[0] for r in ring[::-1]])
        for lp in f.loops:
            lp[b.uv].uv = b.flat_uv("plastic", [(q + 0.25) * 0.6 for q in lp.vert.co[:2]], 0)  # 折り返さず 1 枚に収める
        return
    d, h, s, _ = prof[-1]
    of = {e: r for e, r in zip(edge, ring)}
    g = [[of.get((j, i)) or (at(us[i] * w, t, h, s), us[i] * w, t) for i in range(n + 1)] for j, (t, w) in enumerate(rows(d))]
    a0, c0, a1, c1 = b.R(shell, 0)
    sheet(g, lambda x, t: (a0 + (a1 - a0) * (x / cover[0] + 1) / 2, c0 + (c1 - c0) * (t / cover[1] + 1) / 2), True)


def roll(r, n=4):
    return [(r * (1 - math.sin(math.pi / 2 * k / n)), r * (math.cos(math.pi / 2 * k / n) - 1), 0.0, None) for k in range(n + 1)]


def piping(d, h, s=0.0, r=0.0036):
    """縁の細い丸ひも"""
    return [(d - r * math.sin(math.radians(a)), h - r + r * math.cos(math.radians(a)), s, "leather") for a in (30, 90, 150)]


CHAIR_SEAT = 0.680  # 座面の高さ


def chair():
    b = B3("chair")
    # 座面。前の端は膝の裏に当たらないよう下がり、左右はわずかに持ち上がる
    q, cut = quilt("seat", 0.005, 0.0055)
    drop = lambda y: -0.024 * smooth((y - 0.10) / 0.145) ** 1.5
    prof = roll(0.028) + piping(0.0, -0.031) + [(0.001, -0.0395, 0.0, "leather"), (0.001, -0.066, 0.5, "band"), (0.001, -0.092, 1.0, "band")] + piping(0.0, -0.0925, 1.0)
    prof += [(0.004, -0.100, 1.0, "leather"), (0.002, -0.1015, 1.0, "chrome"), (0.002, -0.112, 1.0, "chrome"), (0.004, -0.1135, 1.0, "chrome"),
             (0.012, -0.114, 1.0, "plastic"), (0.017, -0.120, 1.0, "plastic"), (0.034, -0.126, 1.0, "plastic")]
    pad(b, lambda x, y, h: Vector((x, y, CHAIR_SEAT + h)), lambda x, y: q(x, y) + 0.010 * (x / 0.24) ** 2 + drop(y) - 0.005, lambda x, y: 0.0, lambda y: 0.24,
        -0.235, 0.235, 0.09, 0.07, [0, .25, .5, .62, .717, .80, .90, 1], cut, prof, "seat", (0.28, 548 / UV["chair"]["px"] / 2))
    # 背もたれ。10 度後ろへ倒れ、左右は背中を包むように前へ回り込む。腰の高さが少しふくらむ
    lean = math.radians(10)
    up, nr, o = Vector((0, -math.sin(lean), math.cos(lean))), Vector((0, math.cos(lean), math.sin(lean))), Vector((0, -0.205, 0.940))
    place = lambda x, t, h: o + Vector((-x, 0, 0)) + up * t + nr * h
    wrap = lambda x, t: 0.95 * x * x
    w = lambda t: 0.183 + 0.037 * smooth((t + 0.195) / 0.20) - 0.020 * smooth((t - 0.02) / 0.175)
    qb, cutb = quilt("back", 0.005, 0.0050)
    prof = roll(0.022) + piping(0.0, -0.025) + [(0.001, -0.0335, 0.0, "leather"), (0.001, -0.046, 1.0, "leather"), (0.005, -0.047, 1.0, "dark"), (0.005, -0.049, 1.0, "dark"),
                                               (-0.001, -0.050, 1.0, "shell"), (-0.001, -0.055, 1.0, "shell"), (0.004, -0.062, 1.0, "shell"), (0.014, -0.066, 1.0, "shell")]
    pad(b, place, lambda x, t: qb(x, t) + wrap(x, t) + 0.014 * math.exp(-((t + 0.085) / 0.07) ** 2), wrap, w,
        -0.195, 0.195, 0.060, 0.075, [0, .25, .5, .62, .705, .80, .90, 1], cutb, prof, "back", (0.28, 468 / UV["chair"]["px"] / 2), "shell")
    # 背もたれを支える板ばね（座面の下から後ろへ出て、背の裏に沿って上がる）とボルト
    r0, r1 = place(0, -0.165, -0.0725), place(0, -0.010, -0.0725)
    tube(b, spline([(0, -0.050, 0.545), (0, -0.180, 0.546), (0, -0.255, 0.572), (0, -0.292, 0.640), r0 + Vector((0, -0.004, -0.045)), r0, (r0 + r1) / 2, r1], 0.022), flat(0.085, 0.011), "chrome")
    for t in (-0.135, -0.035):
        for x in (-0.024, 0.024):
            b.dome(place(x, t, -0.078), -nr, 0.008, 0.004, "steel", 0, 10, 2)
    # 背の上の取っ手（椅子を引くときに持つ）
    hp = lambda x, t, h: place(x, t, h + wrap(x, t))
    tube(b, spline([hp(-0.095, 0.115, -0.064), hp(-0.094, 0.116, -0.082), hp(-0.078, 0.118, -0.098), hp(0, 0.120, -0.103), hp(0.078, 0.118, -0.098), hp(0.094, 0.116, -0.082), hp(0.095, 0.115, -0.064)], 0.014), circle(0.0075, 8), "chrome", (0, 0, 1))
    for x in (-0.095, 0.095):
        b.dome(hp(x, 0.115, -0.066), -nr, 0.014, 0.006, "chrome", 0, 12, 2)
    # 座面の下の機構と、向きを変える・高さを変えるレバー
    b.cube((-0.105, -0.115, 0.5085), (0.105, 0.115, 0.5555), "plastic", 0.006, 2, 0)
    b.cube((-0.075, -0.085, 0.494), (0.075, 0.085, 0.510), "steel", 0.003, 1, 0)
    for x in (-0.060, 0.060):
        for y in (-0.070, 0.070):
            b.dome((x, y, 0.494), (0, 0, -1), 0.007, 0.005, "steel", 0, 6, 2)
    tube(b, spline([(0.095, 0.030, 0.530), (0.150, 0.034, 0.530), (0.200, 0.042, 0.526), (0.222, 0.046, 0.522)], 0.02), circle(0.005, 8), "chrome", (0, 1, 0))
    tube(b, [Vector((0.205, 0.0428, 0.5254)), Vector((0.212, 0.0441, 0.5242)), Vector((0.248, 0.0508, 0.5178)), Vector((0.254, 0.0519, 0.5167))], circle(0.0085, 8), "rubber", (0, 1, 0))
    # 支柱と台座
    Z = Matrix.Identity(3)
    b.lathe((0, 0, 0), Z, [(0.2365, 0.0), (0.2385, 0.003), (0.2385, 0.010), (0.235, 0.013), (0.228, 0.013)], "rubber", 40, 0)
    b.lathe((0, 0, 0), Z, [(0.230, 0.012), (0.2285, 0.0165), (0.222, 0.0205), (0.190, 0.0275), (0.150, 0.0345), (0.115, 0.0415), (0.085, 0.0515), (0.064, 0.067), (0.052, 0.088), (0.046, 0.114), (0.044, 0.142)], "chrome", 40, 0)
    b.lathe((0, 0, 0), Z, [(0.036, 0.138), (0.0475, 0.138), (0.0490, 0.140), (0.0490, 0.150), (0.0475, 0.152), (0.036, 0.152)], "plastic", 24, 0)
    b.lathe((0, 0, 0), Z, [(0.0365, 0.150), (0.0365, 0.400)], "plastic", 20, 0)
    b.lathe((0, 0, 0), Z, [(0.0365, 0.398), (0.0400, 0.399), (0.0405, 0.402), (0.0405, 0.416), (0.0390, 0.419), (0.026, 0.420)], "chrome", 24, 0)
    b.lathe((0, 0, 0), Z, [(0.0265, 0.418), (0.0265, 0.496)], "chrome", 18, 0)
    # 足掛け: 支柱の締め金から左右へ出て前でつながる管と、溝の付いたゴムの板
    b.lathe((0, 0, 0), Z, [(0.036, 0.243), (0.0475, 0.243), (0.0495, 0.245), (0.0495, 0.295), (0.0475, 0.297), (0.036, 0.297)], "chrome", 24, 0)
    for z in (0.256, 0.284):
        b.cyl((0, -0.050, z), "Y", 0.0062, 0.010, "steel", 6, 0, 0.0015)
    half = [(0.030, 0.026, 0.270), (0.080, 0.062, 0.268), (0.130, 0.125, 0.248), (0.163, 0.200, 0.205), (0.174, 0.270, 0.168), (0.1745, 0.330, 0.156), (0.160, 0.378, 0.154), (0.115, 0.397, 0.154)]
    tube(b, spline(half + [(0, 0.400, 0.154)] + [(-x, y, z) for x, y, z in half[::-1]], 0.032), circle(0.0135, 10), "chrome", (0, 0, 1))
    b.cube((-0.163, 0.258, 0.1500), (0.163, 0.388, 0.1610), "plastic", 0.003, 1, 0)
    b.cube((-0.153, 0.266, 0.1600), (0.153, 0.378, 0.1690), "tread", 0.0025, 1, 0)
    for f in b.bm.faces:
        f.material_index = 0
    return b


# ---------------------------------------------------------------------------
# 筐体の中の灯り（ydr に入れるので、スクリプトの負荷は無い）
# ---------------------------------------------------------------------------


# ---------------------------------------------------------------------------
# 仕上げ: 角の処理・三角形化・頂点の陰影（AO）・材質
# ---------------------------------------------------------------------------
# 雪の天候では「上を向いた面 × 頂点カラーの赤（自然光の当たり方）」の分だけ雪が積もる。雨の濡れも同じ
# 盤面の物はガラスの中にあるので赤を 0 にする。筐体は中の上を向いた面だけ（外側に積もるのは自然）
# 椅子は座って使う物なので全部の面を 0 にする（上向きの面だけだと、丸い縁で明るさの境目が出る）
DRY = ("ta_pusher_plate", "ta_pusher_coin", "ta_pusher_pile", "ta_pusher_ball_a", "ta_pusher_ball_b", "ta_pusher_ball_c", "ta_pusher_chair")


def is_dry(name, c, n):
    if name in DRY:
        return True
    return name == "ta_pusher_machine" and n.z > 0.05 and abs(c.x) < IX + 0.001 and -0.353 < c.y < BACK + 0.13 and 0.83 < c.z < 1.64


def body_mats():
    return [reflect("ta_pusher_art", "ta_pusher_art", reflectivePower=0.35, specularIntensityMult=0.6),
            reflect("ta_pusher_mtl", "ta_pusher_mtl", reflectivePower=0.7),
            mk("ta_pusher_glow", "emissive.sps", {"DiffuseSampler": "ta_pusher_glow_d"}, {"emissiveMultiplier": 5.0}),
            mk("ta_pusher_glass", "glass_env.sps", {"DiffuseSampler": "ta_pusher_glass_d", "BumpSampler": "ta_pusher_flat_n", "SpecSampler": "ta_pusher_glass_s"},
               {"specularFalloffMult": 400.0, "bumpiness": 0.1})]


def coin_mat(name):  # 映り込みと照り返しは弱く。強いと白く飛んで、金色も重なりの境目も見えなくなる
    return reflect(name, "ta_pusher_coin", reflectivePower=0.22, specularIntensityMult=0.35, specularFalloffMult=60.0)


def ball_mat(c):
    return mk("ta_pusher_ball_" + c, "normal_spec_reflect.sps", {"DiffuseSampler": "ta_pusher_ball_%s_d" % c, "BumpSampler": "ta_pusher_flat_n", "SpecSampler": "ta_pusher_ball_s", "EnvironmentSampler": "ta_pusher_env"},
              dict(reflectivePower=0.30, bumpiness=0.1, specularIntensityMult=0.6, specularFalloffMult=220.0, specularFresnel=0.75))


obs = [finish(machine(), "ta_pusher_machine", body_mats(), is_dry, body=True),
       finish(plate(), "ta_pusher_plate", [reflect("ta_pusher_plate", "ta_pusher_plate")], is_dry, ao=False),
       finish(coin(), "ta_pusher_coin", [coin_mat("ta_pusher_coin")], is_dry, ao=False),
       finish(pile(), "ta_pusher_pile", [coin_mat("ta_pusher_coins")] + [ball_mat(c) for c in "abc"], is_dry, weld=False)]
obs += [finish(ball(), "ta_pusher_ball_" + c, [ball_mat(c)], is_dry, ao=False) for c in "abc"]
obs.append(finish(chair(), "ta_pusher_chair", [reflect("ta_pusher_chair", "ta_pusher_chair", reflectivePower=0.6, specularIntensityMult=0.6)], is_dry))
stats = {}
for o in obs:
    c = [v.co for v in o.data.vertices]
    stats[o.name] = {"tris": len(o.data.polygons), "min": [round(min(v[i] for v in c), 4) for i in range(3)], "max": [round(max(v[i] for v in c), 4) for i in range(3)]}
print(json.dumps(stats))
if ARGS:  # 見た目の確認用（Sollumz の形にする前のメッシュ）
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "raw.blend"), copy=True)

draws = []
for o in obs:
    d = convert_obj_to_drawable(o)
    d.name = o.name if not o.name.endswith(".001") else o.name[:-4]
    draws.append(d)
for d, n in zip(draws, ("ta_pusher_machine", "ta_pusher_plate", "ta_pusher_coin", "ta_pusher_pile", "ta_pusher_ball_a", "ta_pusher_ball_b", "ta_pusher_ball_c", "ta_pusher_chair")):
    d.name = n
kit.add_leds(draws[0], LED_POS, LED_COLOR, LED_FALLOFF, LED_EXPONENT, LEDS)
kit.add_leds(draws[-1], **CHAIR_LED)
add_bounds(draws[0], [((-SX, -0.500, 0.0), (SX, 0.480, 1.000)), ((-SX, -0.375, 1.000), (SX, 0.480, 1.660)), ((-SX, -0.462, 1.660), (SX, 0.480, 2.076)),
                      ((-0.300, -0.520, 0.540), (0.300, -0.400, 0.610))], "METAL_SOLID_MEDIUM")
# 椅子は台座・支柱・背もたれだけ。座面まで箱にすると、座るときと立つときに引っ掛かる
add_bounds(draws[-1], [((-0.200, -0.200, 0.0), (0.200, 0.200, 0.045)), ((-0.050, -0.050, 0.045), (0.050, 0.050, 0.555)), ((-0.200, -0.305, 0.740), (0.200, -0.200, 1.130))], "PLASTIC")
# 小さい物は遠くで描かない（コインは 12m 以内でしか 1 枚ずつ出さない。台そのものは 80m 以内でだけ置かれる）
common.make_ytyp("ta_pusher", draws, {"ta_pusher_machine": 80.0, "ta_pusher_plate": 40.0, "ta_pusher_pile": 40.0, "ta_pusher_coin": 20.0,
                                     "ta_pusher_ball_a": 20.0, "ta_pusher_ball_b": 20.0, "ta_pusher_ball_c": 20.0, "ta_pusher_chair": 60.0})
common.export(OUT)
json.dump(stats, open(os.path.join(OUT if ARGS else HERE, "pusher_stats.json"), "w", newline="\n"), indent=1)
common.save_blend(BLEND)
print("done")
