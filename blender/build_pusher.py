# -*- coding: utf-8 -*-
# コインプッシャーを Blender で組み立て、Sollumz で FiveM 用に書き出す
# 先に py -3.13 make_pusher_textures.py でテクスチャを作ってから:
#   （絵の元から作り直すときは make_pusher_art.py の頭の手順）
#   blender -b --python build_pusher.py -- [書き出し先]
#   （書き出し先を省くと ../stream と ./ta_pusher.blend。--factory-startup を付けると Sollumz の依存が読めない）
# 出力: ta_pusher_machine.ydr（筐体）, ta_pusher_plate.ydr（押し板）, ta_pusher_coin.ydr（コイン 1 枚）,
#       ta_pusher_ball_a|b|c.ydr（玉。緑・青・紫）,
#       ta_pusher_pile.ydr（遊んでいない台に置くコインの山）, ta_pusher.ytyp
# 正面は -Y、原点は床の中心。盤面の寸法は pusher_layout.json（shared/pusher_field.lua から書き出したもの）を使う
import bpy, bmesh, json, math, os, random, sys
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from mathutils.geometry import tessellate_polygon

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import common
from common import add_bounds, convert_obj_to_drawable, create_shader

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(ARGS[0]) if ARGS else os.path.join(os.path.dirname(HERE), "stream")
BLEND = os.path.join(OUT if ARGS else HERE, "ta_pusher.blend")
TEX = os.path.join(HERE, "tex")
os.makedirs(OUT, exist_ok=True)
UV = json.load(open(os.path.join(TEX, "pusher_uv.json"), encoding="utf-8"))
FIELD = json.load(open(os.path.join(HERE, "pusher_layout.json"), encoding="utf-8"))
G = FIELD["geo"]
ART, MTL, GLOW, GLASS = 0, 1, 2, 3
SHEET = {ART: "art", MTL: "mtl", GLOW: "glow", GLASS: "mtl"}
SHARP = math.radians(38)
rnd = random.Random(7)

common.reset_scene()

# 筐体の大きさ
SX, ST = 0.400, 0.028          # 側板の外の面と厚み
IX = SX - ST                   # 側板の内の面
BACK = G["back"]               # 奥の壁
BED, TOP = G["bed"], G["top"]
EDGE = BACK - G["edge"]        # 下の台の手前の端（模型の y）
OPEN = BACK - G["openFrom"]    # ここから手前が溝
HW, GX = G["halfW"], G["sideX"]


def rounded(pts):
    """(y, z, 角の丸み) の列を、角を丸めた多角形にする"""
    out, n = [], len(pts)
    for i in range(n):
        p = Vector(pts[i][:2])
        r = pts[i][2] if len(pts[i]) > 2 else 0
        a, b = Vector(pts[i - 1][:2]) - p, Vector(pts[(i + 1) % n][:2]) - p
        if r <= 0:
            out.append(p)
            continue
        ang = a.angle(b)
        d = min(r / math.tan(ang / 2), a.length * 0.49, b.length * 0.49)
        p0, p1 = p + a.normalized() * d, p + b.normalized() * d
        seg = max(2, round((math.pi - ang) / 0.30))
        for k in range(seg + 1):  # 2 次ベジェで近似
            t = k / seg
            out.append(p0 * (1 - t) ** 2 + p * 2 * t * (1 - t) + p1 * t * t)
    return out


def area2(ps):
    return sum(ps[i][0] * ps[(i + 1) % len(ps)][1] - ps[(i + 1) % len(ps)][0] * ps[i][1] for i in range(len(ps)))


