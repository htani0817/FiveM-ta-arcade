-- ta-arcade のクレーンゲーム: 台の寸法と、カプセル・爪・ワイヤーの物理計算（サーバーとクライアントで同じものを使う）
-- 結果を決めるのはサーバーの計算。クライアントは「どこで下ろしたか」と握る強さを受け取り、同じ計算で追いかける
-- 同じ入力から必ず同じ結果にするため、sin・cos・累乗・pairs・math.random は使わない（足し算・掛け算・割り算・平方根だけ）
-- 座標は台から見た位置（メートル）。x = 右、y = 奥、z = 上。正面は -y
local P = {}
CranePhysics = P

local sqrt, floor = math.sqrt, math.floor

P.HZ = 120
local DT = 1.0 / P.HZ

-- 台の寸法。blender/build_crane.py がこの節を読んで模型を作る（変えたら模型も、shared/crane_piles.lua も作り直す）
P.Geo = {
    count = 54,         -- 箱に入るカプセルの数（いくつ入っているかは台ごとに違う）
    r = 0.058,          -- カプセルの半径
    x0 = -0.375, x1 = 0.375,     -- ガラスの内側
    y0 = -0.340, y1 = 0.360,
    floor = 0.920,      -- カプセルが載る床
    slopeW = 0.090, slopeH = 0.020,   -- 床のガラス際の傾斜（幅と、ガラスに付く所の高さ）。隅の物が、爪の届く所まで転がる
    chuteX = -0.150,    -- 落とし口の右の仕切り（左と手前はガラス）
    chuteY = -0.115,    -- 落とし口の奥の仕切り
    wall = 0.006,       -- 仕切りの厚みの半分
    wallTop = 1.040,    -- 仕切りの上の端
    chuteEnd = 0.560,   -- 落とし口の底
    rail = 1.620,       -- 台車の下の面（ワイヤーの根元）
    top = 1.455,        -- 上げきった爪の付け根の高さ
    homeX = -0.265, homeY = -0.230,   -- 爪が戻る場所（落とし口の真上）
    minX = -0.265, maxX = 0.262,      -- 爪が動ける範囲
    minY = -0.230, maxY = 0.248,
    pivot = 0.028,      -- 爪の軸の、中心からの距離
    elbowR = 0.086, elbowZ = -0.050,  -- 閉じきったときの爪の曲がり角と先（中心からの距離・付け根からの高さ）
    tipR = 0.018, tipZ = -0.142,
    finger = 0.0055,    -- 爪の太さの半分
    hub = 0.034,        -- 爪の付け根の筒の半径
    open = 0.42,        -- 開ききった角度（ラジアン）
    rest = 0.20,        -- 移動しているときの角度
}
local G = P.Geo
local N, R = G.count, G.r

local GRAV = 9.81
local MASS = 0.075                  -- カプセル 1 個（kg）
local IM = 1.0 / MASS
local II = 1.0 / (MASS * R * R * 2.0 / 3.0)
local HUB_M = 0.55                  -- 爪の重さ（kg）
local HUB_IM = 1.0 / HUB_M
local FING_I = 1.0 / 0.00016        -- 爪 1 本の慣性の逆数
local MU_BALL, MU_WALL, MU_FING = 0.24, 0.26, 0.34
local ITER = 10
local SLOP, BETA = 0.0004, 0.18
local LAND = 5.2                    -- 爪がこれだけの力（N）で押し返されたら着地とみなす
local SINK = 3.4                    -- つかんでいる間、押し返す力がこれより弱ければ沈む
local SLEEP_V, SLEEP_W, SLEEP_T = 0.018, 0.35, 36

P.Speed = { move = 0.26, accel = 1.6, down = 0.34, up = 0.27, carry = 0.24, carryAccel = 2.8 }
local SP = P.Speed

-- 設定 1〜6 の握る強さ（1 本の爪を閉じる力。N・m）
P.Grip = { 0.0195, 0.0205, 0.0215, 0.0230, 0.0270, 0.0500 }
P.GripClose = 0.120  -- つかむ瞬間の力（どの設定でも同じ）
P.GripLift = 1.5     -- 持ち上げている間は、上の強さの何倍で握るか（上がりきると、上の強さまで弱まる）

-- 3 本の爪の向き（奥・左手前・右手前）
local S3 = sqrt(3.0) * 0.5
local DX, DY = { 0.0, -S3, S3 }, { 1.0, -0.5, -0.5 }

-- 角度の sin・cos（0〜1 ラジアンの範囲だけで使う）
local function sincos(a)
    local b = a * a
    local s = a * (1.0 - b / 6.0 * (1.0 - b / 20.0 * (1.0 - b / 42.0 * (1.0 - b / 72.0 * (1.0 - b / 110.0)))))
    local c = 1.0 - b / 2.0 * (1.0 - b / 12.0 * (1.0 - b / 30.0 * (1.0 - b / 56.0 * (1.0 - b / 90.0 * (1.0 - b / 132.0)))))
    return s, c
end

---------------------------------------------------------------------------
-- 状態
---------------------------------------------------------------------------

