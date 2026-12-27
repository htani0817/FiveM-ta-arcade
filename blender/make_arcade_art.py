# -*- coding: utf-8 -*-
# スロット NEON SEVENS・パチンコ NOVA DROP・クレーン NEON CLAW の絵の元を Blender で描く（ネオン管の立体文字・リールの図柄・側面の絵）
#   blender -b --python make_arcade_art.py [-- 名前,名前…]   … tex/src/*.png を描く
#   このあと make_slot_textures.py・make_pachi_textures.py・make_crane_textures.py が組み合わせてアトラスにする
import bpy, bmesh, math, os, random, sys
from mathutils import Euler, Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "tex", "src")
os.makedirs(OUT, exist_ok=True)
rnd = random.Random(11)
for o in list(bpy.data.objects):
    bpy.data.objects.remove(o)
sc = bpy.context.scene
IMPACT = bpy.data.fonts.load("C:/Windows/Fonts/impact.ttf")
FRONT = Matrix.Rotation(math.radians(90), 4, "X")  # 絵を -Y へ向ける


# ---------------------------------------------------------------------------
# 材質
# ---------------------------------------------------------------------------
def mat(name, base, metal=0.0, rough=0.4, spec=0.5, glow=0.0, coat=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*base, 1)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    b.inputs["Specular IOR Level"].default_value = spec
    b.inputs["Coat Weight"].default_value = coat
    b.inputs["Coat Roughness"].default_value = 0.05
    if glow:
        b.inputs["Emission Color"].default_value = (*base, 1)
        b.inputs["Emission Strength"].default_value = glow
    return m


def ramp_mat(name, build, rough=0.25, coat=0.6):
    """位置で色が変わる材質。build(nt) が色の出口を返す"""
    m = mat(name, (1, 1, 1), 0.0, rough, 0.5, coat=coat)
    nt = m.node_tree
    b = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    nt.links.new(build(nt), b.inputs["Base Color"])
    return m


CHROME = mat("chrome", (0.90, 0.91, 0.94), 1.0, 0.12)
GOLD = mat("gold", (1.0, 0.62, 0.18), 1.0, 0.16)
DARK = mat("dark", (0.06, 0.06, 0.08), 1.0, 0.30)
RED = mat("red", (0.72, 0.004, 0.008), 0.0, 0.25, 0.4, coat=1.0)
BLACK = mat("black", (0.008, 0.008, 0.012), 0.0, 0.20, 0.5, coat=1.0)
NIGHT = mat("night", (0.010, 0.008, 0.030), 0.0, 0.35, 0.4)
STEEL = mat("steel", (0.86, 0.88, 0.92), 1.0, 0.07)
PINK = mat("pink", (1.0, 0.012, 0.16), glow=2.2)
CYAN = mat("cyan", (0.0, 0.45, 1.0), glow=2.0)
VIOLET = mat("violet", (0.30, 0.02, 1.0), glow=3.0)


# ---------------------------------------------------------------------------
# 形
# ---------------------------------------------------------------------------
def group(name):
    c = bpy.data.collections.new(name)
    sc.collection.children.link(c)
    return c


def add(col, me, m=Matrix.Identity(4), mats=None):
    o = bpy.data.objects.new("o", me)
    col.objects.link(o)
    o.matrix_world = m
    if mats:
        me.materials.clear()
        for x in mats:
            me.materials.append(x)
    return o


def solid(cu, mats):
    """曲線の立体を、正面・面取り・側面で材質を分けたメッシュにする"""
    o = bpy.data.objects.new("t", cu)
    sc.collection.objects.link(o)
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(o.evaluated_get(dg))
    bpy.data.objects.remove(o)
    me.materials.clear()
    for m in mats:
        me.materials.append(m)
    for p in me.polygons:
        p.material_index = 0 if p.normal.z > 0.995 else 2 if abs(p.normal.z) < 0.05 else 1
    return me


def text_curve(body, size, space=1.0):
    cu = bpy.data.curves.new("t", "FONT")
    cu.body, cu.font, cu.size, cu.space_character = body, IMPACT, size, space
    cu.align_x, cu.align_y = "CENTER", "CENTER"
    return cu