class B3(common.Builder):
    def __init__(self, sheet=None):
        super().__init__(None)
        self.sheet = sheet  # 名前を探すアトラス（省くと材質ごとに決まる）

    # 場所の名前 → UV の長方形。材質ごとにアトラスが違う
    def R(self, name, mat, crop=None):
        t = UV[self.sheet or SHEET[mat]]
        x, y, w, h = t[name]
        W, H = t["size"]
        if crop:
            x, y, w, h = x + w * crop[0], y + h * crop[1], w * (crop[2] - crop[0]), h * (crop[3] - crop[1])
        return ((x + .5) / W, 1 - (y + h - .5) / H, (x + w - .5) / W, 1 - (y + .5) / H)

    # 側面の板の UV。30cm で場所の端から端まで（はみ出す分は折り返す）
    def flat_uv(self, name, p, mat=MTL):
        u0, v0, u1, v1 = self.R(name, mat)
        s, t = (1 - abs((q / 0.3) % 2 - 1) for q in p)
        return (u0 + (u1 - u0) * s, v0 + (v1 - v0) * t)

    # f() の中で足した形を m で動かす
    def at(self, m, f):
        self.bm.verts.index_update()
        old = set(self.bm.verts)
        f()
        flip = m.determinant() < 0
        new = [v for v in self.bm.verts if v not in old]
        for v in new:
            v.co = m @ v.co
        if flip:
            for fc in {fc for v in new for fc in v.link_faces}:
                fc.normal_flip()

    def cube(self, mn, mx, name="coat", r=0.003, segs=1, mat=MTL, skip=()):
        """面取りした箱。UV は面ごとに、いちばん近い軸の向きで場所いっぱいに置く"""
        before = set(self.bm.faces)
        mn, mx = Vector(map(min, mn, mx)), Vector(map(max, mn, mx))
        res = bmesh.ops.create_cube(self.bm, size=1.0)
        c, s = (mn + mx) / 2, mx - mn
        for v in res["verts"]:
            v.co = Vector([c[i] + v.co[i] * s[i] for i in range(3)])
        if r > 0:
            edges = list({e for v in res["verts"] for e in v.link_edges})
            bmesh.ops.bevel(self.bm, geom=edges + list(res["verts"]), offset=r, segments=segs, profile=0.5, affect="EDGES", clamp_overlap=True)
        u0, v0, u1, v1 = self.R(name, mat)
        for f in list(set(self.bm.faces) - before):
            f.material_index = mat
            f.normal_update()
            n = f.normal
            ax = max(range(3), key=lambda i: abs(n[i]))
            key = "xyz"[ax] + ("+" if n[ax] > 0 else "-")
            if key in skip and abs(n[ax]) > 0.99:
                self.bm.faces.remove(f)
                continue
            a, b = [i for i in range(3) if i != ax]
            for lp in f.loops:
                p = lp.vert.co
                lp[self.uv].uv = (u0 + (u1 - u0) * (p[a] - mn[a]) / max(s[a], 1e-6), v0 + (v1 - v0) * (p[b] - mn[b]) / max(s[b], 1e-6))

    def cyl(self, c, axis, r, L, name, seg=16, mat=MTL, bev=0.0, capname=None, capmat=None, ends=(1, 1)):
        """円柱。bev > 0 なら + 側の縁を面取り（丸いつまみ・ボタン・ねじ）。ends は (- 側, + 側) のふたの有無"""
        u0, v0, u1, v1 = self.R(name, mat)
        cu0, cv0, cu1, cv1 = self.R(capname or name, mat if capmat is None else capmat)
        cm = mat if capmat is None else capmat
        ax = {"X": (Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))), "Y": (Vector((0, -1, 0)), Vector((1, 0, 0)), Vector((0, 0, 1))),
              "Z": (Vector((0, 0, 1)), Vector((1, 0, 0)), Vector((0, 1, 0)))}[axis]
        c = Vector(c)
        prof = [(-L / 2, r), (L / 2 - bev, r)] + ([(L / 2 - bev * 0.3, r - bev * 0.3), (L / 2, r - bev)] if bev > 0 else [])
        ring = [[self.bm.verts.new(c + ax[0] * h + (ax[1] * math.cos(2 * math.pi * k / seg) + ax[2] * math.sin(2 * math.pi * k / seg)) * q) for k in range(seg)] for h, q in prof]
        for i in range(len(prof) - 1):
            for k in range(seg):
                f = self.bm.faces.new((ring[i][k], ring[i][(k + 1) % seg], ring[i + 1][(k + 1) % seg], ring[i + 1][k]))
                f.material_index = mat
                for lp, (s, t) in zip(f.loops, ((k, i), (k + 1, i), (k + 1, i + 1), (k, i + 1))):
                    lp[self.uv].uv = (u0 + (u1 - u0) * s / seg, v0 + (v1 - v0) * t / (len(prof) - 1))
        for e, rr, q in ((1, ring[-1], prof[-1][1]), (0, ring[0], prof[0][1])):
            if not ends[e]:
                continue
            f = self.bm.faces.new(rr if e else rr[::-1])
            f.material_index = cm
            for lp in f.loops:
                d = lp.vert.co - c
                lp[self.uv].uv = ((cu0 + cu1) / 2 + d.dot(ax[1]) / r * (cu1 - cu0) / 2, (cv0 + cv1) / 2 + d.dot(ax[2]) / r * (cv1 - cv0) / 2)

    def dome(self, c, d, r, h, name, mat=MTL, seg=8, ring=2):
        """半球（ねじの頭・電球）。d は出っ張る向き"""
        d = Vector(d).normalized()
        a = d.orthogonal().normalized()
        b = d.cross(a)
        u0, v0, u1, v1 = self.R(name, mat)
        rows = []
        for i in range(ring):
            t = i / ring * math.pi / 2
            rows.append([self.bm.verts.new(Vector(c) + d * h * math.sin(t) + (a * math.cos(2 * math.pi * k / seg) + b * math.sin(2 * math.pi * k / seg)) * r * math.cos(t)) for k in range(seg)])
        tip = self.bm.verts.new(Vector(c) + d * h)
        fs = []
        for i in range(ring - 1):
            for k in range(seg):
                fs.append(self.bm.faces.new((rows[i][k], rows[i][(k + 1) % seg], rows[i + 1][(k + 1) % seg], rows[i + 1][k])))
        for k in range(seg):
            fs.append(self.bm.faces.new((rows[-1][k], rows[-1][(k + 1) % seg], tip)))
        for f in fs:
            f.material_index = mat
            for lp in f.loops:
                q = lp.vert.co - Vector(c)
                lp[self.uv].uv = ((u0 + u1) / 2 + q.dot(a) / r * (u1 - u0) / 2, (v0 + v1) / 2 + q.dot(b) / r * (v1 - v0) / 2)

    def grid(self, o, ex, ey, nx, ny, rect, mat, out=None, tile=False):
        """長方形の板を nx × ny に割って置く（頂点の陰影を付けるため）。tile なら升ごとに絵を繰り返す"""
        o, ex, ey = Vector(o), Vector(ex), Vector(ey)
        u0, v0, u1, v1 = rect if not isinstance(rect, str) else self.R(rect, mat)
        vs = [[self.bm.verts.new(o + ex * (i / nx) + ey * (j / ny)) for i in range(nx + 1)] for j in range(ny + 1)]
        n = ex.cross(ey)
        rev = out is not None and n.dot(Vector(out)) < 0
        for j in range(ny):
            for i in range(nx):
                ids = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
                if rev:
                    ids.reverse()
                f = self.bm.faces.new([vs[b][a] for a, b in ids])
                f.material_index = mat
                for lp, (a, b) in zip(f.loops, ids):
                    if tile:
                        lp[self.uv].uv = (u1 if a > i else u0, v1 if b > j else v0)
                        continue
                    lp[self.uv].uv = (u0 + (u1 - u0) * a / nx, v0 + (v1 - v0) * b / ny)

    def poly(self, loops, place, uvf, mat, out):
        """穴のある多角形（loops[0] が外形）を張る。place は 2 次元 → 3 次元、uvf は 2 次元 → UV"""
        flat = [p for lp in loops for p in lp]
        vs = [self.bm.verts.new(place(p)) for p in flat]
        for tri in tessellate_polygon([[Vector((p[0], p[1], 0)) for p in lp] for lp in loops]):
            if len(set(tri)) < 3:
                continue
            f = self.bm.faces.new([vs[i] for i in tri])
            f.normal_update()
            if f.normal.dot(Vector(out)) < 0:
                f.normal_flip()
            f.material_index = mat
            idx = {vs[i]: flat[i] for i in tri}
            for lp in f.loops:
                lp[self.uv].uv = uvf(idx[lp.vert])

    def sweep(self, path, profile, place, name, mat=MTL, closed=True, tile=0.25):
        """断面 profile（(外へ, 横へ) の列）を path（2 次元）に沿って回す。外 = path の外側"""
        n = len(path)
        s = 1 if area2(path) > 0 else -1
        nr = []
        for i in range(n):
            p0, p, p1 = Vector(path[i - 1]), Vector(path[i]), Vector(path[(i + 1) % n])
            if not closed and i == 0:
                p0 = p - (p1 - p)
            if not closed and i == n - 1:
                p1 = p + (p - p0)
            a, b = (p - p0).normalized(), (p1 - p).normalized()
            na, nb = Vector((a.y, -a.x)) * s, Vector((b.y, -b.x)) * s
            m = (na + nb)
            m = m.normalized() if m.length > 1e-6 else na
            nr.append(m / max(0.35, m.dot(na)))
        rows = [[self.bm.verts.new(place(Vector(path[i]) + nr[i] * o, w)) for o, w in profile] for i in range(n)]
        u0, v0, u1, v1 = self.R(name, mat)
        dist = 0.0
        center = sum((Vector(p) for p in path), Vector((0, 0))) / n
        for i in range(n if closed else n - 1):
            j = (i + 1) % n
            L = (Vector(path[j]) - Vector(path[i])).length
            t0 = (dist / tile) % 1.0
            t1 = min(1.0, t0 + L / tile)
            dist += L
            for k in range(len(profile) - 1):
                q = [rows[i][k], rows[j][k], rows[j][k + 1], rows[i][k + 1]]
                if len({tuple(round(x, 6) for x in v.co) for v in q}) < 3:
                    continue
                f = self.bm.faces.new(q)
                f.normal_update()
                # 断面の外向き: 線の進む向きで決める
                po, pw = profile[k + 1][0] - profile[k][0], profile[k + 1][1] - profile[k][1]
                hint2 = nr[i] * pw * self.sweep_sign(profile)
                want = place(Vector(path[i]) + hint2, -po * self.sweep_sign(profile)) - place(Vector(path[i]), 0)
                if f.normal.dot(want) < 0:
                    f.normal_flip()
                f.material_index = mat
                mp = {q[0]: (t0, k), q[1]: (t1, k), q[2]: (t1, k + 1), q[3]: (t0, k + 1)}
                for lp in f.loops:
                    a, b = mp[lp.vert]
                    lp[self.uv].uv = (u0 + (u1 - u0) * a, v0 + (v1 - v0) * b / (len(profile) - 1))

    @staticmethod
    def sweep_sign(profile):
        # 断面の線の「外」は、外へ（+o）ふくらんだ側
        mid = max(range(len(profile)), key=lambda i: profile[i][0])
        return 1 if profile[-1][1] >= profile[0][1] else -1

    def frame(self, x0, x1, z0, z1, y, w, d, name, r=0.003, out=-1):
        """長方形の枠（内のり x0..x1, z0..z1、幅 w、手前へ d 出る。斜めに継いだ押し出し材）"""
        path = [(x0, z0), (x1, z0), (x1, z1), (x0, z1)]
        prof = [(0, 0), (0, d - r), (r, d), (w - r, d), (w, d - r), (w, 0)]
        s = {}
        for i in range(4):
            j = (i + 1) % 4
            for k in range(len(prof) - 1):
                def P(q, o, h):
                    sx, sz = (-1 if q[0] == x0 else 1), (-1 if q[1] == z0 else 1)
                    return Vector((q[0] + sx * o, y + out * h, q[1] + sz * o))
                (oa, ha), (ob, hb) = prof[k], prof[k + 1]
                ps = [P(path[i], oa, ha), P(path[j], oa, ha), P(path[j], ob, hb), P(path[i], ob, hb)]
                u0, v0, u1, v1 = self.R(name, MTL)
                t0, t1 = k / (len(prof) - 1), (k + 1) / (len(prof) - 1)
                f = self.quad(ps, [(u0, v0 + (v1 - v0) * t0), (u1, v0 + (v1 - v0) * t0), (u1, v0 + (v1 - v0) * t1), (u0, v0 + (v1 - v0) * t1)], MTL)
                mid = ((path[i][0] + path[j][0]) / 2, (path[i][1] + path[j][1]) / 2)
                outdir = Vector((mid[0] - (x0 + x1) / 2, 0, mid[1] - (z0 + z1) / 2)).normalized()
                want = outdir * (hb - ha) * -1 + Vector((0, out, 0)) * (ob - oa)
                if f.normal.dot(want) < 0:
                    f.normal_flip()

    def lathe(self, c, axis_m, prof, name, seg=20, mat=MTL):
        """断面 (半径, 高さ) を軸のまわりに回す"""
        u0, v0, u1, v1 = self.R(name, mat)
        rows = [[self.bm.verts.new(Vector(c) + axis_m @ Vector((r * math.cos(2 * math.pi * k / seg), r * math.sin(2 * math.pi * k / seg), h))) for k in range(seg)] for r, h in prof]
        for i in range(len(prof) - 1):
            for k in range(seg):
                f = self.bm.faces.new((rows[i][k], rows[i][(k + 1) % seg], rows[i + 1][(k + 1) % seg], rows[i + 1][k]))
                f.material_index = mat
                for lp, (s, t) in zip(f.loops, ((k, i), (k + 1, i), (k + 1, i + 1), (k, i + 1))):
                    lp[self.uv].uv = (u0 + (u1 - u0) * s / seg, v0 + (v1 - v0) * t / (len(prof) - 1))

    def rail(self, x0, x1, y, z, r, name="chrome", seg=10, a0=0.0, a1=360.0):
        """x の向きの丸棒（角度を絞ると丸い縁）"""
        u0, v0, u1, v1 = self.R(name, MTL)
        ps = [(y + math.cos(math.radians(a0 + (a1 - a0) * k / seg)) * r, z + math.sin(math.radians(a0 + (a1 - a0) * k / seg)) * r) for k in range(seg + 1)]
        for k in range(seg):
            (ya, za), (yb, zb) = ps[k], ps[k + 1]
            self.quad([(x0, ya, za), (x1, ya, za), (x1, yb, zb), (x0, yb, zb)],
                      [(u0, v0 + (v1 - v0) * k / seg), (u1, v0 + (v1 - v0) * k / seg), (u1, v0 + (v1 - v0) * (k + 1) / seg), (u0, v0 + (v1 - v0) * (k + 1) / seg)],
                      MTL, Vector((0, (ya + yb) / 2 - y, (za + zb) / 2 - z)))

    def screw(self, p, d, r=0.0055, name="chrome"):
        self.dome(p, d, r, r * 0.5, name, seg=8, ring=2)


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


