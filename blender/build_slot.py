# -*- coding: utf-8 -*-
# パチスロ「NEON SEVENS」の台と、動く部品（リール・レバー・ストップボタン・告知ランプ）を作って書き出す
# 使い方: blender -b --python-exit-code 1 --python build_slot.py [-- 書き出し先]
# 台の正面は -Y、原点は床の中心。寸法は 1 単位 1 m
import bpy, json, math, os, sys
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
BLEND = os.path.join(OUT if ARGS else HERE, "ta_slot.blend")
UV = json.load(open(os.path.join(HERE, "tex", "slot_uv.json"), encoding="utf-8"))
kit.UV = UV
kit.SHEET[WEAK] = "glow"
common.reset_scene()

# client/slot.lua と同じ値にする
REEL_X, REEL_Y, REEL_Z = (-0.127, 0.0, 0.127), -0.035, 1.200
PITCH, STEPS = 0.060, 21                  # 図柄 1 コマの高さと、1 周のコマ数
RADIUS = PITCH * STEPS / (2 * math.pi)
BTN_X, BTN_S = (-0.127, 0.0, 0.127), 0.105
LEVER_X, LEVER_S = -0.225, 0.110
LAMP = (-0.270, -0.158, 0.983, 1.075)     # 告知ランプ x0, x1, z0, z1
WX, WZ0, WZ1 = 0.1925, 1.105, 1.295       # リールの窓
# 図柄の並び（shared/slot_engine.lua の Reels と同じ）
STRIPS = ("RP BL CH BL DM RP BL SK CH DM RP BL RP BL R7 CH BR RP BL R7 SK", "BR BL BR SK RP R7 BL DM RP SK BL BR RP BL R7 DM RP SK BL CH RP", "CH RP BR BL SK R7 RP DM BL BR RP SK BL RP R7 BL BR RP SK DM BL")
SHOW = (17, 3, 3)                         # 静止モデルの出目（3 つとも中段に 7 が来ない、ふだんの目）
DECK = None


def reel(b, k, at=None, turn=0.0, mat=0):
    """リール 1 本。図柄 i は正面から上へ i コマ。turn（コマ）だけ下へ送った形にもできる"""
    x, y, z = at or (0, 0, 0)
    w = 0.061
    names = STRIPS[k].lower().split()
    st = 2 * math.pi / STEPS
    ring = lambda a, r, sx: Vector((x + sx * w, y - r * math.cos(a), z + r * math.sin(a)))
    for i, nm in enumerate(names):
        u0, v0, u1, v1 = b.R(nm, mat)
        for h in range(2):
            a0, a1 = (i - turn + (h - 1) / 2) * st, (i - turn + h / 2) * st
            va, vb = v0 + (v1 - v0) * h / 2, v0 + (v1 - v0) * (h + 1) / 2
            m = (a0 + a1) / 2
            b.quad([ring(a0, RADIUS, -1), ring(a0, RADIUS, 1), ring(a1, RADIUS, 1), ring(a1, RADIUS, -1)], [(u0, va), (u1, va), (u1, vb), (u0, vb)], mat, Vector((0, -math.cos(m), math.sin(m))))
    # 横の縁（輪だけ。奥は台の中で見えない）
    u0, v0, u1, v1 = b.R("rim", mat)
    for sx in (-1, 1):
        for i in range(STEPS):
            a0, a1 = i * st, (i + 1) * st
            b.quad([ring(a0, RADIUS - 0.02, sx), ring(a1, RADIUS - 0.02, sx), ring(a1, RADIUS, sx), ring(a0, RADIUS, sx)], [(u0, v0), (u1, v0), (u1, v1), (u0, v1)], mat, Vector((sx, 0, 0)))


def lever(b):
    """始動レバー（z = 面から手前。玉を下へたたく）"""
    up = Matrix.Identity(3)
    b.lathe((0, 0, 0), up, [(0.0085, 0.002), (0.0085, 0.006), (0.0050, 0.009), (0.0046, 0.050), (0.0060, 0.052), (0.0060, 0.055)], "chrome", 14)
    r, c = 0.0165, 0.068
    prof = [(max(0.0002, r * math.cos(a)), c + r * math.sin(a)) for a in (math.radians(-70 + 160 * i / 9) for i in range(10))]
    b.lathe((0, 0, 0), up, prof, "red", 20)


