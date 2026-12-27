# -*- coding: utf-8 -*-
# 台を組み立てる道具（コインプッシャー・スロット・パチンコで共通）
# 使う前に kit.UV へ、テクスチャの中の場所の表（*_uv.json の中身）を入れておく
import bpy, bmesh, math, os, struct
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from mathutils.geometry import tessellate_polygon

import common
from common import SollumType, create_blender_object, create_shader
from bl_ext.user_default.sollumz.sollumz_properties import LightType

TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tex")
UV = {}
ART, MTL, GLOW, GLASS = 0, 1, 2, 3  # 材質の番号
SHEET = {ART: "art", MTL: "mtl", GLOW: "glow", GLASS: "mtl"}
SHARP = math.radians(38)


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

    def cube(self, mn, mx, name="coat", r=0.003, segs=1, mat=MTL, skip=(), crop=None):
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
        u0, v0, u1, v1 = self.R(name, mat, crop)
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


def slope(p0, p1):
    """(y, z) の 2 点を結ぶ面の座標。x = 横、y = 面に沿って上、z = 面から手前へ"""
    d = Vector((0, p1[0] - p0[0], p1[1] - p0[1]))
    L = d.length
    d.normalize()
    n = Vector((1, 0, 0)).cross(d)
    m = Matrix(((1, 0, n.x, 0), (0, d.y, n.y, p0[0]), (0, d.z, n.z, p0[1]), (0, 0, 0, 1)))
    return m, L


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def spline(pts, step=0.02):
    """点を通るなめらかな線（Catmull-Rom）"""
    ps = [Vector(p) for p in pts]
    ps = [ps[0] * 2 - ps[1]] + ps + [ps[-1] * 2 - ps[-2]]
    out = []
    for i in range(1, len(ps) - 2):
        a, p, q, c = ps[i - 1:i + 3]
        n = max(1, round((q - p).length / step))
        for k in range(n):
            t = k / n
            out.append((p * 2 + (q - a) * t + (a * 2 - p * 5 + q * 4 - c) * t * t + (p * 3 - a - q * 3 + c) * t ** 3) / 2)
    return out + [ps[-2]]


def tube(b, path, sec, name, side=(1, 0, 0), tile=0.2, mat=0):
    """断面 sec（反時計回りの (横, 上) の列）を 3 次元の線に沿って押し出す。side は断面の横の向き"""
    n, m = len(path), len(sec)
    u0, v0, u1, v1 = b.R(name, mat)
    a, rows = Vector(side), []
    for i in range(n):
        d = (path[min(i + 1, n - 1)] - path[max(i - 1, 0)]).normalized()
        a = (a - d * a.dot(d)).normalized()
        c = d.cross(a)
        rows.append([b.bm.verts.new(path[i] + a * q[0] + c * q[1]) for q in sec])
    dist = 0.0
    for i in range(n - 1):
        L = (path[i + 1] - path[i]).length
        t0 = dist / tile % 1.0
        t1 = min(1.0, t0 + L / tile)
        dist += L
        for k in range(m):
            f = b.bm.faces.new((rows[i][k], rows[i][(k + 1) % m], rows[i + 1][(k + 1) % m], rows[i + 1][k]))
            f.material_index = mat
            for lp, (s, t) in zip(f.loops, ((k, t0), (k + 1, t0), (k + 1, t1), (k, t1))):
                lp[b.uv].uv = (u0 + (u1 - u0) * t, v0 + (v1 - v0) * s / m)
    for r, qs in ((rows[0][::-1], sec[::-1]), (rows[-1], sec)):  # 端のふた
        f = b.bm.faces.new(r)
        f.material_index = mat
        for lp, q in zip(f.loops, qs):
            lp[b.uv].uv = ((u0 + u1) / 2 + (u1 - u0) * q[0] / tile, (v0 + v1) / 2 + (v1 - v0) * q[1] / tile)


def circle(r, seg=10):
    return [(r * math.cos(2 * math.pi * k / seg), r * math.sin(2 * math.pi * k / seg)) for k in range(seg)]


def flat(w, h, c=0.003):
    """角を落とした平たい断面"""
    w, h = w / 2, h / 2
    return [(w, c - h), (w, h - c), (w - c, h), (c - w, h), (-w, h - c), (-w, c - h), (c - w, -h), (w - c, -h)]


def add_leds(drawable, pos, color, falloff, exponent, leds):
    for i, (power, hours) in enumerate(leds):
        data = bpy.data.lights.new("%s.led%d" % (drawable.name, i), "POINT")
        ob = create_blender_object(SollumType.LIGHT, data.name, data)
        data.sollum_type = LightType.POINT
        ob.parent = drawable
        ob.location = pos
        data.color = color
        p = data.light_properties
        p.intensity, p.falloff, p.falloff_exponent = power, falloff, exponent
        p.corona_intensity = p.corona_size = p.volume_intensity = 0.0  # 光の玉やもやは出さない
        p.light_fade_distance, p.specular_fade_distance = 30, 15
        data.time_flags.total = str(sum(1 << h for h in hours))
        data.light_flags.both_int_and_ext = True