-- 並びの i 番目が、箱に入っていないカプセルか（7 つとも 0）
function P.gone(flat, i)
    local k = (i - 1) * 7
    for j = 1, 7 do
        if flat[k + j] ~= 0 then return false end
    end
    return true
end

-- flat = { x, y, z, qx, qy, qz, qw, ... } を 54 個ぶん。7 つとも 0 の番号は、箱に入っていないカプセル（out）
function P.new(flat)
    local st = {
        x = {}, y = {}, z = {}, vx = {}, vy = {}, vz = {}, wx = {}, wy = {}, wz = {},
        qx = {}, qy = {}, qz = {}, qw = {}, idle = {}, awake = {}, out = {},
        t = 0, pool = {}, n = 0,
        claw = { tx = G.homeX, ty = G.homeY, tvx = 0.0, tvy = 0.0, x = G.homeX, y = G.homeY, z = G.top, vx = 0.0, vy = 0.0, vz = 0.0,
            a = { G.rest, G.rest, G.rest }, w = { 0.0, 0.0, 0.0 }, load = 0.0 },
    }
    for i = 1, N do
        local k = (i - 1) * 7
        st.x[i], st.y[i], st.z[i] = flat[k + 1] + 0.0, flat[k + 2] + 0.0, flat[k + 3] + 0.0
        st.qx[i], st.qy[i], st.qz[i], st.qw[i] = flat[k + 4] + 0.0, flat[k + 5] + 0.0, flat[k + 6] + 0.0, flat[k + 7] + 0.0
        st.vx[i], st.vy[i], st.vz[i], st.wx[i], st.wy[i], st.wz[i] = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
        st.idle[i], st.awake[i], st.out[i] = 0, false, P.gone(flat, i)
    end
    return st
end

function P.pack(st)
    local f = {}
    for i = 1, N do
        local k = (i - 1) * 7
        if st.out[i] then
            for j = 1, 7 do f[k + j] = 0.0 end
        else
            f[k + 1], f[k + 2], f[k + 3] = st.x[i], st.y[i], st.z[i]
            f[k + 4], f[k + 5], f[k + 6], f[k + 7] = st.qx[i], st.qy[i], st.qz[i], st.qw[i]
        end
    end
    return f
end

-- 保存されていた並びが使えるか（数が合い、入っているカプセルが全部台の中にあるか）
function P.valid(flat)
    if type(flat) ~= 'table' or #flat ~= N * 7 then return false end
    for i = 1, N do
        local k = (i - 1) * 7
        for j = 1, 7 do
            local v = flat[k + j]
            if type(v) ~= 'number' or v ~= v or v < -2.0 or v > 2.0 then return false end
        end
        if not P.gone(flat, i) then
            local x, y, z = flat[k + 1], flat[k + 2], flat[k + 3]
            if x < G.x0 or x > G.x1 or y < G.y0 or y > G.y1 or z < G.floor or z > G.top then return false end
            local q = flat[k + 4] * flat[k + 4] + flat[k + 5] * flat[k + 5] + flat[k + 6] * flat[k + 6] + flat[k + 7] * flat[k + 7]
            if q < 0.9 or q > 1.1 then return false end
        end
    end
    return true
end

-- 保存・配信に使う整数の形（0.0001 きざみ）。サーバーと全員のクライアントが同じ値から計算を始めるので、結果がずれない
local UNIT = 10000

function P.save(st)
    local f = P.pack(st)
    for i = 1, #f do f[i] = math.tointeger(floor(f[i] * UNIT + 0.5)) end
    return f
end

-- 整数の並び → P.new に渡す並び。使えない並びなら nil
function P.load(ints)
    if type(ints) ~= 'table' or #ints ~= N * 7 then return nil end
    local f = {}
    for i = 1, #ints do
        local v = ints[i]
        if type(v) ~= 'number' then return nil end
        f[i] = v / UNIT
    end
    return P.valid(f) and f or nil
end

-- できあいの並びから、下にある順に n 個だけ残した並びを作る（上の物を除くだけなので、残りは崩れない）
function P.stack(flat, n)
    local order, f = {}, {}
    for i = 1, N do order[i] = i end
    table.sort(order, function(a, b)
        local za, zb = flat[a * 7 - 4], flat[b * 7 - 4]
        if za ~= zb then return za < zb end
        return a < b
    end)
    for i = 1, N * 7 do f[i] = 0.0 end
    for q = 1, n do
        local k = (order[q] - 1) * 7
        for j = 1, 7 do f[k + j] = flat[k + j] end
    end
    return f
end

local function wake(st, i)
    st.awake[i] = true
    st.idle[i] = 0
end
P.wake = wake

---------------------------------------------------------------------------
-- 触れている所を集める
---------------------------------------------------------------------------