def slope(p0, p1):
    """(y, z) の 2 点を結ぶ面の座標。x = 横、y = 面に沿って上、z = 面から手前へ"""
    d = Vector((0, p1[0] - p0[0], p1[1] - p0[1]))
    L = d.length
    d.normalize()
    n = Vector((1, 0, 0)).cross(d)
    m = Matrix(((1, 0, n.x, 0), (0, d.y, n.y, p0[0]), (0, d.z, n.z, p0[1]), (0, 0, 0, 1)))
    return m, L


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
# 仕上げ: 角の処理・三角形化・頂点の陰影（AO）・材質
# ---------------------------------------------------------------------------
def finish(b, name, mats, ao=True, weld=True):
    bm = b.bm
    if weld:
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
    bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-6)
    bad = [f for f in bm.faces if f.calc_area() < 1e-10]
    if bad:
        bmesh.ops.delete(bm, geom=bad, context="FACES")
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        lf = e.link_faces
        e.smooth = len(lf) == 2 and lf[0].normal.angle(lf[1].normal, 0.0) < SHARP and lf[0].material_index == lf[1].material_index
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    body = name == "ta_pusher_machine"  # 光る面とガラスがあるのは筐体だけ
    tree = BVHTree.FromBMesh(bm) if ao else None
    glass = [body and f.material_index == GLASS for f in bm.faces]
    bm.free()
    col = me.color_attributes.new(name="Color 1", type="BYTE_COLOR", domain="CORNER")
    rays = []
    for i in range(24):  # 半球に均等に散らした向き
        z = (i + 0.5) / 24
        a = i * 2.399963
        q = math.sqrt(1 - z * z)
        rays.append(Vector((q * math.cos(a), q * math.sin(a), z)))
    cache = {}
    for p in me.polygons:
        n = p.normal
        c = p.center
        rot = n.to_track_quat("Z", "Y")
        for li in p.loop_indices:
            v = me.vertices[me.loops[li].vertex_index].co
            val = 1.0
            if ao and not (body and p.material_index in (GLOW, GLASS)):
                key = (me.loops[li].vertex_index, round(n.x, 1), round(n.y, 1), round(n.z, 1))
                if key not in cache:
                    d = c - v
                    o = v + d * min(0.12, 0.012 / max(d.length, 1e-6)) + n * 0.0015
                    hit = 0.0
                    for r in rays:
                        w = rot @ r
                        s, left = o, 0.22
                        while left > 0:
                            loc, _, fi, dist = tree.ray_cast(s, w, left)
                            if loc is None:
                                break
                            if glass[fi]:
                                s, left = loc + w * 0.0005, left - dist - 0.0005
                                continue
                            hit += (1 - (0.22 - left + dist) / 0.22) ** 0.6 * 1.0
                            break
                    cache[key] = max(0.40, 1 - hit / len(rays))
                val = cache[key]
            col.data[li].color_srgb = (val, val, val, 1.0)
    for m in mats:
        me.materials.append(m)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    print("%s: %d tris, %d verts" % (name, len(me.polygons), len(me.vertices)))
    return ob