# is_dry(名前, 面の中心, 面の向き): 雪も雨の濡れも乗せない面なら真
# body: 光る面（材質 GLOW）とガラス（材質 GLASS）を持つ台そのもの
def finish(b, name, mats, is_dry, ao=True, weld=True, body=False):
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
        dry = is_dry(name, c, n)
        for li in p.loop_indices:
            v = me.vertices[me.loops[li].vertex_index].co
            val = 1.0
            if ao and not (body and p.material_index >= GLOW):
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
            col.data[li].color_srgb = (0.0 if dry else val, val, val, 1.0)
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


def crop_dds(src, dst, kx, ix, ky, iy):
    """DDS を 2 のべき乗分の 1 に切り出す。圧縮された 4x4 の升をそのまま写すので、絵は少しも変わらない"""
    raw = open(src, "rb").read()
    head = bytearray(raw[:128])
    h, w = struct.unpack_from("<2I", head, 12)
    size = {b"DXT1": 8, b"DXT5": 16}[bytes(head[84:88])]
    out, at, mips = [], 128, 0
    for lv in range(struct.unpack_from("<I", head, 28)[0]):
        bw, bh, cw, ch = max(1, w >> lv + 2), max(1, h >> lv + 2), w >> kx + lv + 2, h >> ky + lv + 2
        if cw < 1 or ch < 1:  # これより小さい段は升の境目で切れない
            break
        for y in range(iy * ch, (iy + 1) * ch):
            p = at + (y * bw + ix * cw) * size
            out.append(raw[p:p + cw * size])
        at += bw * bh * size
        mips += 1
    struct.pack_into("<3I", head, 12, h >> ky, w >> kx, (w >> kx + 2) * (h >> ky + 2) * size)
    struct.pack_into("<I", head, 28, mips)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    with open(dst, "wb") as f:
        f.write(bytes(head) + b"".join(out))


def crop_textures(o, least=64):
    """小さい部品に、使っている範囲だけの絵を持たせる。モデルは絵を 1 つずつ抱えるので、大きい絵のままだと部品の数だけ場所を取る"""
    me = o.data
    uv = me.uv_layers[0].data
    for mi, mat in enumerate(me.materials):
        loops = [l for p in me.polygons if p.material_index == mi for l in p.loop_indices]
        nodes = [n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and n.image and min(n.image.size) >= least and "_env" not in n.image.name]
        if not loops or not nodes:
            continue
        cut = []
        for ax in (0, 1):
            c = [uv[l].uv[0] if ax == 0 else 1 - uv[l].uv[1] for l in loops]
            lo, hi, small, k = min(c), max(c), min(n.image.size[ax] for n in nodes), 0
            while small >> k + 1 >= least and lo >= 0 and hi < 1 and int(lo * 2 ** (k + 1)) == int(hi * 2 ** (k + 1)):
                k += 1
            cut += [k, int(lo * 2 ** k) if k else 0]
        kx, ix, ky, iy = cut
        if kx + ky == 0:
            continue
        m = me.materials[mi] = mat.copy()
        m.name = "%s_%s" % (mat.name, o.name.rsplit("_", 1)[-1])
        for n in m.node_tree.nodes:
            if n.type == "TEX_IMAGE" and n.image and min(n.image.size) >= least and "_env" not in n.image.name:
                base, kind = n.image.name.rsplit("_", 1)
                name = "%s_%d%d%d%d_%s" % (base, kx, ix, ky, iy, kind)
                crop_dds(os.path.join(TEX, n.image.name + ".dds"), os.path.join(TEX, "crop", name + ".dds"), kx, ix, ky, iy)
                n.image = common.image(os.path.join(TEX, "crop"), name)
                if kind in ("n", "s"):
                    n.image.colorspace_settings.name = "Non-Color"
        for l in loops:
            u, v = uv[l].uv
            uv[l].uv = (u * 2 ** kx - ix, 1 - ((1 - v) * 2 ** ky - iy))
        print("crop %s %s 1/%d" % (o.name, mat.name, 2 ** (kx + ky)))


def reflect(name, base, env=True, **kw):
    p = dict(reflectivePower=0.6, bumpiness=1.0, specularIntensityMult=0.8, specularFalloffMult=110.0, specularFresnel=0.75)
    p.update(kw)
    return mk(name, "normal_spec_reflect.sps", {"DiffuseSampler": base + "_d", "BumpSampler": base + "_n", "SpecSampler": base + "_s", "EnvironmentSampler": "ta_pusher_env"}, p)