-- 触れている所 1 つ。n = カプセル i を押す向き、o = 相手（0 = 動かない物、正 = カプセル、-1 = 爪の付け根、-2〜-4 = 爪）
local function touch(st, i, o, nx, ny, nz, pen, mu, px, py, pz)
    local n = st.n + 1
    st.n = n
    local c = st.pool[n]
    if not c then
        c = {}
        st.pool[n] = c
    end
    c.i, c.o, c.nx, c.ny, c.nz, c.mu = i, o, nx, ny, nz, mu
    c.jn, c.jx, c.jy, c.jz = 0.0, 0.0, 0.0, 0.0
    -- めり込みは少しずつ戻す。すき間が残っているときは、そこまでは近づいてよい
    if pen > 0.0 then
        local b = (pen - SLOP) * BETA * P.HZ
        c.bias = b > 0.0 and (b < 0.6 and b or 0.6) or 0.0
    else
        c.bias = pen * P.HZ
    end
    if o < -1 then
        -- 爪の軸のまわりの速さが、この点でどちら向きにどれだけになるか
        local k = -o - 1
        local cl = st.claw
        local rx = (px - cl.x) * DX[k] + (py - cl.y) * DY[k] - G.pivot
        local rz = pz - cl.z
        c.ax, c.ay, c.az = -rz * DX[k], -rz * DY[k], rx
    end
    return c
end

local NEAR = 0.0015

local function segHit(st, i, o, ax, ay, az, bx, by, bz, rad)
    local x, y, z = st.x[i], st.y[i], st.z[i]
    local ex, ey, ez = bx - ax, by - ay, bz - az
    local u = ((x - ax) * ex + (y - ay) * ey + (z - az) * ez) / (ex * ex + ey * ey + ez * ez)
    u = u < 0.0 and 0.0 or u > 1.0 and 1.0 or u
    local px, py, pz = ax + ex * u, ay + ey * u, az + ez * u
    local dx, dy, dz = x - px, y - py, z - pz
    local d2 = dx * dx + dy * dy + dz * dz
    local lim = R + rad + NEAR
    if d2 >= lim * lim or d2 < 1e-12 then return false end
    local d = sqrt(d2)
    dx, dy, dz = dx / d, dy / d, dz / d
    touch(st, i, o, dx, dy, dz, R + rad - d, MU_FING, px + dx * rad, py + dy * rad, pz + dz * rad)
    return true
end

-- 仕切り（箱）との当たり
local function boxHit(st, i, x0, x1, y0, y1, z0, z1)
    local x, y, z = st.x[i], st.y[i], st.z[i]
    local cx = x < x0 and x0 or x > x1 and x1 or x
    local cy = y < y0 and y0 or y > y1 and y1 or y
    local cz = z < z0 and z0 or z > z1 and z1 or z
    local dx, dy, dz = x - cx, y - cy, z - cz
    local d2 = dx * dx + dy * dy + dz * dz
    local lim = R + NEAR
    if d2 >= lim * lim or d2 < 1e-12 then return end
    local d = sqrt(d2)
    touch(st, i, 0, dx / d, dy / d, dz / d, R - d, MU_WALL, 0.0, 0.0, 0.0)
end

local W = G.wall
-- ガラス際の傾斜の向き（内側へ SS、上へ SC）
local SL = sqrt(G.slopeW * G.slopeW + G.slopeH * G.slopeH)
local SS, SC = G.slopeH / SL, G.slopeW / SL

-- ガラス際の傾斜との当たり。d = ガラスまでの近さ（傾斜の始まりが 0、ガラスが slopeW）、nx・ny = 内側の向き
local function slopeHit(st, i, d, nx, ny)
    local gap = (st.z[i] - G.floor) * SC - d * SS
    if gap < R + NEAR then touch(st, i, 0, nx * SS, ny * SS, SC, R - gap, MU_WALL, 0.0, 0.0, 0.0) end
end

-- 爪の曲がり角と先の位置（k 番目の爪・角度 a）
local function fingerAt(cl, k, a)
    local s, c = sincos(a < 0.0 and -a or a)
    if a < 0.0 then s = -s end
    local er, ez = G.elbowR - G.pivot, G.elbowZ
    local tr, tz = G.tipR - G.pivot, G.tipZ
    local e1, e2 = G.pivot + er * c - ez * s, ez * c + er * s
    local t1, t2 = G.pivot + tr * c - tz * s, tz * c + tr * s
    return e1, e2, t1, t2
end
P.fingerAt = fingerAt

-- 動いているカプセルのそばで眠っている物を起こす（重力を足す前に見る。足した後だと、止まっている物まで動いて見える）
local WAKE2 = (2.0 * R + 0.012) * (2.0 * R + 0.012)
local function stir(st)
    local x, y, z, vx, vy, vz, awake, out = st.x, st.y, st.z, st.vx, st.vy, st.vz, st.awake, st.out
    for i = 1, N do
        if awake[i] and not out[i] and vx[i] * vx[i] + vy[i] * vy[i] + vz[i] * vz[i] > 0.0064 then
            local xi, yi, zi = x[i], y[i], z[i]
            for j = 1, N do
                if not awake[j] and not out[j] then
                    local dx, dy, dz = x[j] - xi, y[j] - yi, z[j] - zi
                    if dx * dx + dy * dy + dz * dz < WAKE2 then wake(st, j) end
                end
            end
        end
    end
    for i = 1, N do
        if awake[i] and not out[i] then vz[i] = vz[i] - GRAV * DT end
    end