def mk(name, shader, tex, params):
    mat = create_shader(shader)
    mat.name = name
    for s, t in tex.items():
        n = mat.node_tree.nodes.get(s)
        assert n is not None, (shader, s)
        n.image = common.image(TEX, t)
        # 凹凸とつやの絵は色ではなく数値として読む
        if t.endswith(("_n", "_s")):
            n.image.colorspace_settings.name = "Non-Color"
        n.texture_properties.embedded = True
    for k, v in params.items():
        n = mat.node_tree.nodes.get(k)
        assert n is not None, (shader, k)
        n.set("X", v)
    return mat


def reflect(name, base, env=True, **kw):
    p = dict(reflectivePower=0.6, bumpiness=1.0, specularIntensityMult=0.8, specularFalloffMult=110.0, specularFresnel=0.75)
    p.update(kw)
    return mk(name, "normal_spec_reflect.sps", {"DiffuseSampler": base + "_d", "BumpSampler": base + "_n", "SpecSampler": base + "_s", "EnvironmentSampler": "ta_pusher_env"}, p)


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


obs = [finish(machine(), "ta_pusher_machine", body_mats()),
       finish(plate(), "ta_pusher_plate", [reflect("ta_pusher_plate", "ta_pusher_plate")], ao=False),
       finish(coin(), "ta_pusher_coin", [coin_mat("ta_pusher_coin")], ao=False),
       finish(pile(), "ta_pusher_pile", [coin_mat("ta_pusher_coins")] + [ball_mat(c) for c in "abc"], ao=True, weld=False)]