def sign(col, body, size, x, z, face, tube, space=1.06, ext=0.45, y=0.0):
    """クロムの縁の立体文字と、面の内側をなぞるネオン管"""
    m = Matrix.Translation((x, y, z)) @ FRONT
    cu = text_curve(body, size, space)
    cu.extrude, cu.bevel_depth, cu.bevel_resolution = ext, size * 0.020, 4
    add(col, solid(cu, (face, CHROME, DARK)), m)
    cu = text_curve(body, size, space)
    cu.dimensions = "3D"
    cu.offset, cu.fill_mode, cu.bevel_depth, cu.bevel_resolution = -size * 0.030, "FULL", size * 0.011, 4
    add(col, solid(cu, (tube, tube, tube)), m @ Matrix.Translation((0, 0, ext + size * 0.028)))


def outline(points, holes=(), closed=True):
    cu = bpy.data.curves.new("c", "CURVE")
    cu.dimensions, cu.fill_mode = "2D", "BOTH"
    for ps in (points, *holes):
        sp = cu.splines.new("POLY")
        sp.points.add(len(ps) - 1)
        for q, p in zip(sp.points, ps):
            q.co = (p[0], p[1], 0, 1)
        sp.use_cyclic_u = closed
    return cu


def bez(a, b, c, d, n=14):
    return [tuple((1 - t) ** 3 * a[i] + 3 * (1 - t) ** 2 * t * b[i] + 3 * (1 - t) * t * t * c[i] + t ** 3 * d[i] for i in (0, 1)) for t in (k / n for k in range(n))]


def lathe(prof, seg=64):
    bm = bmesh.new()
    rings = [[bm.verts.new((r * math.cos(2 * math.pi * k / seg), r * math.sin(2 * math.pi * k / seg), h)) for k in range(seg)] for r, h in prof]
    for a, b in zip(rings, rings[1:]):
        for k in range(seg):
            f = bm.faces.new((a[k], a[(k + 1) % seg], b[(k + 1) % seg], b[k]))
            f.smooth = True
    bm.normal_update()
    me = bpy.data.meshes.new("l")
    bm.to_mesh(me)
    bm.free()
    return me


def ball(r, seg=48):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=seg // 2, radius=r)
    for f in bm.faces:
        f.smooth = True
    me = bpy.data.meshes.new("b")
    bm.to_mesh(me)
    bm.free()
    return me


def tube(points, r, res=6, cyclic=False):
    cu = bpy.data.curves.new("w", "CURVE")
    cu.dimensions, cu.bevel_depth, cu.bevel_resolution, cu.use_fill_caps = "3D", r, res, True
    sp = cu.splines.new("POLY")
    sp.points.add(len(points) - 1)
    for q, p in zip(sp.points, points):
        q.co = (*p, 1)
    sp.use_cyclic_u = cyclic
    sp.use_smooth = True
    return solid(cu, (None,))


# 7 の形（昔ながらの、左の端が下がった 7）
SEVEN = [(-3.9, 4.9), (-2.9, 4.9)] + bez((-2.9, 4.9), (-1.2, 4.2), (0.4, 5.3), (2.4, 4.9)) + [(4.1, 4.9), (4.1, 3.0)] \
    + bez((4.1, 3.0), (2.4, 0.9), (1.3, -1.4), (1.15, -4.9)) + [(1.15, -4.9), (-2.35, -4.9)] \
    + bez((-2.35, -4.9), (-2.2, -2.0), (-0.9, 0.2), (1.3, 2.15)) + bez((1.3, 2.15), (-0.4, 2.6), (-1.6, 1.7), (-2.6, 1.55)) + [(-2.6, 1.55), (-3.9, 1.05)]


def seven(col, m, face=RED, tube_mat=None, ext=0.55):
    cu = outline(SEVEN)
    cu.extrude, cu.bevel_depth, cu.bevel_resolution = ext, 0.22, 4
    add(col, solid(cu, (face, CHROME if tube_mat else GOLD, DARK)), m)
    if tube_mat:
        cu = outline(SEVEN)
        cu.dimensions = "3D"
        cu.offset, cu.fill_mode, cu.bevel_depth = -0.42, "FULL", 0.12
        add(col, solid(cu, (tube_mat,) * 3), m @ Matrix.Translation((0, 0, ext + 0.30)))