def button(b):
    """光るストップボタン（原点 = 面の上）"""
    b.cyl((0, 0, 0.0050), "Z", 0.0200, 0.0140, "btn_stop", 24, WEAK, bev=0.0035, ends=(0, 1))


def deck_parts(b):
    global DECK
    m, L = cab.deck_shell(b)
    DECK = m
    up = Matrix.Identity(3)

    def f():
        # ストップボタンの座（3 つを 1 枚のクロムの板に載せる）
        b.cube((-0.172, BTN_S - 0.040, -0.001), (0.172, BTN_S + 0.040, 0.0050), "graphite", 0.0025, 2, skip=("z-",))
        b.at(ON_FACE, lambda: b.frame(-0.172, 0.172, BTN_S - 0.040, BTN_S + 0.040, 0, 0.004, 0.0065, "chrome", 0.0015))
        for x in BTN_X:
            b.lathe((x, BTN_S, 0.0050), up, [(0.0315, 0), (0.0315, 0.003), (0.0290, 0.0060), (0.0240, 0.0060), (0.0215, 0.002), (0.0213, -0.004)], "chrome", 28)
            b.cyl((x, BTN_S, 0.0012), "Z", 0.0213, 0.001, "dark", 20, ends=(0, 1))
        for x in (-0.162, 0.162):
            for s in (-0.031, 0.031):
                b.screw((x, BTN_S + s, 0.0050), (0, 0, 1), 0.0036, "steel")
        # レバーの座
        b.lathe((LEVER_X, LEVER_S, 0), up, [(0.0270, -0.001), (0.0270, 0.003), (0.0245, 0.0055), (0.0170, 0.0055), (0.0150, 0.0085), (0.0100, 0.0085), (0.0090, 0.004)], "chrome", 28)
        b.cyl((LEVER_X, LEVER_S, 0.0040), "Z", 0.0095, 0.001, "rubber", 16, ends=(0, 1))
        # 3 枚賭けのボタン
        x, s = 0.225, 0.090
        b.at(ON_FACE, lambda: b.frame(x - 0.0215, x + 0.0215, s - 0.0165, s + 0.0165, 0, 0.0055, 0.0065, "chrome", 0.002))
        b.cube((x - 0.0205, s - 0.0155, -0.001), (x + 0.0205, s + 0.0155, 0.0095), "btn_bet", 0.0025, 1, WEAK, ("z-", "z+"), (0.02, 0.2, 0.10, 0.8))
        b.grid((x - 0.0180, s - 0.0130, 0.0095), (0.0360, 0, 0), (0, 0.0260, 0), 1, 1, "btn_bet", WEAK, (0, 0, 1))
        # メダル投入口（横向きの細い口。メダルを滑らせる溝つき）
        x, s = 0.225, 0.158
        b.cube((x - 0.036, s - 0.021, -0.001), (x + 0.036, s + 0.021, 0.0055), "chrome", 0.003, 2, skip=("z-",))
        b.cube((x - 0.021, s - 0.013, 0.004), (x + 0.021, s + 0.015, 0.0115), "steel", 0.0025, skip=("z-",))
        b.cube((x - 0.0135, s + 0.0015, 0.0100), (x + 0.0135, s + 0.0045, 0.0119), "dark", 0, skip=("z-",))
        for q in (-0.030, 0.030):
            for t in (-0.015, 0.015):
                b.screw((x + q, s + t, 0.0055), (0, 0, 1), 0.0030, "steel")
        b.grid((x - 0.032, 0.194, 0.0012), (0.064, 0, 0), (0, 0.014, 0), 1, 1, "t_coin", WEAK, (0, 0, 1))
        b.at(ON_FACE, lambda: b.frame(x - 0.032, x + 0.032, 0.194, 0.208, 0, 0.002, 0.002, "alu", 0.0005))
        # 精算ボタン
        b.lathe((LEVER_X, 0.176, 0), up, [(0.0180, -0.001), (0.0180, 0.003), (0.0165, 0.0045), (0.0135, 0.0045), (0.0128, 0.001)], "chrome", 24)
        b.cyl((LEVER_X, 0.176, 0.0035), "Z", 0.0125, 0.0070, "btn_out", 20, WEAK, bev=0.0015, ends=(0, 1))
    b.at(m, f)
    b.lathe((-0.150, -0.452, 0.803), FRONT, [(0.0095, 0), (0.0095, 0.002), (0.0080, 0.0035), (0.0001, 0.0035)], "chrome", 16)  # 扉の錠