end

local function collect(st)
    st.n = 0
    local x, y, z, awake, out = st.x, st.y, st.z, st.awake, st.out
    local cl = st.claw
    local lim = 2.0 * R + NEAR
    local lim2 = lim * lim

    -- 爪とカプセル
    local reach = R + 0.12
    local fe = nil
    for i = 1, N do
        if not out[i] then
            local dx, dy, dz = x[i] - cl.x, y[i] - cl.y, z[i] - cl.z
            if dx < reach and dx > -reach and dy < reach and dy > -reach and dz > -0.23 and dz < 0.1 then
                if not fe then
                    fe = {}
                    for k = 1, 3 do
                        local e1, e2, t1, t2 = fingerAt(cl, k, cl.a[k])
                        fe[k] = { cl.x + DX[k] * G.pivot, cl.y + DY[k] * G.pivot, cl.z,
                            cl.x + DX[k] * e1, cl.y + DY[k] * e1, cl.z + e2, cl.x + DX[k] * t1, cl.y + DY[k] * t1, cl.z + t2 }
                    end
                end
                local hit = segHit(st, i, -1, cl.x, cl.y, cl.z + G.hub, cl.x, cl.y, cl.z + 0.12, G.hub)
                for k = 1, 3 do
                    local f = fe[k]
                    if segHit(st, i, -1 - k, f[1], f[2], f[3], f[4], f[5], f[6], G.finger) then hit = true end
                    if segHit(st, i, -1 - k, f[4], f[5], f[6], f[7], f[8], f[9], G.finger) then hit = true end
                end
                if hit and not awake[i] then wake(st, i) end
            end
        end
    end

    for i = 1, N do
        if awake[i] and not out[i] then
            local xi, yi, zi = x[i], y[i], z[i]
            for j = 1, N do
                if (j > i or not awake[j]) and j ~= i and not out[j] then
                    local dx = xi - x[j]
                    if dx < lim and dx > -lim then
                        local dy = yi - y[j]
                        local dz = zi - z[j]
                        local d2 = dx * dx + dy * dy + dz * dz
                        if d2 < lim2 and d2 > 1e-12 then
                            local d = sqrt(d2)
                            touch(st, i, j, dx / d, dy / d, dz / d, 2.0 * R - d, MU_BALL, 0.0, 0.0, 0.0)
                        end
                    end
                end
            end
            -- 床・ガラス
            local inChute = xi < G.chuteX and yi < G.chuteY
            local base = inChute and G.chuteEnd or G.floor
            if zi - base < R + NEAR then touch(st, i, 0, 0.0, 0.0, 1.0, R - (zi - base), MU_WALL, 0.0, 0.0, 0.0) end
            if not inChute and zi < G.floor + G.slopeH + R + NEAR then
                slopeHit(st, i, G.x0 + G.slopeW - xi, 1.0, 0.0)
                slopeHit(st, i, xi - G.x1 + G.slopeW, -1.0, 0.0)
                slopeHit(st, i, G.y0 + G.slopeW - yi, 0.0, 1.0)
                slopeHit(st, i, yi - G.y1 + G.slopeW, 0.0, -1.0)
            end
            if xi - G.x0 < R + NEAR then touch(st, i, 0, 1.0, 0.0, 0.0, R - (xi - G.x0), MU_WALL, 0.0, 0.0, 0.0) end
            if G.x1 - xi < R + NEAR then touch(st, i, 0, -1.0, 0.0, 0.0, R - (G.x1 - xi), MU_WALL, 0.0, 0.0, 0.0) end
            if yi - G.y0 < R + NEAR then touch(st, i, 0, 0.0, 1.0, 0.0, R - (yi - G.y0), MU_WALL, 0.0, 0.0, 0.0) end
            if G.y1 - yi < R + NEAR then touch(st, i, 0, 0.0, -1.0, 0.0, R - (G.y1 - yi), MU_WALL, 0.0, 0.0, 0.0) end
            -- 落とし口の仕切り
            if xi < G.chuteX + R + W + NEAR and yi < G.chuteY + R + W + NEAR and zi < G.wallTop + R + NEAR then
                boxHit(st, i, G.chuteX - W, G.chuteX + W, G.y0, G.chuteY + W, G.chuteEnd, G.wallTop)
                boxHit(st, i, G.x0, G.chuteX - W, G.chuteY - W, G.chuteY + W, G.chuteEnd, G.wallTop)
            end
        end
    end
end

---------------------------------------------------------------------------
-- 押し合いを解く
---------------------------------------------------------------------------