def gem_mesh(r=4.4):
    """ブリリアントカットの宝石（上から見た面を正面へ向けて使う）"""
    bm = bmesh.new()
    n = 8
    pt = lambda a, q, h: bm.verts.new((q * math.cos(a), q * math.sin(a), h))
    s = math.pi / n
    tab = [pt(2 * s * k + s, r * 0.52, r * 0.34) for k in range(n)]
    mid = [pt(2 * s * k, r * 0.78, r * 0.20) for k in range(n)]
    gir = [pt(s * k, r, 0) for k in range(2 * n)]
    low = pt(0, 0, -r * 0.8)
    bm.faces.new(tab)
    for k in range(n):
        j = (k + 1) % n
        bm.faces.new((tab[k - 1], mid[k], tab[k]))
        bm.faces.new((mid[k], gir[2 * k], gir[2 * k + 1]))
        bm.faces.new((mid[k], gir[2 * k + 1], mid[j], tab[k]))
        bm.faces.new((mid[j], gir[2 * k + 1], gir[(2 * k + 2) % (2 * n)]))
    for k in range(2 * n):
        bm.faces.new((gir[(k + 1) % (2 * n)], gir[k], low))
    bm.normal_update()
    me = bpy.data.meshes.new("gem")
    bm.to_mesh(me)
    bm.free()
    return me


GEM = mat("gem", (0.02, 0.30, 1.0), 0.55, 0.06, 1.0, coat=1.0)
GEM2 = mat("gem2", (0.10, 0.75, 1.0), 0.35, 0.05, 1.0, coat=1.0)
GEM3 = mat("gem3", (0.30, 0.70, 1.0), 0.45, 0.05, 1.0, coat=1.0)