def face(b):
    """リールのまわりの面: 窓・有効ライン・枚数の窓・告知ランプ・配当表"""
    y = FACE
    u0, v0, u1, v1 = b.R("coat", MTL)
    z0, z1 = 0.962, 1.478
    outer = [(-IX, z0), (IX, z0), (IX, z1), (-IX, z1)]
    hole = [(-WX, WZ0), (-WX, WZ1), (WX, WZ1), (WX, WZ0)]
    b.poly([outer, hole], lambda p: Vector((p[0], y, p[1])), lambda p: (u0 + (u1 - u0) * (p[0] + IX) / (2 * IX), v0 + (v1 - v0) * (p[1] - z0) / (z1 - z0)), MTL, (0, -1, 0))
    b.frame(-WX, WX, WZ0, WZ1, y, 0.012, 0.011, "chrome", 0.004)
    # 窓の中（黒い内壁と、リールの間の仕切り）
    yb = -0.150
    for o, ex, ey, n in (((-WX, y, WZ1), (2 * WX, 0, 0), (0, yb - y, 0), (0, 0, -1)), ((-WX, y, WZ0), (2 * WX, 0, 0), (0, yb - y, 0), (0, 0, 1)),
                         ((-WX, y, WZ0), (0, yb - y, 0), (0, 0, WZ1 - WZ0), (1, 0, 0)), ((WX, y, WZ0), (0, yb - y, 0), (0, 0, WZ1 - WZ0), (-1, 0, 0)),
                         ((-WX, yb, WZ0), (2 * WX, 0, 0), (0, 0, WZ1 - WZ0), (0, -1, 0))):
        b.grid(o, ex, ey, 1, 1, "dark", MTL, n)
    for x in (-0.0635, 0.0635):
        b.cube((x - 0.0022, -0.247, WZ0), (x + 0.0022, yb, WZ1), "graphite", 0, skip=("y+", "z+", "z-"))
    b.grid((-WX, y + 0.002, WZ0), (2 * WX, 0, 0), (0, 0, WZ1 - WZ0), 1, 1, "mirror", GLASS, (0, -1, 0))
    # 有効ラインの印（左右）
    for sx in (-1, 1):
        x = sx * 0.2215
        b.grid((x - 0.012, y - 0.0015, WZ0), (0.024, 0, 0), (0, 0, WZ1 - WZ0), 1, 1, "lines", WEAK, (0, -1, 0))
        b.frame(x - 0.012, x + 0.012, WZ0, WZ1, y, 0.003, 0.004, "alu", 0.001)
    # 告知ランプ（消えているときの絵。点いた絵は ta_slot_lamp を重ねる）
    x0, x1, a, c = LAMP
    cab.lit_panel(b, x0, x1, a, c, y, "bonus_off", w=0.006, d=0.009, nx=1, nz=1)
    # 7 セグの窓: クレジット 2 桁・獲得枚数 4 桁・払い出し 2 桁
    for wa, wb, nm in ((-0.130, -0.074, "t_credit"), (-0.045, 0.055, "t_win"), (0.094, 0.150, "t_pay")):
        b.grid((wa, y - 0.001, 0.990), (wb - wa, 0, 0), (0, 0, 0.042), 1, 1, "window", GLOW, (0, -1, 0))
        b.frame(wa, wb, 0.990, 1.032, y, 0.004, 0.006, "alu", 0.0012)
        c = (wa + wb) / 2
        b.grid((c - 0.040, y - 0.0012, 1.044), (0.080, 0, 0), (0, 0, 0.0175), 1, 1, nm, WEAK, (0, -1, 0))
    # スピーカー
    b.grid((0.186, y - 0.0012, 0.986), (0.074, 0, 0), (0, 0, 0.084), 1, 1, "mesh", MTL, (0, -1, 0))
    b.frame(0.186, 0.260, 0.986, 1.070, y, 0.006, 0.006, "chrome", 0.002)
    # 配当表
    cab.lit_panel(b, -0.258, 0.258, 1.322, 1.462, y, "paytable", (0, 0.03, 1, 0.97), 0.008, 0.009, nx=2, nz=1)
    cab.neon_edges(b, 0.985, 1.458)