local function solve(st, tau, target)
    local vx, vy, vz, wx, wy, wz, awake = st.vx, st.vy, st.vz, st.wx, st.wy, st.wz, st.awake
    local cl = st.claw
    local a, w = cl.a, cl.w
    local mj, lo, hi = { 0.0, 0.0, 0.0 }, { 0.0, 0.0, 0.0 }, { 0.0, 0.0, 0.0 }
    local lim = tau * DT
    local pool, n = st.pool, st.n

    for q = 1, n do
        local c = pool[q]
        local o = c.o
        c.im = IM
        if o > 0 and awake[o] then c.jm = IM else c.jm = 0.0 end
        local k = c.im + c.jm
        if o < 0 then
            k = k + HUB_IM * (c.nx * c.nx + c.ny * c.ny)
            if o < -1 then
                local d = c.ax * c.nx + c.ay * c.ny + c.az * c.nz
                c.an = d
                k = k + FING_I * d * d
            end
        end
        c.kn = 1.0 / k
        -- 横すべりの重さは、どの向きでもだいたい同じとみなす
        local ii = II * R * R
        local kt = c.im + ii
        if c.jm > 0.0 then kt = kt + c.jm + ii end
        if o < 0 then
            kt = kt + HUB_IM
            if o < -1 then kt = kt + FING_I * (c.ax * c.ax + c.ay * c.ay + c.az * c.az) end
        end
        c.kt = 1.0 / kt
    end

    for _ = 1, ITER do
        -- 爪を動かす力（上限つき）と、開ききり・閉じきりの止め
        for k = 1, 3 do
            local d = (target - w[k]) / FING_I
            local m0 = mj[k]
            local m1 = m0 + d
            m1 = m1 > lim and lim or m1 < -lim and -lim or m1
            mj[k] = m1
            w[k] = w[k] + (m1 - m0) * FING_I
            -- 閉じきり（0）より内へは行かない
            local need = -a[k] * P.HZ
            local l0 = lo[k]
            local l1 = l0 + (need - w[k]) / FING_I
            if l1 < 0.0 then l1 = 0.0 end
            lo[k] = l1
            w[k] = w[k] + (l1 - l0) * FING_I
            need = (G.open - a[k]) * P.HZ
            local h0 = hi[k]
            local h1 = h0 + (need - w[k]) / FING_I
            if h1 > 0.0 then h1 = 0.0 end
            hi[k] = h1
            w[k] = w[k] + (h1 - h0) * FING_I
        end
        for q = 1, n do
            local c = pool[q]
            local i, o, nx, ny, nz = c.i, c.o, c.nx, c.ny, c.nz
            local ux, uy, uz = vx[i], vy[i], vz[i]
            local jm = c.jm
            local dynamic = jm > 0.0
            local k = -o - 1
            if o > 0 then
                ux, uy, uz = ux - vx[o], uy - vy[o], uz - vz[o]
            elseif o < 0 then
                ux, uy, uz = ux - cl.vx, uy - cl.vy, uz - cl.vz
                if k > 0 then
                    local wk = w[k]
                    ux, uy, uz = ux - c.ax * wk, uy - c.ay * wk, uz - c.az * wk
                end
            end
            -- 押し返す向き
            local un = ux * nx + uy * ny + uz * nz
            local j0 = c.jn
            local j1 = j0 + (c.bias - un) * c.kn
            if j1 < 0.0 then j1 = 0.0 end
            c.jn = j1
            local dj = j1 - j0
            -- 横すべり（摩擦）。カプセルの表面の速さは、回転の分も足す。腕は -n * R
            local sx = ux + (-(wy[i] * nz - wz[i] * ny)) * R
            local sy = uy + (-(wz[i] * nx - wx[i] * nz)) * R
            local sz = uz + (-(wx[i] * ny - wy[i] * nx)) * R
            if o > 0 then
                sx = sx - (wy[o] * nz - wz[o] * ny) * R
                sy = sy - (wz[o] * nx - wx[o] * nz) * R
                sz = sz - (wx[o] * ny - wy[o] * nx) * R
            end
            local sn = sx * nx + sy * ny + sz * nz
            local kt = c.kt
            local tx, ty, tz = c.jx - (sx - sn * nx) * kt, c.jy - (sy - sn * ny) * kt, c.jz - (sz - sn * nz) * kt
            local cap = c.mu * j1
            local t2 = tx * tx + ty * ty + tz * tz
            if t2 > cap * cap then
                local f = t2 > 1e-24 and cap / sqrt(t2) or 0.0
                tx, ty, tz = tx * f, ty * f, tz * f
            end
            local fx, fy, fz = tx - c.jx, ty - c.jy, tz - c.jz
            c.jx, c.jy, c.jz = tx, ty, tz
            local px, py, pz = nx * dj + fx, ny * dj + fy, nz * dj + fz
            vx[i], vy[i], vz[i] = vx[i] + px * IM, vy[i] + py * IM, vz[i] + pz * IM
            local g = R * II
            local rx, ry, rz = (ny * fz - nz * fy) * g, (nz * fx - nx * fz) * g, (nx * fy - ny * fx) * g
            wx[i], wy[i], wz[i] = wx[i] - rx, wy[i] - ry, wz[i] - rz
            if dynamic then
                vx[o], vy[o], vz[o] = vx[o] - px * IM, vy[o] - py * IM, vz[o] - pz * IM
                wx[o], wy[o], wz[o] = wx[o] - rx, wy[o] - ry, wz[o] - rz
            elseif o < 0 then
                cl.vx, cl.vy = cl.vx - px * HUB_IM, cl.vy - py * HUB_IM
                if k > 0 then w[k] = w[k] - (px * c.ax + py * c.ay + pz * c.az) * FING_I end
            end
        end
    end

    -- 爪が下から押し返されている力（着地の判定に使う）
    local up = 0.0
    for q = 1, n do
        local c = pool[q]
        if c.o < 0 then up = up - (c.jn * c.nz + c.jz) end
    end
    cl.load = cl.load * 0.6 + up * P.HZ * 0.4