def gem(col, m, r=4.4):
    me = gem_mesh(r)
    o = add(col, me, m, (GEM, GEM2, GEM3))
    for i, p in enumerate(me.polygons):
        p.material_index = 1 if i == 0 else (i * 7 + i // 3) % 3
    return o


# ---------------------------------------------------------------------------
# 看板の文字
# ---------------------------------------------------------------------------
LS = group("logo_slot")
sign(LS, "NEON", 7.4, 0, 5.3, NIGHT, CYAN, 1.35)
sign(LS, "SEVENS", 16.2, 0, -3.1, RED, PINK, 1.04)
for s in (-1, 1):  # NEON の左右の管
    for k in range(3):
        add(LS, tube([(s * 9.0, 0, 5.3 + 1.1 * (k - 1)), (s * (17.2 - 1.6 * abs(k - 1)), 0, 5.3 + 1.1 * (k - 1))], 0.17), Matrix.Translation((0, -0.4, 0)), (CYAN if k == 1 else PINK,))

LP = group("logo_pachi")
FACE_B = mat("faceb", (0.010, 0.05, 0.42), 0.0, 0.25, 0.4, coat=1.0)
sign(LP, "NOVA", 12.4, -10.1, 0, FACE_B, CYAN, 1.05)
sign(LP, "DROP", 12.4, 10.1, 0, mat("facev", (0.12, 0.008, 0.34), 0.0, 0.25, 0.4, coat=1.0), VIOLET, 1.05)

# ---------------------------------------------------------------------------
# リールの図柄（縦 10 ほど）
# ---------------------------------------------------------------------------
S7 = group("sym_r7")
seven(S7, Matrix.Diagonal((1.35, 1, 1, 1)) @ FRONT)

SB = group("sym_br")
cu = outline([(-8.2, -3.3), (8.2, -3.3), (8.2, 3.3), (-8.2, 3.3)])
cu.extrude, cu.bevel_depth, cu.bevel_resolution = 0.35, 0.45, 5
add(SB, solid(cu, (BLACK, CHROME, DARK)), FRONT)
cu = text_curve("BAR", 9.6, 1.12)
cu.extrude, cu.bevel_depth, cu.bevel_resolution = 0.22, 0.14, 4
add(SB, solid(cu, (mat("ivory", (0.92, 0.90, 0.84), 0.0, 0.3, 0.5, coat=0.6), GOLD, GOLD)), Matrix.Translation((0, -1.0, 0)) @ FRONT)

SL = group("sym_bl")
prof = [(0.01, 4.55), (0.55, 4.5), (0.8, 4.1), (0.75, 3.75)] + [(0.75 + (1 - math.cos(t)) * 0.0 + 1.55 * math.sin(t), 2.3 + 1.45 * math.cos(t)) for t in (k * math.pi / 2 / 10 for k in range(1, 11))]
prof += [(x, z) for x, z in bez((2.3, 2.3), (2.55, 0.2), (2.7, -1.2), (4.1, -2.3), 14)] + [(4.1, -2.3), (4.45, -2.55), (4.5, -2.95), (4.25, -3.2), (3.8, -3.2), (3.4, -2.9), (0.01, -2.6)]
add(SL, lathe(prof), Matrix.Translation((0, 0, 0.1)) @ Euler((math.radians(6), math.radians(-9), 0)).to_matrix().to_4x4() @ Matrix.Diagonal((1.22, 1.22, 1.06, 1)), (GOLD,))
add(SL, ball(1.05), Matrix.Translation((0.55, -0.3, -3.55)), (GOLD,))
add(SL, tube([(4.62 * math.cos(a), 4.62 * math.sin(a), -1.75) for a in (k * math.pi / 32 for k in range(64))], 0.16, cyclic=True), Matrix.Translation((0, 0, 0.1)) @ Euler((math.radians(6), math.radians(-9), 0)).to_matrix().to_4x4(), (RED,))

SK = group("sym_sk")


def rind(nt):
    tc, sep, at = nt.nodes.new("ShaderNodeTexCoord"), nt.nodes.new("ShaderNodeSeparateXYZ"), nt.nodes.new("ShaderNodeMath")
    at.operation = "ARCTAN2"
    nt.links.new(tc.outputs["Object"], sep.inputs[0])
    nt.links.new(sep.outputs[1], at.inputs[0])
    nt.links.new(sep.outputs[2], at.inputs[1])
    no = nt.nodes.new("ShaderNodeTexNoise")
    no.inputs["Scale"].default_value = 1.3
    nt.links.new(tc.outputs["Object"], no.inputs["Vector"])
    ad, sn = nt.nodes.new("ShaderNodeMath"), nt.nodes.new("ShaderNodeMath")
    ad.operation, ad.inputs[1].default_value = "MULTIPLY_ADD", 9.0
    nt.links.new(at.outputs[0], ad.inputs[0])
    nt.links.new(no.outputs[0], ad.inputs[2])
    k = nt.nodes.new("ShaderNodeMath")
    k.operation, k.inputs[1].default_value = "MULTIPLY_ADD", 3.2
    nt.links.new(no.outputs[0], k.inputs[0])
    nt.links.new(ad.outputs[0], k.inputs[2])
    sn.operation = "SINE"
    nt.links.new(k.outputs[0], sn.inputs[0])
    r = nt.nodes.new("ShaderNodeValToRGB")
    r.color_ramp.elements[0].position, r.color_ramp.elements[1].position = 0.0, 0.35
    r.color_ramp.elements[0].color, r.color_ramp.elements[1].color = (0.10, 0.52, 0.03, 1), (0.004, 0.06, 0.006, 1)
    nt.links.new(sn.outputs[0], r.inputs[0])
    return r.outputs[0]


def flesh(nt):
    tc, ln = nt.nodes.new("ShaderNodeTexCoord"), nt.nodes.new("ShaderNodeVectorMath")
    ln.operation = "LENGTH"
    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (1 / 4.4, 1 / 4.4, 0)
    nt.links.new(tc.outputs["Object"], mp.inputs[0])
    nt.links.new(mp.outputs[0], ln.inputs[0])
    r = nt.nodes.new("ShaderNodeValToRGB")
    e = r.color_ramp.elements
    e[0].position, e[0].color = 0.0, (0.90, 0.020, 0.030, 1)
    e[1].position, e[1].color = 0.80, (0.88, 0.030, 0.035, 1)
    for p, c in ((0.86, (0.85, 0.85, 0.55, 1)), (0.92, (0.55, 0.80, 0.25, 1)), (0.95, (0.01, 0.14, 0.012, 1))):
        e.new(p).color = c
    nt.links.new(ln.outputs["Value"], r.inputs[0])
    return r.outputs[0]


add(SK, ball(3.9), Matrix.Translation((-2.7, 1.5, 0.4)) @ Matrix.Diagonal((1.38, 1.05, 1.05, 1)), (ramp_mat("rind", rind),))
half = [(4.4 * math.cos(a), 4.4 * math.sin(a)) for a in (math.pi * k / 40 for k in range(41))]
cu = outline(half)
cu.extrude, cu.bevel_depth, cu.bevel_resolution = 0.7, 0.08, 3
fl = ramp_mat("flesh", flesh, 0.3, 0.3)
SLICE = Matrix.Translation((3.5, -2.8, -3.35)) @ Matrix.Rotation(math.radians(14), 4, "Y") @ FRONT
add(SK, solid(cu, (fl, fl, mat("skin", (0.01, 0.15, 0.012), 0, 0.25, coat=0.6))), SLICE)
for q, n in ((1.35, 4), (2.65, 7)):
    for k in range(n):
        a = math.pi * (k + 0.5) / n
        add(SK, ball(0.30, 16), SLICE @ Matrix.Translation((q * math.cos(a), q * math.sin(a), 0.78)) @ Matrix.Rotation(a, 4, "Z") @ Matrix.Diagonal((1.25, 0.72, 0.4, 1)), (BLACK,))

SC = group("sym_ch")
for x, z, y in ((-2.75, -1.75, 0), (2.55, -2.1, -0.6)):
    add(SC, ball(2.65), Matrix.Translation((x, y, z)) @ Matrix.Diagonal((1.06, 1, 0.97, 1)), (RED,))
STEM = mat("stem", (0.10, 0.26, 0.02), 0, 0.4)
for x, z, y, cx in ((-2.75, 0.55, 0, -1.6), (2.55, 0.2, -0.6, 2.3)):
    add(SC, tube([(px, y * (1 - i / 14), pz) for i, (px, pz) in enumerate(bez((x, z), (x + 0.2, z + 1.8), (cx, 3.6), (0.9, 4.55)) + [(0.9, 4.55)])], 0.17), mats=(STEM,))
leaf = bez((0, 0), (1.0, 1.9), (3.6, 1.7), (5.6, 0.2)) + bez((5.6, 0.2), (3.8, -1.3), (1.4, -1.1), (0, 0))
cu = outline(leaf)
cu.extrude, cu.bevel_depth = 0.06, 0.10
LEAF = mat("leaf", (0.03, 0.34, 0.03), 0, 0.3, coat=0.7)
add(SC, solid(cu, (LEAF,) * 3), Matrix.Translation((0.7, -0.2, 4.05)) @ Matrix.Rotation(math.radians(10), 4, "Y") @ FRONT)
add(SC, tube([(0.9, 0, 4.3), (0.9, 0, 4.75)], 0.32), mats=(STEM,))

SR = group("sym_rp")
BLUE = mat("blue", (0.0, 0.16, 0.80), 0, 0.25, coat=1.0)


def arrow(a0, a1, r0, r1, head):
    """円弧の矢印（角度は度。a0 から a1 へ、先が矢じり）"""
    a0, a1 = math.radians(a0), math.radians(a1)
    n, s = 26, 1 if a1 > a0 else -1
    pol = lambda a, r: (r * math.cos(a) * 1.75, r * math.sin(a))
    mid, h = (r0 + r1) / 2, math.radians(head) * s
    o_ = [pol(a0 + (a1 - a0) * k / n, r1) for k in range(n + 1)]
    i_ = [pol(a1 + (a0 - a1) * k / n, r0) for k in range(n + 1)]
    return o_ + [pol(a1, r1 + 0.85), pol(a1 + h, mid), pol(a1, r0 - 0.75)] + i_


for a0, a1 in ((158, 38), (-22, -142)):
    ps = arrow(a0, a1, 3.05, 4.35, 24)
    cu = outline(ps)
    cu.extrude, cu.bevel_depth, cu.bevel_resolution = 0.3, 0.13, 3
    add(SR, solid(cu, (BLUE, CHROME, DARK)), FRONT)
cu = text_curve("REPLAY", 4.7, 1.05)
cu.extrude, cu.bevel_depth, cu.bevel_resolution = 0.3, 0.06, 3
add(SR, solid(cu, (mat("white", (0.92, 0.94, 1.0), 0, 0.3, coat=0.6), CHROME, BLUE)), Matrix.Translation((0, -0.8, 0)) @ FRONT)

SD = group("sym_dm")
gem(SD, Matrix.Diagonal((1.45, 1, 1, 1)) @ Matrix.Rotation(math.radians(8), 4, "X") @ FRONT, 4.75)

# ---------------------------------------------------------------------------
# 側面の絵（縦長）
# ---------------------------------------------------------------------------
BIG = group("big7")  # 大きなネオンの 7 と輪
seven(BIG, Matrix.Translation((0, 0, 0)) @ Matrix.Rotation(math.radians(-7), 4, "Y") @ FRONT @ Matrix.Diagonal((1.25, 1.25, 1.25, 1)), RED, PINK, 0.7)
for r, m, w in ((8.1, CYAN, 0.15), (8.75, VIOLET, 0.10)):
    add(BIG, tube([(r * math.cos(a), 1.6, r * math.sin(a)) for a in (k * math.pi / 64 for k in range(128))], w, cyclic=True), mats=(m,))

FALL = group("fall")  # 降ってくる 7・宝石・さくらんぼ
CHERRY = ball(1.7, 32)
for i in range(46):
    y = rnd.uniform(-4, 26)
    k = (y + 40) / 40
    m = Matrix.Translation((rnd.uniform(-9, 9) * k, y, rnd.uniform(-18, 18) * k)) @ Euler([rnd.uniform(-0.7, 0.7) for _ in range(3)]).to_matrix().to_4x4()
    if i % 3 == 0:
        seven(FALL, m @ FRONT @ Matrix.Scale(0.34, 4))
    elif i % 3 == 1:
        gem(FALL, m @ FRONT @ Matrix.Rotation(rnd.uniform(-0.5, 0.5), 4, "X"), 1.5)
    else:
        for s in (-1, 1):
            add(FALL, CHERRY, m @ Matrix.Translation((s * 0.95, 0, -0.5)) @ Matrix.Scale(0.5, 4), None if CHERRY.materials else (RED,))
        add(FALL, tube([(-0.95, 0, 0.2), (-0.5, 0, 1.3), (0.2, 0, 1.9)], 0.07), m, (STEM,))
        add(FALL, tube([(0.95, 0, 0.2), (0.8, 0, 1.2), (0.2, 0, 1.9)], 0.07), m, (STEM,))

BALLS = group("balls")  # 飛び散る鋼の玉（まん中から手前へ）
SPH = ball(1.0, 48)
SPH.materials.append(STEEL)
for i in range(150):
    a, q = rnd.uniform(0, 6.283), rnd.uniform(0.18, 1.0) ** 0.8
    y = 24 - 34 * q + rnd.uniform(-4, 6)
    k = (y + 40) / 40
    s = rnd.uniform(0.55, 1.05)
    add(BALLS, SPH, Matrix.Translation((math.cos(a) * 13 * q * k, y, math.sin(a) * 19 * q * k)) @ Matrix.Scale(s, 4))

RINGS = group("rings")  # NOVA の輪（少し傾いた光の輪）と、中の大きな玉
for r, m, w, tx, ty in ((8.0, CYAN, 0.16, 68, 12), (8.6, VIOLET, 0.13, 74, -22), (7.3, PINK, 0.09, 80, 34)):
    add(RINGS, tube([(r * math.cos(a), r * math.sin(a), 0) for a in (k * math.pi / 64 for k in range(128))], w, cyclic=True), Euler((math.radians(tx - 40), math.radians(ty), 0)).to_matrix().to_4x4(), (m,))
add(RINGS, ball(4.6, 96), mats=(STEEL,))

LC = group("logo_crane")
sign(LC, "NEON", 12.4, -10.1, 0, FACE_B, CYAN, 1.05)
sign(LC, "CLAW", 12.4, 10.1, 0, mat("facep", (0.42, 0.004, 0.10), 0.0, 0.25, 0.4, coat=1.0), PINK, 1.05)

CAPS = group("caps")  # カプセルの山と、1 つつかみ上げた爪
SHELL = {}


def shell(col):
    m = mat("shell", col, 0.0, 0.03, 0.5)
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Transmission Weight"].default_value = 1.0
    b.inputs["IOR"].default_value = 1.12
    return m


def half(sign_, r0, r1, n=48):
    a = [math.pi / 2 * k / 12 for k in range(13)]
    prof = [(r1 * math.cos(t), r1 * math.sin(t)) for t in a] + [(r0 * math.cos(t), r0 * math.sin(t)) for t in reversed(a)]
    me = lathe([(max(x, 0.0002), y * sign_) for x, y in prof], n)
    return me


COLS = ((0.95, 0.02, 0.10), (0.0, 0.30, 0.95), (0.98, 0.42, 0.01), (0.10, 0.75, 0.20), (0.45, 0.05, 0.95))
CLEAR = shell((0.96, 0.98, 1.0))
TOPS = half(1, 0.94, 1.0)
TOPS.materials.append(CLEAR)
BOTS = []
for c in COLS:
    me = half(-1, 0.94, 1.0)
    me.materials.append(shell(c))
    BOTS.append(me)
RIMM = [tube([(1.0 * math.cos(a), 1.0 * math.sin(a), 0) for a in (k * math.pi / 32 for k in range(64))], 0.035, cyclic=True) for _ in COLS]
for me, c in zip(RIMM, COLS):
    me.materials.append(mat("rim", c, 0.0, 0.25, 0.5, coat=1.0))
BOXM = mat("prize", (1.0, 0.62, 0.12), 0.9, 0.25)


def capsule(m, i):
    for me in (TOPS, BOTS[i % 5], RIMM[i % 5]):
        add(CAPS, me, m)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=0.82)
    bmesh.ops.bevel(bm, geom=bm.edges[:], offset=0.06, segments=2, affect="EDGES")
    me = bpy.data.meshes.new("b")
    bm.to_mesh(me)
    bm.free()
    add(CAPS, me, m, (BOXM,))


