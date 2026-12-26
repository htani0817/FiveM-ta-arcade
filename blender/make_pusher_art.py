# -*- coding: utf-8 -*-
# コインプッシャーに印刷する絵の元を Blender で描く（コインの山・舞うコイン・立体の文字）
#   py -3.13 make_pusher_textures.py - coin          … 先にコインのテクスチャだけ作る
#   blender -b --python make_pusher_art.py           … tex/src/*.png を描く
#   py -3.13 make_pusher_textures.py                 … 絵を組み合わせてアトラスを作る
import bpy, bmesh, math, os, random, sys
from mathutils import Euler, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
TEX = os.path.join(HERE, "tex")
OUT = os.path.join(TEX, "src")
os.makedirs(OUT, exist_ok=True)
rnd = random.Random(5)
for o in list(bpy.data.objects):
    bpy.data.objects.remove(o)
sc = bpy.context.scene
R, T = 0.95, 0.15  # 実物の 50 倍（物理の計算が安定する大きさ）


def principled(name, base, metal, rough):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*base, 1)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    return m, b


def coin_mesh(seg=40):
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    bv = 0.03
    prof = [(R - bv, -T / 2), (R, -T / 2 + bv), (R, T / 2 - bv), (R - bv, T / 2)]
    ring = [[bm.verts.new((r * math.cos(2 * math.pi * k / seg), r * math.sin(2 * math.pi * k / seg), h)) for k in range(seg)] for r, h in prof]

    def face_uv(v, x0, sx):
        return ((x0 + 126 + v.co.x / R * 125 * sx) / 512, 1 - (128 - v.co.y / R * 125) / 512)
    for i in range(3):
        for k in range(seg):
            f = bm.faces.new((ring[i][k], ring[i][(k + 1) % seg], ring[i + 1][(k + 1) % seg], ring[i + 1][k]))
            f.smooth = True
            for lp, (s, t) in zip(f.loops, ((k, 0), (k + 1, 0), (k + 1, 1), (k, 1))):
                lp[uv].uv = (s / seg, 1 - (272 + 28 * t) / 512) if i == 1 else face_uv(lp.vert, 2, 1) if i == 2 else face_uv(lp.vert, 258, -1)
    for rr, x0, sx in ((ring[3], 2, 1), (ring[0][::-1], 258, -1)):
        f = bm.faces.new(rr)
        for lp in f.loops:
            lp[uv].uv = face_uv(lp.vert, x0, sx)
    me = bpy.data.meshes.new("coin")
    bm.to_mesh(me)
    bm.free()
    m, b = principled("coin", (1, .7, .3), 1.0, 0.24)
    nt = m.node_tree

    def tex(n, data):
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = bpy.data.images.load(os.path.join(TEX, n + ".dds"))
        t.image.colorspace_settings.name = "Non-Color" if data else "sRGB"
        return t
    nt.links.new(tex("ta_pusher_coin_d", False).outputs[0], b.inputs["Base Color"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tex("ta_pusher_coin_n", True).outputs[0], nm.inputs[1])
    nt.links.new(nm.outputs[0], b.inputs["Normal"])
    me.materials.append(m)
    return me


COIN = coin_mesh()


def add_coin(loc, rot, col):
    o = bpy.data.objects.new("c", COIN)
    col.objects.link(o)
    o.location, o.rotation_euler = loc, rot
    return o


def group(name):
    c = bpy.data.collections.new(name)
    sc.collection.children.link(c)
    return c


# --- コインの山: 奥へ高くなる斜面へ落として、物理の計算で積もらせる
heap = group("heap")
bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 0, 0))
slope = bpy.context.object
slope.scale = (60, 40, 1)
slope.rotation_euler = (math.radians(24), 0, 0)
bpy.ops.rigidbody.object_add(type="PASSIVE")
slope.rigid_body.friction = 1.0
slope.rigid_body.collision_shape = "BOX"
coins = []
N = 900
for i in range(N):
    x, y = rnd.uniform(-19, 19), rnd.uniform(-7, 5)
    y = min(y, 5.5 - abs(math.sin(x * 0.35)) * 2.2)
    coins.append(add_coin((x, y, y * 0.445 + 1.0 + 0.32 * (i // 30)), (rnd.uniform(-.5, .5), rnd.uniform(-.5, .5), rnd.uniform(0, 6.28)), heap))
with bpy.context.temp_override(selected_objects=coins, selected_editable_objects=coins, active_object=coins[0], object=coins[0]):
    bpy.ops.rigidbody.objects_add(type="ACTIVE")
for o in coins:
    o.rigid_body.collision_shape = "CONVEX_HULL"
    o.rigid_body.friction = 0.9
    o.rigid_body.restitution = 0.05
    o.rigid_body.angular_damping = 0.4
sc.rigidbody_world.point_cache.frame_end = 130
sc.gravity = (0, 0, -30)
for f in range(1, 131):
    sc.frame_set(f)
dg = bpy.context.evaluated_depsgraph_get()
final = [o.evaluated_get(dg).matrix_world.copy() for o in coins]
bpy.ops.object.select_all(action="DESELECT")
with bpy.context.temp_override(selected_objects=coins + [slope], selected_editable_objects=coins + [slope], active_object=coins[0], object=coins[0]):
    bpy.ops.rigidbody.objects_remove()
for o, m in zip(coins, final):
    o.matrix_world = m
bpy.data.objects.remove(slope)
print("heap ok")

# --- 舞うコイン（縦長の絵に使う）
rain = group("rain")
for i in range(120):
    y = rnd.uniform(-6, 26)
    k = (y + 40) / 40
    add_coin((rnd.uniform(-9, 9) * k, y, rnd.uniform(-17, 17) * k), [rnd.uniform(0, 6.28) for _ in range(3)], rain)

# --- 真ん中から飛び出すコイン（看板に使う）
burst = group("burst")
for i in range(150):
    a, q, y = rnd.uniform(0, 6.283), rnd.uniform(0.30, 1.0), rnd.uniform(-14, 22)
    k = (y + 40) / 40
    add_coin((math.cos(a) * 21 * q * k, y, math.sin(a) * 9.5 * q * k), [rnd.uniform(0, 6.28) for _ in range(3)], burst)

# --- 立体の文字
logo = group("logo")
cu = bpy.data.curves.new("t", "FONT")
cu.body = "JACKPOT"
cu.font = bpy.data.fonts.load("C:/Windows/Fonts/impact.ttf")
cu.size = 11.0
cu.space_character = 1.05
cu.align_x, cu.align_y = "CENTER", "CENTER"
cu.extrude, cu.bevel_depth, cu.bevel_resolution = 0.55, 0.20, 4
to = bpy.data.objects.new("t", cu)
logo.objects.link(to)
to.rotation_euler = (math.radians(90), 0, 0)
face, b = principled("face", (0.62, 0.003, 0.004), 0.0, 0.42)
b.inputs["Specular IOR Level"].default_value = 0.25
edge, _ = principled("edge", (0.90, 0.91, 0.94), 1.0, 0.14)
side, _ = principled("side", (0.10, 0.10, 0.12), 1.0, 0.30)
# 面・面取り・側面で材質を分けるため、メッシュにしてから向きで割り当てる
dg = bpy.context.evaluated_depsgraph_get()
me = bpy.data.meshes.new_from_object(to.evaluated_get(dg))
bpy.data.objects.remove(to)
me.materials.clear()
for m in (face, edge, side):
    me.materials.append(m)
for p in me.polygons:
    p.material_index = 0 if p.normal.z > 0.995 else 2 if abs(p.normal.z) < 0.05 else 1
to = bpy.data.objects.new("t", me)
logo.objects.link(to)
to.rotation_euler = (math.radians(90), 0, 0)

# --- 明かり（大きな面の光を映り込ませる）
def area(loc, tgt, sx, sy, e, col):
    l = bpy.data.lights.new("L", "AREA")
    l.shape, l.size, l.size_y, l.energy, l.color = "RECTANGLE", sx, sy, e, col
    o = bpy.data.objects.new("L", l)
    sc.collection.objects.link(o)
    o.location = loc
    o.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


area((-22, -26, 26), (0, 0, 0), 34, 22, 9000, (1, .95, .86))
area((26, -20, 12), (0, 0, 0), 16, 30, 5000, (.80, .88, 1))
area((0, -34, -10), (0, 0, 0), 40, 10, 3500, (1, .85, .7))
area((0, 24, 28), (0, 0, 0), 50, 14, 9000, (.55, .72, 1))
w = bpy.data.worlds.new("W")
sc.world = w
w.use_nodes = True
next(n for n in w.node_tree.nodes if n.type == "BACKGROUND").inputs[0].default_value = (0.30, 0.29, 0.28, 1)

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

SHOTS = {  # 名前: (見せる物, カメラ, 見る所, 横の見える幅, 大きさ, 絞り, 明るさ)
    "heap_side": (heap, (0, -40, 13), (0, 0, 0.9), 19, (1200, 760), None, 0.1),
    "heap_wide": (heap, (0, -40, 13), (0, 0, 0.9), 34, (2048, 720), None, 0.1),
    "rain": (rain, (0, -40, 0), (0, 0, 0), 17, (1000, 2000), 0.08, -0.35),
    "burst": (burst, (0, -40, 0), (0, 0, 0), 38, (2048, 940), 0.08, -0.35),
    "logo": (logo, (0, -40, -3), (0, 0, 0), 37, (2048, 620), None, 0.0),
}
want = sys.argv[sys.argv.index("--") + 1].split(",") if "--" in sys.argv else SHOTS
for n in want:
    g, loc, tgt, width, size, blur, ev = SHOTS[n]
    sc.view_settings.exposure = ev
    for c in (heap, rain, burst, logo):
        c.hide_render = c is not g
    cam = bpy.data.cameras.new(n)
    o = bpy.data.objects.new(n, cam)
    sc.collection.objects.link(o)
    o.location = loc
    o.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    dist = (Vector(tgt) - Vector(loc)).length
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
