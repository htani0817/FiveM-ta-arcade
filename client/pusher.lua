-- ta-arcade のコインプッシャー クライアント: 盤面のコインと押し板をゲームの世界に出して動かす、カメラ、照準、操作
-- コインの動きは、サーバーと同じ計算（shared/pusher_field.lua）を少し遅れて追いかける。枚数とお金はサーバーが決める
-- 盤面を 1 枚ずつ出すのは、いちばん近い 1 台だけ（周りで見ている人にも同じ動きが見える）。ほかの台は「コインの山」の模型を出す
local AC = ArcadeClient
local C = Config.Pusher
local F = PusherField
local G = F.Geo

local COIN, PLATE, PILE = `ta_pusher_coin`, `ta_pusher_plate`, `ta_pusher_pile`
local BALLS = { `ta_pusher_ball_a`, `ta_pusher_ball_b`, `ta_pusher_ball_c` } -- 玉。並びは shared/pusher_field.lua の色の番号

local LAG = 4.0            -- サーバーの盤面より、これだけ遅れて動かす（きざみ。通信の揺れを吸う）
local AHEAD = 10           -- 便りが途切れても、最後に聞いた時刻からここまでは進める
local MAX_NEW = 40         -- 1 フレームに作るコインの数（一度に作ると画面が引っかかる）
local REST_Y = G.back - G.pushMax -- 押し板がいちばん出たときの、模型での y
local LAND_Z = G.top + G.T * 0.5
local LEAN = 8.0           -- 下のコインに片側だけ乗っているコインの傾き（度）
local LEAN_DROP = 0.0014   -- 傾いたぶん、真ん中が下がる高さ
local ARC = 0.05           -- 投げたコインの山なりの高さ
local TURNS = 720.0        -- 飛んでいる間に回る角度
-- 奥の壁から張り出している表示の箱（模型の寸法）。狙った所と当たる所は、箱の前の面にする
local BOX = { x = 0.205, y = 0.240, z0 = 1.362, z1 = 1.540 }

local board = nil          -- いま 1 枚ずつ出している台
local seated = nil         -- 遊んでいる台 { id, cx, cy（照準。画面の 0〜1）, auto, ... }
local play, showData, displayCells

local function sfx(name, v) if seated and board and board.id == seated.id then SendNUIMessage({ action = 'pusher:sfx', name = name, v = v }) end end

---------------------------------------------------------------------------
-- 物を置く
---------------------------------------------------------------------------

local function makeProp(model)
    local obj = CreateObjectNoOffset(model, 0.0, 0.0, -50.0, false, false, false)
    SetEntityCollision(obj, false, false)
    FreezeEntityPosition(obj, true)
    return obj
end

local function removeProp(obj)
    if obj and DoesEntityExist(obj) then DeleteEntity(obj) end
end

-- 台の座標（模型の x, y, z）を、ゲームの世界の座標にする
local function frameOf(m)
    local r = math.rad(m.heading)
    return { x = m.coords.x, y = m.coords.y, z = m.coords.z, c = math.cos(r), s = math.sin(r) }
end

local function toWorld(fr, x, y, z)
    return fr.x + x * fr.c - y * fr.s, fr.y + x * fr.s + y * fr.c, fr.z + z
end

local function put(fr, obj, x, y, z)
    local wx, wy, wz = toWorld(fr, x, y, z)
    SetEntityCoordsNoOffset(obj, wx, wy, wz, false, false, false)
end

---------------------------------------------------------------------------
-- 盤面（近くの 1 台）
---------------------------------------------------------------------------