k = 0
for layer, (z, y0) in enumerate(((-8.6, -3.5), (-6.1, -1.2), (-3.9, 1.6), (-9.6, -7.0))):
    for i in range(-5, 6):
        m = Matrix.Translation(((i + 0.5 * (layer % 2)) * 3.05 + rnd.uniform(-.2, .2), y0 + rnd.uniform(-.5, .5), z + rnd.uniform(-.35, .35)))
        capsule(m @ Euler([rnd.uniform(-1.1, 1.1) for _ in range(3)]).to_matrix().to_4x4() @ Matrix.Scale(1.52, 4), k)
        k += 1
HELD = Matrix.Translation((0, -1.5, 1.6)) @ Matrix.Scale(2.0, 4)
capsule(HELD @ Euler((0.35, -0.45, 0)).to_matrix().to_4x4(), 0)
hub = lathe([(0.001, 6.9), (0.5, 6.9), (0.5, 6.0), (1.5, 5.7), (1.7, 5.2), (1.7, 4.3), (1.2, 3.9), (0.001, 3.9)], 48)
add(CAPS, hub, Matrix.Translation((0, -1.5, 1.6)), (CHROME,))
add(CAPS, tube([(0, 0, 6.8), (0, 0, 12)], 0.16), Matrix.Translation((0, -1.5, 1.6)), (STEEL,))
for j in range(3):
    a = math.radians(200 + 120 * j)
    pts = bez((1.4, 4.5), (3.6, 3.6), (3.6, -0.4), (1.2, -2.0), 28)
    add(CAPS, tube([(q * math.cos(a), q * math.sin(a), z) for q, z in pts], 0.24), Matrix.Translation((0, -1.5, 1.6)), (CHROME,))