end

---------------------------------------------------------------------------
-- 爪の動き（下りる → つかむ → 上がる → 戻る → 放す）
---------------------------------------------------------------------------

local function approach(v, want, step)
    if v < want then return v + step < want and v + step or want end
    return v - step > want and v - step or want
end

-- 台車を (gx, gy) へ動かす。1 秒あたりの加減速は a
local function drive(cl, gx, gy, speed, accel, dt)
    local acc = accel * dt
    for ax = 1, 2 do
        local pos, vel, goal = cl.tx, cl.tvx, gx
        if ax == 2 then pos, vel, goal = cl.ty, cl.tvy, gy end
        local d = goal - pos
        local dist = d < 0.0 and -d or d
        -- 止まりきれる速さまでに抑える
        local v = sqrt(2.0 * accel * 0.8 * dist)
        if v > speed then v = speed end
        vel = approach(vel, d < 0.0 and -v or v, acc)
        local nx = pos + vel * dt
        if dist < 0.0006 or (goal - pos) * (goal - nx) < 0.0 then nx, vel = goal, 0.0 end
        if ax == 1 then cl.tx, cl.tvx = nx, vel else cl.ty, cl.tvy = nx, vel end
    end
    return cl.tx == gx and cl.ty == gy
end

-- ワイヤーで吊られた爪の揺れ（振り子）。付け根からの長さで揺れる速さが変わる
local function swing(cl, dt)
    local len = G.rail - cl.z
    local k = GRAV / (len + 0.05)
    cl.vx = cl.vx + ((cl.tx - cl.x) * k - (cl.vx - cl.tvx) * 1.9) * dt
    cl.vy = cl.vy + ((cl.ty - cl.y) * k - (cl.vy - cl.tvy) * 1.9) * dt
end

-- 遊んでいる人が動かしている間（カプセルには触れないので、1 フレームの長さのまま進める）。ix・iy = -1〜1
function P.move(cl, ix, iy, dt)
    local left = dt
    while left > 0.0 do
        local h = left > 0.01 and 0.01 or left
        left = left - h
        local acc = SP.accel * h
        cl.tvx = approach(cl.tvx, ix * SP.move, acc)
        cl.tvy = approach(cl.tvy, iy * SP.move, acc)
        cl.tx, cl.ty = cl.tx + cl.tvx * h, cl.ty + cl.tvy * h
        if cl.tx < G.minX then cl.tx, cl.tvx = G.minX, 0.0 elseif cl.tx > G.maxX then cl.tx, cl.tvx = G.maxX, 0.0 end
        if cl.ty < G.minY then cl.ty, cl.tvy = G.minY, 0.0 elseif cl.ty > G.maxY then cl.ty, cl.tvy = G.maxY, 0.0 end
        swing(cl, h)
        cl.x, cl.y = cl.x + cl.vx * h, cl.y + cl.vy * h
    end
end

local function clamp(v, lo, hi)
    v = tonumber(v)
    if not v or v ~= v then return nil end
    return v < lo and lo or v > hi and hi or v + 0.0
end

-- 下ろすときの値を、台の中で起こりうる範囲に収める（サーバーがクライアントの値を受けるときに使う）。おかしければ nil
function P.aim(p)
    if type(p) ~= 'table' then return nil end
    local x, y = clamp(p.x, G.minX, G.maxX), clamp(p.y, G.minY, G.maxY)
    local sx, sy = clamp(p.sx, -0.035, 0.035), clamp(p.sy, -0.035, 0.035)
    local vx, vy = clamp(p.vx, -0.4, 0.4), clamp(p.vy, -0.4, 0.4)
    if not (x and y and sx and sy and vx and vy) then return nil end
    return { x = x, y = y, sx = sx, sy = sy, vx = vx, vy = vy }
end

-- 下ろす位置の整数の形（0.00001 きざみ）: x, y, sx, sy, vx, vy
local AIM_UNIT = 100000

function P.aimSave(a)
    local out = {}
    for i, v in ipairs({ a.x, a.y, a.sx, a.sy, a.vx, a.vy }) do out[i] = math.tointeger(floor(v * AIM_UNIT + 0.5)) end
    return out
end

function P.aimLoad(t)
    if type(t) ~= 'table' then return nil end
    local v = {}
    for i = 1, 6 do
        v[i] = tonumber(t[i])
        if not v[i] then return nil end
        v[i] = v[i] / AIM_UNIT
    end
    return P.aim({ x = v[1], y = v[2], sx = v[3], sy = v[4], vx = v[5], vy = v[6] })