-- kind: 0 = コイン、1〜 = 玉（色の番号）。消した物は、同じ種類の次の物に使い回す
local function freeProp(b, o)
    SetEntityVisible(o.obj, false, false)
    local pool = b.spare[o.kind]
    pool[#pool + 1] = o.obj
end

local function takeProp(b, kind)
    local obj = table.remove(b.spare[kind])
    if obj then
        SetEntityVisible(obj, true, false)
        return obj
    end
    return makeProp(BALLS[kind] or COIN)
end

local function loadModels()
    for _, model in ipairs(BALLS) do
        if not lib.requestModel(model, 10000) then return false end
    end
    return lib.requestModel(COIN, 10000)
end

local function closeBoard()
    local b = board
    if not b then return end
    board = nil
    for _, o in pairs(b.objs) do removeProp(o.obj) end
    for _, f in ipairs(b.falls) do removeProp(f.obj) end
    for _, pool in pairs(b.spare) do
        for _, obj in ipairs(pool) do removeProp(obj) end
    end
    for _, g in ipairs(b.throws) do removeProp(g.o.obj) end
    SetModelAsNoLongerNeeded(COIN)
    for _, model in ipairs(BALLS) do SetModelAsNoLongerNeeded(model) end
    local m = AC.machines[b.id]
    if m and m.pile and DoesEntityExist(m.pile) then
        SetEntityVisible(m.pile, true, false)
        put(b.fr, m.plate, 0.0, REST_Y, G.bed)
    end
end

local function askField(id)
    if board and board.id == id then board.askedAt = GetGameTimer() end
    TriggerServerEvent('ta-arcade:pusher:watch', id)
end

-- 盤面が合わない・便りが抜けた。取り直す（続けては頼まない）
local function resync(b)
    b.broken = true
    if GetGameTimer() - b.askedAt > 2000 then askField(b.id) end
end

local function openBoard(id)
    closeBoard()
    local m = AC.machines[id]
    if not m or not m.obj or not m.plate then return end
    board = { id = id, m = m, fr = frameOf(m), objs = {}, falls = {}, spare = { [0] = {}, {}, {}, {} }, views = {}, seats = {}, throws = {}, out = {}, cells = displayCells(frameOf(m)), late = 8.0, askedAt = 0, view = nil, st = nil }
    askField(id)
end

-- 上の段のコインの支え（どちら側が浮いているか）は計算の途中で決まるので、受け取った直後だけ自分で求める
local function findSupport(st)
    local reach = G.R * G.R * 4.0 * 0.94
    for _, c in ipairs(st.coins) do
        if c.l > 0 then
            c.n, c.ux, c.uy = 0, 0.0, 0.0
            for _, a in ipairs(st.coins) do
                if a.s == c.s and a.l == c.l - 1 then
                    local dx, dy = c.x - a.x, c.y - a.y
                    local d2 = dx * dx + dy * dy
                    if d2 < reach and d2 > 1e-12 then
                        local d = math.sqrt(d2)
                        c.n, c.ux, c.uy = c.n + 1, c.ux + dx / d, c.uy + dy / d
                    end
                end
            end
        end
    end
end

-- 盤面をまるごと受け取った
RegisterNetEvent('ta-arcade:pusher:full', function(id, packed, view, running)
    local b = board
    if not b or b.id ~= id then return end
    local st = F.unpack(packed)
    findSupport(st)
    b.st, b.view, b.views = st, view, {}
    b.play = st.t + 0.0
    b.serverT, b.heardAt = st.t, GetGameTimer()
    b.stopT = not running and st.t or nil
    b.hash = nil
    b.broken = false
    -- 残っていないコインを片付ける（同じ番号のコインはそのまま使う）
    local keep = {}
    for _, c in ipairs(st.coins) do keep[c.id] = true end
    for _, o in ipairs(st.balls) do keep[o.id] = true end
    for _, a in ipairs(st.air) do keep[a.id] = true end
    for cid, o in pairs(b.objs) do
        if not keep[cid] then
            freeProp(b, o)
            b.objs[cid] = nil
        end
    end
    b.fill = true
    if seated and seated.id == id then SendNUIMessage({ action = 'pusher:view', view = view }) end
end)

-- 自分が投げたコインは、サーバーの返事を待たずに飛ばし始めている（throwNow）。返事が届いたら、同じコインとしてつなぐ
local function adopt(b, a)
    for i = 1, #b.throws do
        local g = b.throws[i]
        if g.ax == a.view[1] and g.av == a.view[2] then
            for _ = 1, i - 1 do freeProp(b, table.remove(b.throws, 1).o) end -- 先に投げた分は断られていた
            table.remove(b.throws, 1)
            local _, _, steps = F.place(a.view)
            b.late = b.late + (math.max(2.0, math.min(25.0, g.e + a.at - steps - b.play)) - b.late) * 0.3
            a.own = { u = g.u, at = b.play, x = g.ax / 10000.0, v = g.av / 10000.0 }
            b.objs[a.id] = g.o
            return
        end
    end
end

RegisterNetEvent('ta-arcade:pusher:sync', function(id, p)
    local b = board
    if not b or b.id ~= id or not b.st then return end
    b.serverT, b.heardAt = p.t, GetGameTimer()
    b.stopT = p.stop and p.t or nil
    for _, d in ipairs(p.d or {}) do
        local cid, at, nums = d[1], d[2], d[3]
        if cid >= b.st.nextId then
            -- 番号が飛んだ・着くはずの時刻を過ぎた: 何か抜けている
            if cid > b.st.nextId or at <= b.st.t then return resync(b) end
            local x, y = F.place(nums)
            F.drop(b.st, at, x, y, nums, F.isBall(nums) and nums[3] or nil)
            if #b.throws > 0 and not F.isBonus(nums) then adopt(b, b.st.air[#b.st.air]) end
        end
    end
    if p.h then b.hash = { t = p.t, h = p.h } end
    if p.v or p.q then b.views[#b.views + 1] = { t = p.t, v = p.v, q = p.q } end
end)

-- コインの見た目の位置を決める
local function mix(a, b, u) return a + (b - a) * u end

-- 狙いや当たる所の (x, v) を、模型の x, y, z にする（v は shared/pusher_field.lua の F.Aim）。push は押し板の先の位置
local function surface(x, v, push)
    if v >= 0.0 then return x, G.back - v, (v < push and G.top or G.bed) + G.T * 0.5 end
    local z = G.top - v
    if z >= BOX.z0 and z <= BOX.z1 and x <= BOX.x and x >= -BOX.x then return x, BOX.y, z end
    return x, G.back - G.T * 0.5, z
end

-- 手前から (x, v) へ飛んでいる途中。u は 0（投げた）〜1（当たった）
local function flight(u, x, v, push)
    local h = C.ThrowFrom
    local tx, ty, tz = surface(x, v, push)
    return mix(h.x, tx, u), mix(h.y, ty, u), mix(h.z, tz, u) + ARC * 4.0 * u * (1.0 - u), (v < 0.0 and 90.0 or 0.0) + TURNS * (1.0 - u)
end

-- 空中のコイン。戻り値: 模型の x, y, z と傾き（度。90 で縦、0 で平ら）。まだ出ていなければ nil
local function airPose(a, now)
    if not a.steps then
        local _, _, steps, hx, hv = F.place(a.view)
        a.steps, a.hx, a.hv = steps, hx, hv
        a.from = a.at - steps
    end
    local e = now - a.from
    if not a.hx then
        -- 当たりのコインと玉: 数字の箱の下の口から落ちる
        if e < 0 then return nil end
        local u = math.min(1.0, e / a.steps)
        return a.x, G.back - mix(0.075, a.y, u), mix(1.358, a.ball and G.top + G.ball or LAND_Z, u * u), 70.0 * (1.0 - u) * (a.id % 2 == 0 and 1.0 or -1.0)
    end
    local u, x, v = e / F.THROW_STEPS, a.hx, a.hv
    local own = a.own
    if own then
        -- 先に飛ばしていた分の続き。狙いからのずれは、残りの道のりで少しずつ付ける
        local k = math.min(1.0, (now - own.at) / math.max(1.0, a.from + F.THROW_STEPS - own.at))
        u = mix(own.u, 1.0, k)
        x, v = mix(own.x, x, k), mix(own.v, v, k)
    end
    if u < 0.0 then return nil end
    if u < 1.0 then return flight(u, x, v, F.pusherAt(a.at)) end
    if a.hv >= 0.0 then
        local px, py, pz = surface(a.hx, a.hv, F.pusherAt(a.at))
        return px, py, pz, 0.0
    end
    -- 奥の壁に当たった。すぐ下の押し板へ落ちて、寝る
    if not a.rang then
        a.rang = true
        sfx('wall')
    end
    local _, wy, wz = surface(a.hx, a.hv, 0.0)
    local w = math.min(1.0, (e - F.THROW_STEPS) / (a.steps - F.THROW_STEPS))
    return a.x, mix(wy, G.back - a.y, w), mix(wz, LAND_Z, w * w), 90.0 * (1.0 - w)
end

local function place(b, o, x, y, z)
    local dx, dy, dz = x - o.x, y - o.y, z - o.z
    if dx > 5e-5 or dx < -5e-5 or dy > 5e-5 or dy < -5e-5 or dz > 5e-5 or dz < -5e-5 then
        o.x, o.y, o.z = x, y, z
        put(b.fr, o.obj, x, y, z)
    end
end

-- 飛んでいるコイン
local function moveCoin(b, o, x, y, z, tilt)
    if tilt ~= o.tilt then
        o.tilt = tilt
        SetEntityRotation(o.obj, tilt, 0.0, b.m.heading + (tilt == 0.0 and o.yaw or 0.0), 2, false)
    end
    o.flew = true
    place(b, o, x, y, z)
end

-- 四元数（w, x, y, z）の向きにする。ゲームの回転は Z → X → Y の順（order 2）
local function turn(b, obj, w, x, y, z)
    local m32 = math.max(-1.0, math.min(1.0, 2.0 * (y * z + w * x)))
    local m31, m33 = 2.0 * (x * z - w * y), 1.0 - 2.0 * (x * x + y * y)
    local m12, m22 = 2.0 * (x * y - w * z), 1.0 - 2.0 * (x * x + z * z)
    SetEntityRotation(obj, math.deg(math.asin(m32)), math.deg(math.atan(-m31, m33)), b.m.heading + math.deg(math.atan(-m12, m22)), 2, false)
end

-- 盤面のコイン。(lx, ly) は浮いている側の向き（模型の x, y。長さ 1 でいっぱいに傾く）。その側が下がる
local function restCoin(b, o, x, y, z, lx, ly, soft)
    if o.flew then
        -- 着いた直後。玉に当たって脇へずれた分は、滑るように見せる
        o.flew = nil
        o.sx, o.sy = o.x - x, o.y - y
        o.lx, o.ly = 0.0, 0.0
    end
    if o.sx then
        o.sx, o.sy = o.sx * (1.0 - soft), o.sy * (1.0 - soft)
        if o.sx * o.sx + o.sy * o.sy < 1e-7 then o.sx, o.sy = nil, nil else
            x, y = x + o.sx, y + o.sy
            b.settling = true
        end
    end
    if not o.lx then o.lx, o.ly = lx, ly end -- 最初に並べるときは、いきなり傾けておく
    local dx, dy = lx - o.lx, ly - o.ly
    if dx * dx + dy * dy > 4e-4 then
        o.lx, o.ly = o.lx + dx * soft * 0.6, o.ly + dy * soft * 0.6
        b.settling = true
        o.tilt = nil
    end
    local k = math.sqrt(o.lx * o.lx + o.ly * o.ly)
    if o.tilt ~= 0.0 then
        o.tilt = 0.0
        if k < 0.02 then
            SetEntityRotation(o.obj, 0.0, 0.0, b.m.heading + o.yaw, 2, false)
        else
            -- 傾き × コインごとの向き
            local h, g = math.rad(LEAN * k) * 0.5, math.rad(o.yaw) * 0.5
            local sh, ch, sg, cg = math.sin(h), math.cos(h), math.sin(g), math.cos(g)
            local ax, ay = -o.ly / k * sh, o.lx / k * sh
            turn(b, o.obj, ch * cg, ax * cg + ay * sg, ay * cg - ax * sg, ch * sg)
        end
    end
    place(b, o, x, y, z - LEAN_DROP * k)
end

-- 玉。動いた分だけ転がす。slide は、乗っている押し板が動いた分（その分は転がらない）
local function moveBall(b, o, x, y, z, slide)
    if o.x < 90.0 then
        local dx, dy = x - o.x, y - o.y - slide
        local d = math.sqrt(dx * dx + dy * dy)
        if d > 1e-5 then
            local h = d / G.ball * 0.5
            local s, w = math.sin(h), math.cos(h)
            local ax, ay = -dy / d * s, dx / d * s
            local qw, qx, qy, qz = o.qw, o.qx, o.qy, o.qz
            qw, qx, qy, qz = w * qw - ax * qx - ay * qy, w * qx + ax * qw + ay * qz, w * qy + ay * qw - ax * qz, w * qz + ax * qy - ay * qx
            local k = 1.0 / math.sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
            o.qw, o.qx, o.qy, o.qz = qw * k, qx * k, qy * k, qz * k
            turn(b, o.obj, o.qw, o.qx, o.qy, o.qz)
        end
        dx, dy = x - o.x, y - o.y
        if dx * dx + dy * dy < 1e-10 and math.abs(z - o.z) < 5e-5 then return end
    else
        turn(b, o.obj, o.qw, o.qx, o.qy, o.qz)
    end
    o.x, o.y, o.z = x, y, z
    put(b.fr, o.obj, x, y, z)
end

-- 玉の真ん中の高さ。ふだんは面に接している。落ちた直後など、コインに重なっている間はその上に乗せる
local function ballHeight(st, ball)
    local h = G.ball
    local reach = G.R + G.ball
    for i = 1, #st.coins do
        local c = st.coins[i]
        if c.s == ball.s then
            local dx, dy = c.x - ball.x, c.y - ball.y
            local d2 = dx * dx + dy * dy
            if d2 < reach * reach then
                local e = math.max(0.0, math.sqrt(d2) - G.R)
                h = math.max(h, (c.l + 1) * G.T + math.sqrt(G.ball * G.ball - e * e))
            end
        end
    end
    return (ball.s == 1 and G.top or G.bed) + h
end

local function newCoin(b, id)
    -- 平らに置いたときの向きは、コインごとに変える（同じ向きに揃うと作り物に見える）
    local o = { kind = 0, obj = takeProp(b, 0), x = 99.0, y = 0.0, z = 0.0, tilt = nil, yaw = (id * 47 % 360) + 0.0 }
    b.objs[id] = o
    return o
end

local function newBall(b, id, color)
    -- 最初の向きは、玉ごとに変える（四元数なので長さを 1 に揃える）
    local qx, qy, qz = (id * 37 % 101) / 101.0 - 0.5, (id * 53 % 97) / 97.0 - 0.5, (id * 71 % 89) / 89.0 - 0.5
    local k = 1.0 / math.sqrt(0.25 + qx * qx + qy * qy + qz * qz)
    local o = { kind = color, obj = takeProp(b, color), x = 99.0, y = 0.0, z = 0.0, qw = 0.5 * k, qx = qx * k, qy = qy * k, qz = qz * k }
    b.objs[id] = o
    return o
end

-- 1 きざみ進める。落ちたコインには、落ちる動きを付ける
local function stepBoard(b)
    local out = b.out -- 毎きざみ作り直さずに使い回す
    for i = #out, 1, -1 do out[i] = nil end
    local air = #b.st.air
    F.step(b.st, out)
    if #b.st.air < air then sfx('land') end
    for _, c in ipairs(out) do
        local o = b.objs[c.id]
        if o then
            b.objs[c.id] = nil
            b.falls[#b.falls + 1] = {
                kind = o.kind, obj = o.obj, x = c.x, y = G.back - c.y, z = G.bed + (c.ball and G.ball or G.T * (c.l + 0.5)), e = 0.0,
                vx = c.front and 0.0 or (c.x > 0 and 0.12 or -0.12), vy = c.front and -0.16 or 0.0, front = c.front, ball = c.ball and o,
            }
        end
        sfx(c.ball and c.front and 'ball' or c.front and 'front' or 'side')
    end
    for _, o in ipairs(b.st.balls) do o.h = ballHeight(b.st, o) end
    if b.hash and b.hash.t <= b.st.t then
        if b.hash.t == b.st.t and b.hash.h ~= F.hash(b.st) then resync(b) end
        b.hash = nil
    end
end

-- 狙いをサーバーへ送る前に、手元で飛ばし始める（通信の往復ぶん待たされないように）。ax, av は 0.1mm の整数
local function throwNow(b, ax, av)
    b.throws[#b.throws + 1] = {
        ax = ax, av = av, e = 0.0, u = 0.0,
        o = { kind = 0, obj = takeProp(b, 0), x = 99.0, y = 0.0, z = 0.0, tilt = nil, yaw = (ax * 47 % 360) + 0.0 },
    }
end

-- 返事がまだのコイン。断られたもの（枚数・間隔）は、返事が来ないまま消える
-- 台が止まっている間は盤面の時刻も止まるので、時間は自分で数える
local function drawThrows(b, dt)
    for i = #b.throws, 1, -1 do
        local g = b.throws[i]
        g.e = g.e + dt * F.HZ
        if g.e > 40.0 then
            freeProp(b, g.o)
            table.remove(b.throws, i)
        else
            g.u = math.min(0.85, g.e / (b.late + F.THROW_STEPS))
            moveCoin(b, g.o, flight(g.u, g.ax / 10000.0, g.av / 10000.0, b.push or G.pushMin))
        end
    end
end

local function drawFalls(b, dt)
    for i = #b.falls, 1, -1 do
        local f = b.falls[i]
        f.e = f.e + dt
        local e = f.e
        if e > 0.42 then
            table.remove(b.falls, i)
            freeProp(b, f)
        else
            local x, y, z = f.x + f.vx * e, f.y + f.vy * e, f.z - 4.9 * e * e
            if f.ball then
                moveBall(b, f.ball, x, y, z, 0.0)
            else
                put(b.fr, f.obj, x, y, z)
            end
            if f.ball then -- 向きは moveBall が決めた
            elseif f.front then
                SetEntityRotation(f.obj, 420.0 * e, 0.0, b.m.heading, 2, false)
            else
                SetEntityRotation(f.obj, 0.0, (f.x > 0 and 420.0 or -420.0) * e, b.m.heading, 2, false)
            end
        end
    end
end

-- 1 フレームぶん。smooth が真なら、きざみの間もなめらかに動かす（遊んでいる人）
local function updateBoard(b, dt, smooth)
    local st = b.st
    -- サーバーの時刻を見積もり、少し遅れて付いていく
    local now = GetGameTimer()
    local target = b.serverT + (now - b.heardAt) * F.HZ / 1000.0 - LAG
    local limit = b.stopT or (b.serverT + AHEAD)
    if b.stopT then target = b.stopT + 0.0 end
    local diff = target - b.play
    if diff > 60.0 then resync(b) end
    local rate = 1.0 + math.max(-0.2, math.min(0.2, diff * 0.05))
    if diff > 12.0 then rate = 4.0 end -- 大きく遅れたら早送りで追いつく
    b.play = math.min(b.play + dt * F.HZ * rate, limit + 0.0)
    local stepped = false
    for _ = 1, 12 do
        if st.t >= b.play then break end
        stepBoard(b)
        stepped = true
    end
    if st.t < b.play then b.play = st.t + 0.0 end

    -- 表示と持ち枚数は、盤面の時刻に合わせて切り替える
    while b.views[1] and b.views[1].t <= b.play + 0.5 do
        local e = table.remove(b.views, 1)
        local v = e.v
        if v then
            if v.spin and (not b.view.spin or b.view.spin.from ~= v.spin.from) then b.reels = 0 end
            b.view = v
        else
            b.view.queue = e.q -- 当たりのコインが降っている間は、残りの枚数だけが届く
        end
        if seated and seated.id == b.id and (v or seated.panel) then SendNUIMessage({ action = 'pusher:view', view = b.view }) end
    end
    while b.seats[1] and b.seats[1].t <= b.play + 0.5 do
        SendNUIMessage({ action = 'pusher:seat', info = table.remove(b.seats, 1) })
    end

    drawFalls(b, dt)
    if #b.throws > 0 then drawThrows(b, dt) end
    if not (smooth or stepped or b.fill or b.settling) then return end

    local u = smooth and math.max(0.0, math.min(1.0, b.play - (st.t - 1))) or 1.0
    local t0 = math.max(0, st.t - 1)
    local push = mix(F.pusherAt(t0), F.pusherAt(st.t), u)
    local slide = 0.0 -- 押し板が動いた分（模型の y）
    if push ~= b.push then
        slide = (b.push or push) - push
        b.push = push
        put(b.fr, b.m.plate, 0.0, G.back - push, G.bed)
    end

    local fresh = 0
    local soft = math.min(1.0, dt * 16.0)
    b.settling = false
    for i = 1, #st.coins do
        local c = st.coins[i]
        local o = b.objs[c.id]
        if not o and fresh < MAX_NEW then
            fresh = fresh + 1
            o = newCoin(b, c.id)
        end
        if o then
            local x0, y0 = c.x0 or c.x, c.y0 or c.y
            local z = (c.s == 1 and G.top or G.bed) + G.T * (c.l + 0.5)
            -- 段が変わるときは、すっと下りる（乗る）ように見せる
            if o.x < 90.0 then
                local now = o.z + (o.flew and 0.0 or LEAN_DROP * math.sqrt((o.lx or 0.0) ^ 2 + (o.ly or 0.0) ^ 2))
                local dz = z - now
                if dz > 1e-4 or dz < -1e-4 then
                    z = now + dz * soft
                    b.settling = true
                end
            end
            -- 片側だけ下のコインに乗っていれば、浮いている側を下げる
            local lx, ly = 0.0, 0.0
            if c.l > 0 and c.n and c.n > 0 then lx, ly = c.ux / c.n, -c.uy / c.n end
            restCoin(b, o, mix(x0, c.x, u), G.back - mix(y0, c.y, u), z, lx, ly, soft)
        end
    end
    for i = 1, #st.balls do
        local c = st.balls[i]
        local o = b.objs[c.id] or newBall(b, c.id, c.c)
        local z = c.h or ballHeight(st, c)
        if o.x < 90.0 then
            local dz = z - o.z
            if dz > 1e-4 or dz < -1e-4 then
                z = o.z + dz * soft
                b.settling = true
            end
        end
        moveBall(b, o, mix(c.x0 or c.x, c.x, u), G.back - mix(c.y0 or c.y, c.y, u), z, c.s == 1 and slide or 0.0)
    end
    for i = 1, #st.air do
        local a = st.air[i]
        local x, y, z, tilt = airPose(a, b.play)
        if x and a.ball then
            moveBall(b, b.objs[a.id] or newBall(b, a.id, a.ball), x, y, z, 0.0)
        elseif x then
            moveCoin(b, b.objs[a.id] or newCoin(b, a.id), x, y, z, tilt)
        end
    end
    -- 全部並んだら、模型の山と入れ替える
    if b.fill and fresh < MAX_NEW then
        b.fill = false
        SetEntityVisible(b.m.pile, false, false)
    end
end

---------------------------------------------------------------------------
-- 数字の表示（台の中の 3 桁、ジャックポットの枚数、抽選まであと何個か）
---------------------------------------------------------------------------

local TXD, LED = 'ta_arcade_pusher', 'led'
local CELLS = 10 -- 0〜9 の並び（blender/make_pusher_led.py が作る）
local drawPoly = DrawTexturedPoly or DrawSpritePoly or function(...)
    Citizen.InvokeNative(0x29280002282F1928, ...)
end

CreateThread(function()
    local txd = CreateRuntimeTxd(TXD)
    CreateRuntimeTextureFromImage(txd, LED, 'html/img/pusher_led.png')
end)

-- 桁を描く場所。台は動かないので、四隅の座標は盤面を出すときに 1 回だけ計算する
local FACE_Y, PANEL_Y = 0.2360, 0.2935 -- 数字の箱の面、その下の「抽選まであと」の札の面
displayCells = function(fr)
    local function cell(x, z, w, h, y)
        local lx, ly = toWorld(fr, x - w * 0.5, y or FACE_Y, 0.0)
        local rx, ry = toWorld(fr, x + w * 0.5, y or FACE_Y, 0.0)
        return { lx, ly, rx, ry, fr.z + z + h * 0.5, fr.z + z - h * 0.5 }
    end
    local big, small = {}, {}
    for i = 1, 3 do
        big[i] = cell((i - 2) * 0.118, 1.430, 0.0587, 0.088)
        small[i] = cell(0.040 + (i - 1) * 0.026, 1.512, 0.0173, 0.026)
    end
    return { big = big, small = small, need = cell(0.0665, 1.306, 0.0320, 0.048, PANEL_Y) }
end

local function drawDigit(c, n, r, g, b, a)
    local u0, u1 = n / CELLS, (n + 1) / CELLS
    local lx, ly, rx, ry, zt, zb = c[1], c[2], c[3], c[4], c[5], c[6]
    drawPoly(lx, ly, zt, lx, ly, zb, rx, ry, zt, r, g, b, a, TXD, LED, u0, 0.0, 1.0, u0, 1.0, 1.0, u1, 0.0, 1.0)
    drawPoly(rx, ry, zt, lx, ly, zb, rx, ry, zb, r, g, b, a, TXD, LED, u1, 0.0, 1.0, u0, 1.0, 1.0, u1, 1.0, 1.0)
end

-- 数字が見える向きか（画面の外・台の裏側からは描かない）
local function displaySeen(b)
    if not IsEntityOnScreen(b.m.obj) then return false end
    local p, fr = GetFinalRenderedCamCoord(), b.fr
    return (p.x - fr.x) * fr.s - (p.y - fr.y) * fr.c > 0.0
end

local STOPS = { 0.42, 0.66, 0.95 } -- 変動のうち、1〜3 桁目が止まる所

local function drawDisplay(b)
    local v = b.view
    if not v then return end
    local big, small = b.cells.big, b.cells.small
    local sp = v.spin
    local d = sp and sp.d or v.last or { 7, 7, 7 }
    local ticks = math.floor(b.play)
    local u = sp and (b.play - sp.from) / (sp.till - sp.from) or 1.0
    local reach = sp and d[1] == d[2] and u >= STOPS[2] and u < STOPS[3]
    local win = (sp and sp.kind and u >= STOPS[3]) or v.queue > 0
    local stopped = 0
    for i = 1, 3 do
        local n = d[i]
        if sp and u < STOPS[i] then
            n = (ticks // 2 * 3 + i * 4) % 10
        else
            stopped = stopped + 1
        end
        drawDigit(big[i], 8, 255, 40, 24, 26)
        if not (win and ticks // 5 % 2 == 1) then
            if reach and i < 3 then drawDigit(big[i], n, 255, 176, 40, 255)
            else drawDigit(big[i], n, 255, 48, 28, 255) end
        end
    end
    if sp and stopped > (b.reels or 0) then
        b.reels = stopped
        sfx(stopped == 2 and d[1] == d[2] and 'reach' or 'reel')
        if stopped == 3 and sp.kind then sfx('win', sp.kind) end
    end
    drawDigit(b.cells.need, 8, 60, 255, 120, 22)
    if v.need then drawDigit(b.cells.need, math.max(0, math.min(9, v.need)), 70, 255, 130, 255) end
    local pool = v.pool or 0
    for i = 1, 3 do
        local n = pool // (10 ^ (3 - i)) % 10
        drawDigit(small[i], 8, 255, 150, 30, 26)
        if pool >= 10 ^ (3 - i) then
            drawDigit(small[i], math.floor(n), 255, 170, 48, 255)
        end
    end
end

---------------------------------------------------------------------------
-- どの台の盤面を出すか
---------------------------------------------------------------------------

AC.registerGame('pusher', {
    lampLight = C.LampLight,
    targetOptions = function(id)
        return {
            {
                name = 'ta_arcade_pusher_play', icon = 'fa-solid fa-coins', label = 'コインプッシャーで遊ぶ', distance = 2.0,
                canInteract = function() return not AC.busy and AC.machines[id] and not AC.machines[id].busy end,
                onSelect = function() play(id) end,
            },
            {
                name = 'ta_arcade_pusher_data', icon = 'fa-solid fa-chart-column', label = 'データを見る', distance = 2.5,
                canInteract = function() return not AC.busy end,
                onSelect = function() showData(id) end,
            },
        }
    end,
    forceClose = function() if AC.pusherForceClose then AC.pusherForceClose() end end,
    -- 台には、押し板と「コインの山」を付ける
    onSpawn = function(m)
        if not lib.requestModel(PLATE, 10000) or not lib.requestModel(PILE, 10000) then return end
        if not m.obj then return end -- 読み込みを待つ間に片付けられた
        local fr = frameOf(m)
        m.plate, m.pile = makeProp(PLATE), makeProp(PILE)
        for _, obj in ipairs({ m.plate, m.pile }) do SetEntityHeading(obj, m.heading) end
        put(fr, m.plate, 0.0, REST_Y, G.bed)
        put(fr, m.pile, 0.0, 0.0, 0.0)
        SetModelAsNoLongerNeeded(PLATE)
        SetModelAsNoLongerNeeded(PILE)
    end,
    onDespawn = function(m)
        if board and board.id == m.id then closeBoard() end
        removeProp(m.plate)
        removeProp(m.pile)
        m.plate, m.pile = nil, nil
    end,
})

CreateThread(function()
    local asked = false
    while true do
        local pos = GetEntityCoords(cache.ped)
        local best, bestD = nil, C.WatchDistance
        for id, m in pairs(AC.machines) do
            if m.game == 'pusher' and m.obj and m.plate then
                local d = #(pos - m.coords)
                -- いま出している台を少しひいきする（台の間に立ったとき、行ったり来たりしない）
                if board and board.id == id then d = d - 1.0 end
                if seated and seated.id == id then d = -10.0 end
                if d < bestD then best, bestD = id, d end
            end
        end
        if best ~= (board and board.id) then
            if best then
                if loadModels() then openBoard(best) end
            else
                closeBoard()
            end
        elseif board and (not board.st or board.broken) and GetGameTimer() - board.askedAt > 2000 then
            askField(board.id) -- 返事が無い・ずれたまま
        end
        -- 見るのをやめたことは、一度だけ伝える
        if board then asked = true elseif asked then
            asked = false
            TriggerServerEvent('ta-arcade:pusher:watch', nil)
        end
        Wait(500)
    end
end)

CreateThread(function()
    local last = GetGameTimer()
    while true do
        local b = board
        if b and b.st then
            local now = GetGameTimer()
            local dt = math.min(0.25, (now - last) / 1000.0)
            last = now
            local mine = seated ~= nil and seated.id == b.id
            updateBoard(b, dt, mine)
            if mine or displaySeen(b) then
                drawDisplay(b)
                Wait(0)
            else
                Wait(60) -- 見えていない間は、計算だけ続ける
            end
        else
            last = GetGameTimer()
            Wait(100)
        end
    end
end)

---------------------------------------------------------------------------
-- 遊ぶ
---------------------------------------------------------------------------

local function aimCam(s, dt)
    -- 寄りと引きの間をなめらかに動かす。止まっている間は何もしない
    local want = s.wide and 1.0 or 0.0
    if s.zoom == want then return end
    s.zoom = s.zoom + (want - s.zoom) * math.min(1.0, dt * 6.0)
    if math.abs(want - s.zoom) < 0.002 then s.zoom = want end
    local n, w = C.Camera.near, C.Camera.wide
    local p, l = n.pos + (w.pos - n.pos) * s.zoom, n.look + (w.look - n.look) * s.zoom
    local px, py, pz = toWorld(s.fr, p.x, p.y, p.z)
    local lx, ly, lz = toWorld(s.fr, l.x, l.y, l.z)
    SetCamCoord(s.cam, px, py, pz)
    PointCamAtCoord(s.cam, lx, ly, lz)
    SetCamFov(s.cam, n.fov + (w.fov - n.fov) * s.zoom)
end

-- 照準の先を、狙いの (x, v) にする。横の壁は無いものとして床か奥の壁に当て、あとで範囲に収める
local function aimAt(s, push)
    local fr = s.fr
    local o, d = GetWorldCoordFromScreenCoord(s.cx, s.cy)
    local wx, wy = o.x - fr.x, o.y - fr.y
    local ox, oy, oz = wx * fr.c + wy * fr.s, wy * fr.c - wx * fr.s, o.z - fr.z
    local dx, dy, dz = d.x * fr.c + d.y * fr.s, d.y * fr.c - d.x * fr.s, d.z
    if dz < -1e-4 then
        local t = (G.top - oz) / dz
        local v = G.back - (oy + dy * t)
        if v >= 0.0 and v <= push then return ox + dx * t, v end
        if v > push then
            t = (G.bed - oz) / dz
            return ox + dx * t, math.max(push + 0.001, G.back - (oy + dy * t))
        end
    end
    if dy < 1e-4 then return 0.0, F.Aim.near end
    -- 奥の壁。表示の箱に先に当たれば、箱の前の面
    local t = (BOX.y - oy) / dy
    local x, z = ox + dx * t, oz + dz * t
    if x > BOX.x or x < -BOX.x or z < BOX.z0 or z > BOX.z1 then
        t = (G.back - oy) / dy
        x, z = ox + dx * t, oz + dz * t
    end
    return x, math.min(-0.0001, G.top - z)
end

-- 照準を動かす。投げられない所へは出ない（ふちで止まる）
local function moveAim(s, dt)
    local dx, dy = GetDisabledControlNormal(0, 1), GetDisabledControlNormal(0, 2)
    local k = C.AimSpeed
    if not IsUsingKeyboard(0) then k = C.AimPadSpeed * dt end -- コントローラーは倒している間動く
    local aspect = GetAspectRatio(false)
    s.cx = math.max(0.0, math.min(1.0, s.cx + dx * k))
    s.cy = math.max(0.0, math.min(1.0, s.cy + dy * k * aspect))
    local push = board and board.id == s.id and board.push or G.pushMin
    local x, v = aimAt(s, push)
    s.ax, s.av = F.clampAim(x, v)
    if math.abs(s.ax - x) + math.abs(s.av - v) > 0.0005 then
        local on, cx, cy = GetScreenCoordFromWorldCoord(toWorld(s.fr, surface(s.ax, s.av, push)))
        if on then s.cx, s.cy = cx, cy end
    end
    -- 白い＋（黒いふち付き。明るいコインの上でも見えるように）
    local w, h = 0.034 / aspect, 0.034
    local tw, th = 0.0026 / aspect, 0.0026
    DrawRect(s.cx, s.cy, w + tw, th * 2.2, 0, 0, 0, 130)
    DrawRect(s.cx, s.cy, tw * 2.2, h + th, 0, 0, 0, 130)
    DrawRect(s.cx, s.cy, w, th, 255, 255, 255, 245)
    DrawRect(s.cx, s.cy, tw, h, 255, 255, 255, 245)
end

-- 画面とカメラを戻す。どの経路（精算・失敗・死亡・切り替え・停止）でもここを通る
local function standUp()
    local s = seated
    seated = nil
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'pusher:close' })
    if s then
        RenderScriptCams(false, true, 400, true, true)
        DestroyCam(s.cam, false)
        local ped = cache.ped
        ClearPedTasks(ped)
        local m = AC.machines[s.id]
        if m and m.obj then
            -- 椅子の後ろに降ろす
            local o = C.StandOffset
            local p = GetOffsetFromEntityInWorldCoords(m.obj, o.x, o.y, o.z)
            SetEntityCoords(ped, p.x, p.y, p.z, false, false, false, false)
            SetEntityHeading(ped, m.heading)
        end
        -- 精算に使った Esc で、続けてポーズ画面が開かないようにする
        CreateThread(function()
            local till = GetGameTimer() + 400
            while GetGameTimer() < till do
                DisableControlAction(0, 199, true)
                DisableControlAction(0, 200, true)
                Wait(0)
            end
        end)
    end
    AC.busy = false
end

local function leaveSeat()
    local s = seated
    if not s or s.leaving then return end
    s.leaving = true
    local res = lib.callback.await('ta-arcade:pusher:leave', false)
    if seated == s then standUp() end
    if not res then
        AC.notify('サーバーから返事がありません。コインはサーバーに残っていて、あとで精算されます', 'error')
    elseif res.yen and res.yen > 0 then
        AC.notify(('精算しました（%s を受け取りました）'):format(AC.yen(res.yen)), 'success')
    end
end

-- キャラクターの切り替え: サーバーが精算済みなので、画面を閉じて立つだけ
AC.pusherForceClose = function()
    if seated then standUp() end
end

-- サーバーの側で席を空けた（離れすぎ・長い間投入が無い）
RegisterNetEvent('ta-arcade:pusher:left', function(reason, yen)
    if seated then standUp() end
    AC.notify(reason, 'info')
    if yen and yen > 0 then AC.notify(('%s を受け取りました'):format(AC.yen(yen)), 'success') end
end)

RegisterNetEvent('ta-arcade:pusher:seat', function(info)
    local s = seated
    if not s or info.id ~= s.id then return end
    if info.stop then
        s.auto, s.held = false, true
        s.nextDrop = GetGameTimer() + 1000
        for _, g in ipairs(board and board.throws or {}) do g.e = 99.0 end -- 手元で飛ばした分は、次の描画で消す
        AC.notify(info.stop, 'error')
        SendNUIMessage({ action = 'pusher:auto', on = false })
    end
    if info.cashOut and info.cashOut > 0 then
        AC.notify(('コインがいっぱいなので %s を現金で受け取りました'):format(AC.yen(info.cashOut)), 'success', 3000)
    end
    -- 増えた分は、画面のコインが前から落ちるのに合わせて数える。減った分・知らせはすぐ出す
    if info.balls > s.balls and not info.lent and board and board.id == s.id and board.st then
        board.seats[#board.seats + 1] = info
    else
        if board then board.seats = {} end
        SendNUIMessage({ action = 'pusher:seat', info = info })
    end
    s.balls, s.cash = info.balls, info.cash
end)

local function control(s, dt)
    DisableAllControlActions(0)
    EnableControlAction(0, 245, true) -- チャット
    EnableControlAction(0, 249, true) -- 声
    -- 管理パネル・チャットなど、ほかの画面に入力している間は触らない
    if s.panel or IsNuiFocused() or IsPauseMenuActive() then
        s.held = true
        return
    end
    if GetGameTimer() < s.ready then return end -- カメラが台に着くまで
    moveAim(s, dt)
    local press = IsDisabledControlPressed(0, 38) or IsDisabledControlPressed(0, 22) or IsDisabledControlPressed(0, 24)
    if not press then s.held = false end
    if IsDisabledControlJustPressed(0, 45) then
        s.auto = not s.auto
        SendNUIMessage({ action = 'pusher:auto', on = s.auto })
    end
    if IsDisabledControlJustPressed(0, 0) then s.wide = not s.wide end
    if IsDisabledControlJustPressed(0, 244) then SendNUIMessage({ action = 'hud:mute' }) end
    if s.admin and IsDisabledControlJustPressed(0, 47) then
        s.panel = true
        SetNuiFocus(true, true)
        SendNUIMessage({ action = 'pusher:panel', on = true })
    end
    if GetGameTimer() > (s.guard or 0) and (IsDisabledControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 200)) then
        CreateThread(leaveSeat)
        return
    end
    local now = GetGameTimer()
    if ((press and not s.held) or s.auto) and now >= s.nextDrop then
        s.nextDrop = now + C.DropInterval
        local ax, av = math.floor(s.ax * 10000 + 0.5), math.floor(s.av * 10000 + 0.5)
        local b = board
        if b and b.id == s.id and b.st and s.balls + math.floor(s.cash / C.CoinPrice) > 0 then
            throwNow(b, ax, av)
            sfx('throw')
        end
        TriggerServerEvent('ta-arcade:pusher:drop', ax, av)
    end
end

play = function(id)
    local m = AC.machines[id]
    if not m or not m.obj or AC.busy then return end
    AC.busy = true
    -- 隣の台の盤面を出していたら、先にこの台へ切り替える（席に着くと盤面が届く）
    if (not board or board.id ~= id) and loadModels() then openBoard(id) end
    local res = lib.callback.await('ta-arcade:pusher:sit', false, id)
    if not res or not res.ok then
        AC.busy = false
        AC.notify(res and res.reason or '始められませんでした', 'error')
        return
    end
    local s = {
        id = id, fr = frameOf(m), cx = 0.5, cy = 0.5, auto = false, held = true, wide = false, zoom = 0.001, balls = res.info.balls, cash = res.info.cash,
        nextDrop = 0, ready = GetGameTimer() + 550, admin = res.info.admin ~= nil, panel = false,
    }
    local o = C.SitOffset
    local p = GetOffsetFromEntityInWorldCoords(m.obj, o.x, o.y, o.z)
    TaskStartScenarioAtPosition(cache.ped, C.SitScenario, p.x, p.y, p.z, m.heading, 0, true, true)
    s.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    SetCamNearClip(s.cam, 0.03)
    seated = s
    aimCam(s, 0.0)
    RenderScriptCams(true, true, 500, true, true)
    SendNUIMessage({
        action = 'pusher:open', info = res.info, price = C.CoinPrice, lend = C.LendUnit, scale = Config.UiScale,
        view = board and board.id == id and board.view or nil,
    })

    CreateThread(function()
        local last = GetGameTimer()
        while seated == s do
            local now = GetGameTimer()
            local dt = math.min(0.1, (now - last) / 1000.0)
            last = now
            control(s, dt)
            aimCam(s, dt)
            SetEntityLocallyInvisible(cache.ped) -- 自分の体がカメラをふさがないように（自分の画面だけ）
            Wait(0)
        end
    end)

    -- 倒れたり車に乗せられたりしたら席を立つ
    CreateThread(function()
        while seated == s do
            if IsEntityDead(cache.ped) or IsPedRagdoll(cache.ped) or IsPedInAnyVehicle(cache.ped, false) or not AC.machines[id] then
                leaveSeat()
                break
            end
            Wait(500)
        end
    end)
end

showData = function(id)
    local res = lib.callback.await('ta-arcade:data', false, id)
    if not res then return end
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'pusher:data', id = id, data = res.data })
end

---------------------------------------------------------------------------
-- 画面からの操作
---------------------------------------------------------------------------

RegisterNUICallback('pusher:closeData', function(_, cb)
    cb({ ok = true })
    if not seated then SetNuiFocus(false, false) end
end)

-- 遊んでいる管理者だけ（台の横の管理パネル）
RegisterNUICallback('pusherAdmin:close', function(_, cb)
    cb({ ok = true })
    if seated then
        seated.panel = false
        seated.guard = GetGameTimer() + 400 -- 閉じるのに使った Esc で、続けて席を立たないように
        SetNuiFocus(false, false)
    end
end)

RegisterNUICallback('pusherAdmin:force', function(data, cb)
    cb(lib.callback.await('ta-arcade:pusher:adminForce', false, data.mode) or { ok = false })
end)

RegisterNUICallback('pusherAdmin:setting', function(data, cb)
    cb(lib.callback.await('ta-arcade:pusher:adminSetting', false, data.setting) or { ok = false })
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if seated then
        SetNuiFocus(false, false)
        RenderScriptCams(false, false, 0, true, true)
        ClearPedTasks(cache.ped)
    end
    closeBoard()
end)