ALL = [c for c in sc.collection.children]


# ---------------------------------------------------------------------------
# 明かりと描画
# ---------------------------------------------------------------------------
def area(loc, sx, sy, e, col):
    l = bpy.data.lights.new("L", "AREA")
    l.shape, l.size, l.size_y, l.energy, l.color = "RECTANGLE", sx, sy, e, col
    o = bpy.data.objects.new("L", l)
    sc.collection.objects.link(o)
    o.location = loc
    o.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()


    return o


area((-22, -26, 26), 34, 22, 9000, (1, .96, .92))
area((26, -20, 12), 16, 30, 5000, (.78, .84, 1))
area((0, -34, -10), 40, 10, 3000, (1, .86, .92)).visible_glossy = False
area((0, 24, 28), 50, 14, 9000, (.55, .62, 1))
NEON = [area((-34, -4, -6), 10, 40, 9000, (.0, .45, 1)), area((34, -4, -6), 10, 40, 9000, (1, .03, .45))]  # 側面の絵だけに当てる色の光
# 映り込み用の空: 上は明るく、地平で急に暗く、下はほの明るい（金属がのっぺりしないように）
w = bpy.data.worlds.new("W")
sc.world = w
w.use_nodes = True
nt = w.node_tree
tc, sp, rp = nt.nodes.new("ShaderNodeTexCoord"), nt.nodes.new("ShaderNodeSeparateXYZ"), nt.nodes.new("ShaderNodeValToRGB")
nt.links.new(tc.outputs["Generated"], sp.inputs[0])
nt.links.new(sp.outputs[2], rp.inputs[0])
mp = nt.nodes.new("ShaderNodeMapRange")
mp.inputs[1].default_value = -1
nt.links.new(sp.outputs[2], mp.inputs[0])
nt.links.new(mp.outputs[0], rp.inputs[0])
e = rp.color_ramp.elements
e[0].position, e[0].color = 0.0, (0.16, 0.15, 0.20, 1)
e[1].position, e[1].color = 1.0, (0.50, 0.52, 0.60, 1)
for q, c in ((0.40, (0.03, 0.03, 0.05, 1)), (0.50, (0.012, 0.012, 0.022, 1)), (0.535, (0.55, 0.56, 0.62, 1)), (0.70, (0.22, 0.23, 0.28, 1))):
    e.new(q).color = c