end

-- 下ろし始める。aim = P.aim の値、grip = 設定
function P.start(st, aim, grip)
    local cl = st.claw
    cl.tx, cl.ty, cl.tvx, cl.tvy = aim.x, aim.y, 0.0, 0.0
    cl.x, cl.y, cl.vx, cl.vy = aim.x + aim.sx, aim.y + aim.sy, aim.vx, aim.vy
    cl.z, cl.vz, cl.load = G.top, 0.0, 0.0
    for k = 1, 3 do cl.a[k], cl.w[k] = G.rest, 0.0 end
    st.t = 0
    st.play = { phase = 'open', at = 0, grip = P.Grip[grip] or P.Grip[1], wins = {}, fell = {} }
    st.events = {}
end

local function phase(st, name)
    st.play.phase, st.play.at = name, st.t
    st.events[#st.events + 1] = name
end

local LOWEST = G.floor - G.tipZ + 0.002 -- 爪の先が床に付く高さ

local function fade(a, b, u) return u >= 1.0 and b or a + (b - a) * u end

local function script(st)
    local pl, cl = st.play, st.claw
    local ph, since = pl.phase, (st.t - pl.at) * DT
    local tau, target = 0.2, 0.0
    if ph == 'open' then
        target = 4.0
        if since > 0.45 then phase(st, 'down') end
    elseif ph == 'down' then
        target = 4.0
        cl.vz = approach(cl.vz, -SP.down, 2.0 * DT)
        if cl.z <= LOWEST or cl.load > LAND then
            cl.vz = 0.0
            phase(st, 'grab')
        end
    elseif ph == 'grab' then
        tau, target = P.GripClose, -2.4
        -- 爪が閉じて支えが外れたら、自分の重さで沈む
        cl.vz = approach(cl.vz, (cl.z > LOWEST and cl.load < SINK) and -0.16 or 0.0, 3.0 * DT)
        if since > 0.75 then
            -- 持ち上げる前に、爪のまわりの物を起こしておく
            for i = 1, N do
                local dx, dy = st.x[i] - cl.x, st.y[i] - cl.y
                if not st.out[i] and dx * dx + dy * dy < 0.045 then wake(st, i) end
            end
            phase(st, 'up')
        end
    elseif ph == 'up' then
        tau, target = fade(P.GripClose, pl.grip * P.GripLift, since / 0.5), -2.4
        cl.vz = approach(cl.vz, SP.up, 1.2 * DT)
        if cl.z + cl.vz * DT >= G.top then
            cl.z, cl.vz = G.top, 0.0
            phase(st, 'top')
        end
    elseif ph == 'top' then
        tau, target = fade(pl.grip * P.GripLift, pl.grip, since / 0.3), -2.4
        if since > 0.3 then phase(st, 'back') end
    elseif ph == 'back' then
        tau, target = pl.grip, -2.4
        if drive(cl, G.homeX, G.homeY, SP.carry, SP.carryAccel, DT) then phase(st, 'wait') end
    elseif ph == 'wait' then
        tau, target = pl.grip, -2.4
        if since > 0.7 then phase(st, 'release') end
    elseif ph == 'release' then
        target = 4.0
        if since > 1.0 then phase(st, 'end') end
    else
        -- 移動しているときの角度へ戻す
        local d = (G.rest - cl.a[1]) * 8.0
        target = d
    end
    return tau, target
end

-- 落とし口（仕切りの内側）に入り、もう箱へは戻らない物か
local function inChute(st, i, top)
    return st.z[i] < top and st.x[i] < G.chuteX and st.y[i] < G.chuteY
end

local function remove(st, i)
    st.out[i], st.awake[i], st.idle[i] = true, false, 0
    st.x[i], st.y[i], st.z[i], st.qx[i], st.qy[i], st.qz[i], st.qw[i] = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
    st.vx[i], st.vy[i], st.vz[i], st.wx[i], st.wy[i], st.wz[i] = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
end

local function win(st, i)
    local pl = st.play
    pl.fell[i] = st.t
    pl.wins[#pl.wins + 1] = i
    st.events[#st.events + 1] = 'win'
end

-- 落とし口に入ったカプセルを数え、底まで落ちたら箱から無くす（補充はしない）
local function chute(st)
    local pl = st.play
    for i = 1, N do
        if not st.out[i] and inChute(st, i, G.floor - 0.10) then
            if not pl.fell[i] then
                win(st, i)
            elseif st.t - pl.fell[i] > 60 then
                remove(st, i)
                -- 上に載っていた物が浮いたまま眠らないように起こす
                for j = 1, N do
                    if not st.out[j] and inChute(st, j, G.wallTop) then wake(st, j) end
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- 1 きざみ進める
---------------------------------------------------------------------------

local function integrate(st, calm)
    local x, y, z, vx, vy, vz, wx, wy, wz = st.x, st.y, st.z, st.vx, st.vy, st.vz, st.wx, st.wy, st.wz
    local qx, qy, qz, qw = st.qx, st.qy, st.qz, st.qw
    for i = 1, N do
        if st.awake[i] and not st.out[i] then
            x[i], y[i], z[i] = x[i] + vx[i] * DT, y[i] + vy[i] * DT, z[i] + vz[i] * DT
            local ax, ay, az = wx[i], wy[i], wz[i]
            local h = 0.5 * DT
            local a, b, c, d = qx[i], qy[i], qz[i], qw[i]
            local na = a + h * (ax * d + ay * c - az * b)
            local nb = b + h * (ay * d + az * a - ax * c)
            local nc = c + h * (az * d + ax * b - ay * a)
            local nd = d - h * (ax * a + ay * b + az * c)
            local l = 1.0 / sqrt(na * na + nb * nb + nc * nc + nd * nd)
            qx[i], qy[i], qz[i], qw[i] = na * l, nb * l, nc * l, nd * l
            -- 転がりの抵抗と空気の抵抗
            wx[i], wy[i], wz[i] = ax * 0.988, ay * 0.988, az * 0.98
            vx[i], vy[i] = vx[i] * 0.999, vy[i] * 0.999
            if calm then
                vx[i], vy[i], vz[i] = vx[i] * 0.9, vy[i] * 0.9, vz[i] * 0.9
                wx[i], wy[i], wz[i] = wx[i] * 0.8, wy[i] * 0.8, wz[i] * 0.8
            end
            local v2 = vx[i] * vx[i] + vy[i] * vy[i] + vz[i] * vz[i]
            local w2 = ax * ax + ay * ay + az * az
            if v2 < SLEEP_V * SLEEP_V and w2 < SLEEP_W * SLEEP_W then
                st.idle[i] = st.idle[i] + 1
                if st.idle[i] >= SLEEP_T then
                    st.awake[i] = false
                    vx[i], vy[i], vz[i], wx[i], wy[i], wz[i] = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
                end
            else
                st.idle[i] = 0
            end
        end
    end
end

local function anyAwake(st)
    for i = 1, N do
        if st.awake[i] and not st.out[i] then return true end
    end
    return false
end
P.anyAwake = anyAwake

-- カプセルだけを進める（並びを作るときに使う）
function P.settle(st)
    stir(st)
    collect(st)
    solve(st, 0.2, 0.0)
    integrate(st)
    st.t = st.t + 1
end

-- 放し終えてから CALM きざみたっても揺れている物は、動きを強めに殺して止める。LIMIT で打ち切る
local CALM, LIMIT = 2 * P.HZ, 4 * P.HZ
-- 1 プレイ全体の上限（ふつうは長くても 20 秒ほど）。アームが引っかかる・計算が壊れるなどで段階が進まなくても、ここで必ず終わる
local PLAY_MAX = 45 * P.HZ

-- 下ろし始めてから終わるまで、1 きざみずつ進める。続いている間は true
function P.step(st)
    local pl, cl = st.play, st.claw
    if not pl then return false end
    if st.t >= PLAY_MAX then
        P.finish(st)
        return false
    end
    local tau, target = script(st)
    stir(st)
    swing(cl, DT)
    collect(st)
    solve(st, tau, target)
    integrate(st, pl.phase == 'end' and st.t - pl.at > CALM)
    cl.x, cl.y, cl.z = cl.x + cl.vx * DT, cl.y + cl.vy * DT, cl.z + cl.vz * DT
    for k = 1, 3 do
        local a = cl.a[k] + cl.w[k] * DT
        if a < 0.0 then a = 0.0 elseif a > G.open then a = G.open end
        cl.a[k] = a
    end
    chute(st)
    st.t = st.t + 1
    if pl.phase ~= 'end' then return true end
    -- 全部が止まったら終わり
    local since = st.t - pl.at
    if since < 60 or (anyAwake(st) and since < LIMIT) then return true end
    P.finish(st)
    return false
end

-- 終わりの形に整える。落とし口に残っている物は取れたことにして、箱から無くす
function P.finish(st)
    for i = 1, N do
        if not st.out[i] and (st.z[i] < G.floor or inChute(st, i, G.wallTop)) then
            if not st.play.fell[i] then win(st, i) end
            remove(st, i)
        end
        st.awake[i], st.idle[i] = false, 0
        st.vx[i], st.vy[i], st.vz[i], st.wx[i], st.wy[i], st.wz[i] = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
    end
    local cl = st.claw
    cl.tx, cl.ty, cl.tvx, cl.tvy = G.homeX, G.homeY, 0.0, 0.0
    cl.x, cl.y, cl.z, cl.vx, cl.vy, cl.vz = G.homeX, G.homeY, G.top, 0.0, 0.0, 0.0
    for k = 1, 3 do cl.a[k], cl.w[k] = G.rest, 0.0 end
    st.play = nil
end

-- 照合用の値（サーバーとクライアントの並びが同じか）
function P.hash(st)
    local h = 7
    for i = 1, N do
        h = (h * 31 + floor(st.x[i] * 1e6 + 0.5) + floor(st.y[i] * 1e6 + 0.5) * 7 + floor(st.z[i] * 1e6 + 0.5) * 13) % 2147483647
    end
    return h
end