def machine():
    b = B3()
    cab.side_panels(b)
    cab.feet(b)
    cab.tray(b)
    cab.belly_panel(b)
    deck_parts(b)
    face(b)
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


def tilt():
    m = DECK.copy()
    m.translation = (0, 0, 0)
    return m


def is_dry(name, c, n):
    return True if name != "ta_slot_machine" else cab.body_dry(c, n)


machine_b = machine()
glow = lambda n, k: mk(n, "emissive.sps", {"DiffuseSampler": "ta_slot_glow_d"}, {"emissiveMultiplier": k})
MATS = [reflect("ta_slot_art", "ta_slot_art", reflectivePower=0.35, specularIntensityMult=0.6), reflect("ta_slot_mtl", "ta_slot_mtl", reflectivePower=0.7), glow("ta_slot_glow", 5.0),
        mk("ta_slot_glass", "glass_env.sps", {"DiffuseSampler": "ta_pusher_glass_d", "BumpSampler": "ta_pusher_flat_n", "SpecSampler": "ta_pusher_glass_s"}, {"specularFalloffMult": 400.0, "bumpiness": 0.1}), glow("ta_slot_glow2", 2.0)]
REEL = mk("ta_slot_reel", "emissive.sps", {"DiffuseSampler": "ta_slot_reel_d"}, {"emissiveMultiplier": 1.6})
kit.SHEET[5] = "reel"

obs = [finish(machine_b, "ta_slot_machine", MATS, is_dry, body=True)]
for k, c in enumerate("lcr"):
    b = B3("reel")
    reel(b, k)
    obs.append(finish(b, "ta_slot_reel_" + c, [REEL], is_dry, ao=False))
b = B3()
b.at(tilt(), lambda: lever(b))
obs.append(finish(b, "ta_slot_lever", compact(b, MATS), is_dry, ao=False))
b = B3()
b.at(tilt(), lambda: button(b))
obs.append(finish(b, "ta_slot_btn", compact(b, MATS), is_dry, ao=False))
b = B3()  # 告知ランプの点いた絵（原点は台と同じ）
b.grid((LAMP[0], FACE - 0.0045, LAMP[2]), (LAMP[1] - LAMP[0], 0, 0), (0, 0, LAMP[3] - LAMP[2]), 1, 1, "bonus_on", WEAK, (0, -1, 0))
obs.append(finish(b, "ta_slot_lamp", [glow("ta_slot_lampon", 6.0)] if compact(b, MATS) else [], is_dry, ao=False))
b = B3()  # 遠くの台に使う、止まったままの部品のまとめ（原点は台と同じ）
for k in range(3):
    reel(b, k, (REEL_X[k], REEL_Y, REEL_Z), SHOW[k] + 1, 5)
b.at(DECK @ Matrix.Translation((LEVER_X, LEVER_S, 0)), lambda: lever(b))
for x in BTN_X:
    b.at(DECK @ Matrix.Translation((x, BTN_S, 0)), lambda: button(b))
obs.append(finish(b, "ta_slot_still", compact(b, MATS + [REEL]), is_dry, ao=False))

stats = {}
for o in obs:
    c = [v.co for v in o.data.vertices]
    stats[o.name] = {"tris": len(o.data.polygons), "min": [round(min(v[i] for v in c), 4) for i in range(3)], "max": [round(max(v[i] for v in c), 4) for i in range(3)]}
# 動く部品を置く場所（client/slot.lua の表と tests/check.js がこの値を見る）
P = lambda x, s: [round(v, 4) for v in (DECK @ Vector((x, s, 0)))]
stats["layout"] = {"reel": [[x, REEL_Y, REEL_Z] for x in REEL_X], "lever": P(LEVER_X, LEVER_S), "button": [P(x, BTN_S) for x in BTN_X], "normal": [round(v, 4) for v in DECK.col[2][:3]], "face": FACE,
                   "slot": P(0.225, 0.161)}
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
common.make_ytyp("ta_slot", draws, {n: 80.0 if n == "ta_slot_machine" else 60.0 if n == "ta_slot_still" else 20.0 for n in names})
common.export(OUT)
json.dump(stats, open(os.path.join(OUT if ARGS else HERE, "slot_stats.json"), "w", newline="\n"), indent=1)
common.save_blend(BLEND)
print("done")