nt.links.new(rp.outputs[0], next(n for n in nt.nodes if n.type == "BACKGROUND").inputs[0])

sc.render.engine = "CYCLES"
sc.cycles.samples = 96
sc.cycles.use_denoising = True
sc.render.film_transparent = True
sc.view_settings.view_transform = "AgX"
sc.view_settings.look = "AgX - High Contrast"
p = bpy.context.preferences.addons["cycles"].preferences
for t in ("OPTIX", "CUDA", "HIP", "ONEAPI"):
    try:
        p.compute_device_type = t
    except Exception:
        continue
    p.get_devices()
    if any(d.type == t for d in p.devices):
        for d in p.devices:
            d.use = d.type == t
        sc.cycles.device = "GPU"
        break
# 描いた PNG に PC のパスなどを残さない
for a in dir(sc.render):
    if a.startswith("use_stamp"):
        setattr(sc.render, a, False)

SYM = ((0, -60, 0), 21.2, (1024, 512), None, 0.35)
SHOTS = {  # 名前: (見せる物, カメラ, 横の見える幅, 大きさ, 絞り, 明るさ)
    "logo_slot": (LS, (0, -44, -3), 37, (2048, 980), None, 0.0),
    "logo_pachi": (LP, (0, -44, -3), 42, (2048, 560), None, 0.0),
    "sym_r7": (S7, *SYM), "sym_br": (SB, *SYM), "sym_bl": (SL, *SYM), "sym_sk": (SK, *SYM),
    "sym_ch": (SC, *SYM), "sym_rp": (SR, *SYM), "sym_dm": (SD, *SYM),
    "big7": (BIG, (6, -44, -4), 20, (1100, 1100), None, 0.0),
    "fall": (FALL, (0, -40, 0), 17, (1000, 2000), 0.10, -0.2),
    "balls": (BALLS, (0, -40, 0), 17, (1000, 2000), 0.12, -0.1),
    "rings": (RINGS, (0, -44, 0), 21, (1100, 1100), None, 0.0),
    "logo_crane": (LC, (0, -44, -3), 42, (2048, 560), None, 0.0),
    "caps": (CAPS, (0, -44, 5), 25, (1600, 1600), None, 0.3),
}
want = sys.argv[sys.argv.index("--") + 1].split(",") if "--" in sys.argv else SHOTS
for n in want:
    g, loc, width, size, blur, ev = SHOTS[n]
    sc.view_settings.exposure = ev
    for c in ALL:
        c.hide_render = c is not g
    for o in NEON:
        o.hide_render = g not in (BIG, FALL, BALLS, RINGS, CAPS)
    cam = bpy.data.cameras.new(n)
    o = bpy.data.objects.new(n, cam)
    sc.collection.objects.link(o)
    o.location = loc
    o.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    dist = Vector(loc).length
    cam.sensor_fit = "HORIZONTAL"
    cam.angle = 2 * math.atan(width / 2 / dist)
    if blur:
        cam.dof.use_dof = True
        cam.dof.focus_distance = dist
        cam.dof.aperture_fstop = blur
    sc.camera = o
    sc.render.resolution_x, sc.render.resolution_y = size
    sc.render.filepath = os.path.join(OUT, n + ".png")
    bpy.ops.render.render(write_still=True)
print("art ok")