obs += [finish(ball(), "ta_pusher_ball_" + c, [ball_mat(c)], ao=False) for c in "abc"]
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
for d, n in zip(draws, ("ta_pusher_machine", "ta_pusher_plate", "ta_pusher_coin", "ta_pusher_pile", "ta_pusher_ball_a", "ta_pusher_ball_b", "ta_pusher_ball_c")):
    d.name = n
add_bounds(draws[0], [((-SX, -0.500, 0.0), (SX, 0.480, 1.000)), ((-SX, -0.375, 1.000), (SX, 0.480, 1.660)), ((-SX, -0.462, 1.660), (SX, 0.480, 2.076)),
                      ((-0.300, -0.520, 0.540), (0.300, -0.400, 0.610))], "METAL_SOLID_MEDIUM")
# 小さい物は遠くで描かない（コインは 12m 以内でしか 1 枚ずつ出さない。台そのものは 80m 以内でだけ置かれる）
common.make_ytyp("ta_pusher", draws, {"ta_pusher_machine": 80.0, "ta_pusher_plate": 40.0, "ta_pusher_pile": 40.0, "ta_pusher_coin": 20.0,
                                     "ta_pusher_ball_a": 20.0, "ta_pusher_ball_b": 20.0, "ta_pusher_ball_c": 20.0})
common.export(OUT)
json.dump(stats, open(os.path.join(OUT if ARGS else HERE, "pusher_stats.json"), "w", newline="\n"), indent=1)
common.save_blend(BLEND)
print("done")
