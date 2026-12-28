-- ta-arcade のクレーンゲーム「NEON CLAW」: 台の中のアームとカプセルをゲームの世界で動かし、そのまま遊ぶ
-- 動きの計算はサーバーと同じもの（shared/crane_physics.lua）。どこで下ろしたかとアームの強さだけを受け取り、同じ計算で追いかける
-- 取れたかどうかと中身はサーバーが決める。周りの人の画面でも、同じアームとカプセルが同じように動く
local AC = ArcadeClient
local St = AC.stage
local P = CranePhysics
local G = P.Geo
local C = Config.Crane

local COUNT = G.count
local HZ = P.HZ
local STEPS_MAX = 40        -- 1 回の描画で進める計算の上限（途中から見た台は、これで早送りして追いつく）
local MAKE_PER_FRAME = 10   -- 1 回の描画で作るカプセルの数
local SEND_MS = 120         -- 動かしている位置を送る間隔
local OUT_MAX, OUT_MS = 3, 6000 -- 取り出し口に見せるカプセルの数と時間

local M = {
    still = `ta_crane_idle`, bridge = `ta_crane_bridge`, trolley = `ta_crane_trolley`, wire = `ta_crane_wire`,
    hub = `ta_crane_hub`, finger = `ta_crane_finger`, stick = `ta_crane_stick`,
    -- 台のガラス。カプセルのあとに描かせるために、台から分けてある（blender/build_crane.py の window・guard）
    window = `ta_crane_window`, guard = `ta_crane_guard`,
}
local FIXED = { 'still', 'window', 'guard' } -- 台と一緒に置いておくもの
-- 遠くから見る台の、動かないカプセルの山（7・20・34・50 個）。残りの数にいちばん近いものを出す
local HEAPS = { `ta_crane_heap_1`, `ta_crane_heap_2`, `ta_crane_heap_3`, `ta_crane_heap_4` }
-- カプセル: g = アイテム、m = 現金（色は 5 色）。中身の並び（kinds）の「-」は、箱に無いカプセル
local CAPS = {
    g = { `ta_crane_cap_g1`, `ta_crane_cap_g2`, `ta_crane_cap_g3`, `ta_crane_cap_g4`, `ta_crane_cap_g5` },
    m = { `ta_crane_cap_m1`, `ta_crane_cap_m2`, `ta_crane_cap_m3`, `ta_crane_cap_m4`, `ta_crane_cap_m5` },
}

-- 部品の位置（blender/crane_stats.json の layout と同じ。tests/check.js が照らし合わせる）
local STICK = { -0.2, -0.5036, 0.8725 }
local BUTTON = { 0.2, -0.5081, 0.8889 }
local NORMAL = { 0.0, -0.2646, 0.9643 } -- 操作盤の面の向き
local PRICE = { -0.0525, -0.4378, 0.8936 }
local TIME = { 0.08, -0.4378, 0.8936 }
local OUTLET = { -0.266, -0.31, 0.382 }
local HUB_TOP, WIRE = 0.078, 0.32
local DIGIT = 0.030 -- 数字の高さ

local floor, max, min, abs, deg, atan, asin, rad, cos, sin = math.floor, math.max, math.min, math.abs, math.deg, math.atan, math.asin, math.rad, math.cos, math.sin

local FINGER = {}
for k = 1, 3 do
    local a = 90.0 + 120.0 * (k - 1)
    FINGER[k] = { yaw = a, x = cos(rad(a)) * G.pivot, y = sin(rad(a)) * G.pivot }
end

local function clamp(v, lo, hi) return max(lo, min(hi, v)) end

local function send(name, d)
    d = d or {}
    d.action = 'crane:' .. name
    SendNUIMessage(d)
end

local function sfx(v, name)
    if St.isSeated(v.id) then SendNUIMessage({ action = 'crane:sfx', name = name }) end
end

---------------------------------------------------------------------------
-- カプセル
---------------------------------------------------------------------------

-- 箱に無い番号は nil
local function capModel(kinds, i)
    local set = CAPS[kinds:sub(i, i)]
    return set and set[(i - 1) % 5 + 1]
end

-- 遠くから見る台の山を、残りの数（m.look）に合わせる。近くで 1 個ずつ動かしている間は隠しておく
local function setHeap(m)
    local n = m.look or 0
    local want = n > 40 and 4 or n > 27 and 3 or n > 13 and 2 or n > 0 and 1 or nil
    if m.heapNo == want then return end
    m.heapNo = want
    CreateThread(function()
        if want and not lib.requestModel(HEAPS[want], 10000) then return end
        if m.obj and m.heapNo == want then
            St.remove(m.heap)
            m.heap = want and St.prop(HEAPS[want]) or nil
            if m.heap then
                SetEntityHeading(m.heap, m.heading)
                SetEntityCoordsNoOffset(m.heap, m.coords.x, m.coords.y, m.coords.z, false, false, false)
                local v = St.get(m.id)
                if v and v.ready then SetEntityVisible(m.heap, false, false) end
            end
        end
        if want then SetModelAsNoLongerNeeded(HEAPS[want]) end
    end)
end

-- 遠くから見る台の模型（動かないアームとカプセルの山）を出す・隠す
local function showStill(m, on)
    if m.still then SetEntityVisible(m.still, on, false) end
    if m.heap then SetEntityVisible(m.heap, on, false) end
end

-- 四元数の向きにする。ゲームの回転は Z → X → Y の順（order 2）
local function turn(obj, h, w, x, y, z)
    local m32 = clamp(2.0 * (y * z + w * x), -1.0, 1.0)
    SetEntityRotation(obj, deg(asin(m32)), deg(atan(-2.0 * (x * z - w * y), 1.0 - 2.0 * (x * x + y * y))),
        h + deg(atan(-2.0 * (x * y - w * z), 1.0 - 2.0 * (x * x + z * z))), 2, false)
end

local function placeCap(v, i, ahead)
    local st, obj = v.st, v.caps[i]
    local out = st.out[i]
    if not obj then
        v.hid[i] = out
        return
    end
    if out ~= v.hid[i] then
        v.hid[i] = out
        SetEntityVisible(obj, v.ready == true and not out, false)
    end
    if out then return end
    St.put(v.fr, obj, st.x[i] + st.vx[i] * ahead, st.y[i] + st.vy[i] * ahead, st.z[i] + st.vz[i] * ahead)
    turn(obj, v.fr.h, st.qw[i], st.qx[i], st.qy[i], st.qz[i])
end

local function reveal(v)
    if v.ready then return end
    v.ready = true
    for i = 1, COUNT do
        if v.caps[i] then SetEntityVisible(v.caps[i], not v.st.out[i], false) end
    end
    for _, obj in ipairs(v.parts) do SetEntityVisible(obj, true, false) end
    showStill(v.m, false)
end

-- カプセルを、いまの中身（v.kinds）の模型にそろえる。無い番号の物は消す
-- 最初は少しずつ作り、全部そろってから待機中の模型と入れ替える（0 個ならすぐ入れ替わる）
local function stockUp(v)
    if v.stocking then return end
    v.stocking = true
    CreateThread(function()
        local kinds
        repeat
            kinds = v.kinds
            local loaded, made = {}, 0
            for i = 1, COUNT do
                local model = capModel(kinds, i)
                if model and v.model[i] ~= model and loaded[model] == nil then
                    -- 読み込めないと ox_lib は error を投げるので、ここで受ける
                    local ok, got = pcall(lib.requestModel, model, 10000)
                    loaded[model] = ok and got and true or false
                end
            end
            for i = 1, COUNT do
                if v.gone then break end
                local model = capModel(kinds, i)
                if not model then
                    St.remove(v.caps[i])
                    v.caps[i], v.model[i] = nil, nil
                elseif v.model[i] ~= model and loaded[model] then
                    local old = v.caps[i]
                    v.caps[i], v.model[i], v.hid[i] = St.prop(model), model, nil
                    if not v.ready then SetEntityVisible(v.caps[i], false, false) end
                    placeCap(v, i, 0.0)
                    St.remove(old)
                    made = made + 1
                    if made % MAKE_PER_FRAME == 0 then Wait(0) end
                end
            end
            for model, ok in pairs(loaded) do
                if ok then SetModelAsNoLongerNeeded(model) end
            end
        until v.gone or v.kinds == kinds
        v.stocking = nil
        if v.gone then return end
        for i = 1, COUNT do
            if capModel(v.kinds, i) and not v.caps[i] then return end -- 読み込めなかった。待機中の模型を出したままにする
        end
        reveal(v)
    end)
end

local function setKinds(v, kinds)
    if type(kinds) ~= 'string' or #kinds ~= COUNT then return end
    v.kinds = kinds
    stockUp(v)
end

-- 取り出し口に落ちてきたカプセル
local function showOut(v, i)
    if not v.model[i] or not v.ready then return end
    if #v.outs >= OUT_MAX then St.remove(table.remove(v.outs, 1).obj) end
    local slot = #v.outs
    local obj = St.prop(v.model[i])
    v.outs[slot + 1] = { obj = obj, at = GetGameTimer(), x = OUTLET[1] + (slot % 2) * 0.05 - 0.02, y = OUTLET[2] + slot * 0.012, spin = i * 47.0 }
end

local function drawOuts(v, now)
    for n = #v.outs, 1, -1 do
        local o = v.outs[n]
        local t = (now - o.at) / 1000.0
        if now - o.at > OUT_MS then
            St.remove(o.obj)
            table.remove(v.outs, n)
        elseif not o.still then
            -- 落とし口の底から滑り落ちて、少しはずむ
            local fall = max(0.0, 0.16 - 4.9 * t * t)
            local hop = t > 0.18 and t < 0.38 and 0.018 * sin((t - 0.18) / 0.2 * 3.1416) or 0.0
            St.put(v.fr, o.obj, o.x, o.y, OUTLET[3] + fall + hop)
            SetEntityRotation(o.obj, 20.0, (o.spin + min(t, 0.5) * 260.0) % 360.0 - 180.0, v.fr.h + o.spin, 2, false)
            o.still = t > 0.6
        end
    end
end

---------------------------------------------------------------------------
-- アーム
---------------------------------------------------------------------------

local function drawArm(v, ahead)
    local fr, cl, o = v.fr, v.st.claw, v.obj
    local x, y, z = cl.x + cl.vx * ahead, cl.y + cl.vy * ahead, cl.z + cl.vz * ahead
    St.put(fr, o.bridge, 0.0, cl.ty, G.rail)
    St.put(fr, o.trolley, cl.tx, cl.ty, G.rail)
    St.put(fr, o.hub, x, y, z)
    -- ワイヤー: 爪から台車へ。長く伸びたときは 2 本をつなぐ
    local dx, dy, gap = cl.tx - x, cl.ty - y, G.rail - (z + HUB_TOP)
    local len = (dx * dx + dy * dy + gap * gap) ^ 0.5
    local up = clamp(gap - 0.30, 0.0, WIRE - 0.01)
    local pitch, roll = -deg(atan(dy, gap)), deg(atan(dx, gap))
    St.put(fr, o.wire, x, y, z + HUB_TOP)
    St.put(fr, o.wire2, x + dx / len * up, y + dy / len * up, z + HUB_TOP + gap / len * up)
    St.turn(fr, o.wire, pitch, roll)
    St.turn(fr, o.wire2, pitch, roll)
    for k = 1, 3 do
        local f = FINGER[k]
        St.put(fr, o.finger[k], x + f.x, y + f.y, z)
        SetEntityRotation(o.finger[k], 0.0, -deg(cl.a[k]), fr.h + f.yaw, 2, false)
    end
end

---------------------------------------------------------------------------
-- 1 プレイの再生
---------------------------------------------------------------------------

local EMPTY = {}
for i = 1, COUNT * 7 do EMPTY[i] = 0.0 end

local function lay(v)
    v.st = P.new(P.load(v.piles) or EMPTY)
    v.debt, v.stale = 0.0, true
end

-- play = { aim, grip, at }。at = 始まってからたった時間（ミリ秒）
local function replay(v, play)
    local aim = play and P.aimLoad(play.aim)
    if not aim then return end
    lay(v)
    P.start(v.st, aim, play.grip)
    v.phase, v.aim, v.blind = 'play', play.aim, nil
    v.debt = max(0, tonumber(play.at) or 0) / 1000.0
end

-- プレイが終わったあとの、サーバーの並びと中身に合わせる（計算が同じなら見た目は変わらない）
local function settle(v)
    local r = v.over
    v.over = nil
    v.piles, v.phase, v.price = r.piles, 'idle', r.price or v.price
    lay(v)
    if r.kinds then setKinds(v, r.kinds) end
    if r.done then r.done() end
end

local function onEvent(v, name)
    if name == 'win' then
        local wins = v.st.play and v.st.play.wins or v.wins
        v.outNo = (v.outNo or 0) + 1
        v.winAt = GetGameTimer()
        if wins and wins[v.outNo] then showOut(v, wins[v.outNo]) end
    end
    sfx(v, name)
end

local function run(v, dt)
    local st = v.st
    v.debt = v.debt + dt
    local steps = min(STEPS_MAX, floor(v.debt * HZ))
    v.wins = st.play.wins
    if v.playing ~= st.play then v.playing, v.outNo = st.play, 0 end
    for _ = 1, steps do
        -- アームの強さはサーバーの返事で分かる。持ち上げ始めるまでに届かなければ、そこで待つ
        if v.blind and st.play.phase == 'up' then
            v.debt = 0.0
            break
        end
        v.debt = v.debt - 1.0 / HZ
        local more = P.step(st)
        if #st.events > 0 then
            for _, name in ipairs(st.events) do onEvent(v, name) end
            st.events = {}
        end
        if not more then
            v.debt = 0.0
            break
        end
    end
end

---------------------------------------------------------------------------
-- 台の面に描く（料金・残り時間・ボタンの光）
---------------------------------------------------------------------------

-- 操作盤の斜めの面の上の四角。c = 中心、w = 幅、h = 面に沿った奥行き
local function onDeck(fr, c, x, w, h, lift)
    local uy, uz = NORMAL[3], -NORMAL[2]
    return St.cell(fr, c[1] + x - w / 2.0, c[2] - uy * h / 2.0 + NORMAL[2] * lift, c[3] - uz * h / 2.0 + NORMAL[3] * lift, w, 0.0, 0.0, 0.0, uy * h, uz * h)
end

local function deckDigits(fr, c, digits)
    local w, cells = DIGIT * 2.0 / 3.0, {}
    for i = 1, digits do cells[i] = onDeck(fr, c, (i - 0.5 - digits / 2.0) * w, w, DIGIT, 0.0015) end
    return cells
end

local function drawFace(v, now)
    if v.dist > 7.0 then return end
    St.number(v.cells.price, v.price, 90, 225, 255)
    local left = v.phase == 'move' and v.till and max(0, v.till - now) or nil
    local hurry = left and left < 10000
    St.number(v.cells.time, left and min(99, math.ceil(left / 1000.0)) or nil, 255, hurry and 70 or 190, hurry and 60 or 70)
    -- 押せるときだけ、ボタンのまわりが光る
    if v.phase == 'move' then
        St.fx(v.cells.button, 1, 255, 70, 150, floor(110 + 70 * sin(now / 130.0)))
    elseif v.phase == 'idle' then
        St.fx(v.cells.button, 1, 90, 225, 255, floor(60 + 40 * sin(now / 420.0)))
    end
end

---------------------------------------------------------------------------
-- 近くの台を動かす
---------------------------------------------------------------------------

local dropNow -- 前方宣言

-- 自分が動かしているとき
local function steer(v, dt, now)
    if now - (v.inAt or 0) > 100 then v.ix, v.iy = 0.0, 0.0 end -- ほかの画面に入力している間は止める
    local cl = v.st.claw
    P.move(cl, v.ix, v.iy, dt)
    local moving = abs(cl.tvx) + abs(cl.tvy) > 0.01
    if moving ~= v.motor then
        v.motor = moving
        SendNUIMessage({ action = 'crane:motor', on = moving })
    end
    local key = ('%.3f %.3f %.1f %.1f'):format(cl.tx, cl.ty, v.ix, v.iy)
    -- 止まったあとの位置は、少しおいてもう 1 回だけ送る（サーバーが間引いて、最後の位置が届いていないことがある）
    local waited = now - (v.sentAt or 0)
    if (key ~= v.sent and waited >= SEND_MS) or (key == v.sent and not v.again and waited >= 300) then
        v.again = key == v.sent
        v.sentAt, v.sent = now, key
        TriggerServerEvent('ta-arcade:crane:move', v.id, cl.tx, cl.ty, v.ix, v.iy)
    end
    if now >= v.till then dropNow(v) end
end

-- 周りの人が動かしているとき: 届いた位置へ、同じ速さの範囲で寄せる
local function follow(v, dt)
    local g, cl = v.goal, v.st.claw
    if not g then return P.move(cl, 0.0, 0.0, dt) end
    if GetGameTimer() - g.at < 400 then
        g.x = clamp(g.x + g.ix * P.Speed.move * dt, G.minX, G.maxX)
        g.y = clamp(g.y + g.iy * P.Speed.move * dt, G.minY, G.maxY)
    end
    v.ix, v.iy = g.ix, g.iy
    P.move(cl, clamp(g.ix + (g.x - cl.tx) * 14.0, -1.0, 1.0), clamp(g.iy + (g.y - cl.ty) * 14.0, -1.0, 1.0), dt)
end

-- 遊んでいる本人の画面では、前と横のガラスを消して中をはっきり見せる
local function openWindow(v)
    local show = not St.isSeated(v.id)
    if not v.m.window or v.window == show then return end
    v.window = show
    SetEntityVisible(v.m.window, show, false)
end

local function tick(v, dt, seen)
    openWindow(v)
    local st = v.st
    if not st then return end
    local now = GetGameTimer()
    if v.own and not St.isSeated(v.id) then
        -- 動かしている途中で台を離れた。アームを元の場所へ戻す
        v.own = nil
        if v.phase == 'move' then
            v.phase = 'idle'
            lay(v)
            st = v.st
        end
    end
    if v.phase == 'move' then
        if St.isSeated(v.id) then steer(v, dt, now) else follow(v, dt) end
    elseif st.play then
        run(v, dt)
    end
    if v.over and (not st.play or now - v.overAt > 2500) then settle(v) end
    st = v.st
    drawOuts(v, now)
    if not seen then
        v.stale = true
        return
    end

    local ahead = st.play and not v.blind and v.debt or 0.0
    for i = 1, COUNT do
        if st.awake[i] or v.moved[i] or v.stale or st.out[i] ~= v.hid[i] then
            placeCap(v, i, st.awake[i] and ahead or 0.0)
            v.moved[i] = st.awake[i]
        end
    end
    v.stale = false
    if v.phase ~= 'idle' or not v.armStill then
        drawArm(v, ahead)
        v.armStill = v.phase == 'idle'
    end
    local ix, iy = 0.0, 0.0
    if v.phase == 'move' then ix, iy = v.ix or 0.0, v.iy or 0.0 end
    v.sx, v.sy = v.sx + (ix - v.sx) * min(1.0, dt * 16.0), v.sy + (iy - v.sy) * min(1.0, dt * 16.0)
    St.turn(v.fr, v.obj.stick, -12.0 * v.sy, 12.0 * v.sx)
    drawFace(v, now)
end

St.game('crane', {
    models = { M.bridge, M.trolley, M.wire, M.hub, M.finger, M.stick },
    range = C.WatchDistance, max = C.WatchMax, around = true,
    on = function(v)
        local fr = v.fr
        local o = { bridge = St.prop(M.bridge), trolley = St.prop(M.trolley), hub = St.prop(M.hub), wire = St.prop(M.wire), wire2 = St.prop(M.wire), stick = St.prop(M.stick), finger = {} }
        for k = 1, 3 do o.finger[k] = St.prop(M.finger) end
        v.obj = o
        v.parts = { o.bridge, o.trolley, o.hub, o.wire, o.wire2, o.stick, o.finger[1], o.finger[2], o.finger[3] }
        for _, obj in ipairs(v.parts) do
            SetEntityHeading(obj, fr.h)
            SetEntityVisible(obj, false, false) -- カプセルがそろうまでは、待機中の模型を見せておく
        end
        St.put(fr, o.stick, STICK[1], STICK[2], STICK[3])
        v.caps, v.model, v.hid, v.moved, v.outs = {}, {}, {}, {}, {}
        v.phase, v.debt, v.sx, v.sy, v.price = 'idle', 0.0, 0.0, 0.0, nil
        v.cells = { price = deckDigits(fr, PRICE, 7), time = deckDigits(fr, TIME, 2), button = onDeck(fr, BUTTON, 0.0, 0.15, 0.15, 0.012) }
    end,
    off = function(v)
        v.gone = true
        for _, obj in ipairs(v.parts) do St.remove(obj) end
        for i = 1, COUNT do St.remove(v.caps[i]) end
        for _, o in ipairs(v.outs) do St.remove(o.obj) end
        showStill(v.m, true)
        if v.m.window then SetEntityVisible(v.m.window, true, false) end
    end,
    state = function(v, p)
        -- 前のプレイの動きをまだ見せている間に、次の並びが届いた（管理者が景品を変えた）。見せ終わってから入れ替える
        if v.over and p.phase == 'idle' and not p.force then
            v.over.piles, v.over.kinds, v.over.price = p.piles, p.kinds, p.price
            return
        end
        -- 自分が遊んでいる途中に届いた古い知らせで、手元の動きを巻き戻さない
        if St.isSeated(v.id) and v.piles and v.phase ~= 'idle' and not p.force then return end
        v.piles, v.price, v.over, v.aim, v.blind = p.piles, p.price, nil, nil, nil
        v.phase, v.goal, v.armStill = p.phase == 'move' and 'move' or 'idle', nil, false
        lay(v)
        if p.pos then
            v.st.claw.tx, v.st.claw.ty, v.st.claw.x, v.st.claw.y = p.pos[1] + 0.0, p.pos[2] + 0.0, p.pos[1] + 0.0, p.pos[2] + 0.0
        end
        v.till = p.left and GetGameTimer() + p.left or nil
        if p.play then replay(v, p.play) end
        setKinds(v, p.kinds)
    end,
    tick = tick,
})

---------------------------------------------------------------------------
-- 周りの人が遊んでいる台（自分が遊んでいる台の便りは、下の「遊ぶ」で受ける）
---------------------------------------------------------------------------

local function other(id)
    local v = St.get(id)
    if not v or not v.piles or St.isSeated(id) then return nil end
    return v
end

RegisterNetEvent('ta-arcade:crane:move', function(id, left)
    local v = other(id)
    if not v then return end
    if v.over then settle(v) elseif v.st.play then lay(v) end
    v.phase, v.goal, v.till = 'move', nil, GetGameTimer() + left
end)

RegisterNetEvent('ta-arcade:crane:pos', function(id, x, y, ix, iy)
    local v = other(id)
    if v and v.phase == 'move' then v.goal = { x = x, y = y, ix = ix, iy = iy, at = GetGameTimer() } end
end)

RegisterNetEvent('ta-arcade:crane:result', function(id, r)
    local v = other(id)
    if not v then return end
    v.over, v.overAt = r, GetGameTimer()
end)

RegisterNetEvent('ta-arcade:crane:stock', function(id, kinds, price)
    local v = St.get(id)
    if not v or not v.piles then return end
    if v.over then
        v.over.kinds, v.over.price = kinds, price
        return
    end
    v.price = price
    setKinds(v, kinds)
end)

---------------------------------------------------------------------------
-- 遊ぶ
---------------------------------------------------------------------------

local function mine(id)
    local s = St.current('crane')
    return s and s.id == id and s or nil
end

local function setPhase(s, phase, left)
    s.v.phase = phase == 'paying' and 'idle' or phase
    s.phase = phase
    send('phase', { phase = phase, left = left })
end

-- 払って、アームを動かし始める
local function begin(s)
    if s.phase ~= 'idle' then return end
    local v = s.v
    if not v.ready or not v.piles then
        AC.notify('台の準備をしています。少し待ってください', 'info', 2000)
        return
    end
    setPhase(s, 'paying')
    local res = lib.callback.await('ta-arcade:crane:start', false, s.id, s.info.price)
    if St.current('crane') ~= s then return end
    if res and res.info then
        St.seat(s, res.info)
        v.price = res.info.price
    end
    if not res or not res.ok then
        setPhase(s, 'idle')
        sfx(v, 'deny')
        AC.notify(res and res.reason or 'サーバーから返事がありません', 'error')
        return
    end
    v.ix, v.iy, v.sent, v.motor = 0.0, 0.0, nil, false
    v.till, v.own = GetGameTimer() + res.info.left, true
    lay(v)
    setPhase(s, 'move', res.info.left)
    sfx(v, 'start')
end

-- 手元の状態が分からなくなったとき、サーバーの今の状態に合わせ直す
local function resync(s)
    for _ = 1, 3 do
        local res = lib.callback.await('ta-arcade:crane:sync', false, s.id)
        if St.current('crane') ~= s then return end
        if res then
            res.state.force = true
            s.v.mod.state(s.v, res.state)
            setPhase(s, s.v.phase, res.state.left)
            St.seat(s, res.info)
            return
        end
        Wait(1500)
    end
    AC.notify('サーバーから返事がありません', 'error')
end

-- 今の位置で下ろす。返事を待たずに動かし始め、アームの強さは返事が来たら入れる
dropNow = function(v)
    local s = mine(v.id)
    if not s or v.phase ~= 'move' then return end
    local cl = v.st.claw
    local aim = P.aim({ x = cl.tx, y = cl.ty, sx = cl.x - cl.tx, sy = cl.y - cl.ty, vx = cl.vx, vy = cl.vy })
    local ints = P.aimSave(aim)
    replay(v, { aim = ints, grip = 1, at = 0 })
    v.blind = true
    if v.motor then
        v.motor = false
        SendNUIMessage({ action = 'crane:motor', on = false })
    end
    setPhase(s, 'play')
    sfx(v, 'press')
    CreateThread(function()
        local res = lib.callback.await('ta-arcade:crane:drop', false, s.id, ints)
        if St.current('crane') ~= s or v.phase ~= 'play' then return end
        if not res or not res.ok or not res.play then
            if res and res.reason then AC.notify(res.reason, 'error') end
            return resync(s)
        end
        local same = v.st.play ~= nil
        for i = 1, 6 do same = same and res.play.aim[i] == ints[i] end
        if same then
            v.st.play.grip = P.Grip[res.play.grip]
            v.blind = nil
        else
            replay(v, res.play) -- サーバーが位置を直していた
        end
    end)
end

-- 時間切れで、サーバーが先に下ろした（自分の台）／周りの人が下ろした
RegisterNetEvent('ta-arcade:crane:drop', function(id, play)
    local s = mine(id)
    if s then
        if s.v.phase == 'play' then return end -- もう下ろしている。続きは返事で受け取る
        replay(s.v, play)
        setPhase(s, 'play')
        return
    end
    local v = other(id)
    if v then
        if v.over then settle(v) end
        replay(v, play)
    end
end)

local function heldText(wins)
    for _, w in ipairs(wins) do
        if w.held then return true end
    end
    return false
end

-- 終わり。カプセルの動きが止まってから、中身を見せる
RegisterNetEvent('ta-arcade:crane:over', function(id, r)
    local s = mine(id)
    local v = St.get(id)
    local function tellHeld()
        if heldText(r.wins) then
            AC.notify('持ちきれなかった景品を預かりました。荷物を減らして、もう一度この台の前に立つと受け取れます', 'info', 8000)
        end
    end
    if r.left or not s then
        -- 途中で台を離れた
        for _, w in ipairs(r.wins) do
            if w.k ~= 'empty' then AC.notify(('カプセルの中身: %s'):format(w.t), 'success', 6000) end
        end
        if r.failed then AC.notify('台の調子が悪いので、料金を返しました', 'error') end
        tellHeld()
        if v then v.over, v.overAt = r, 0 end
        return
    end
    r.price = r.info.price
    r.done = function()
        if St.current('crane') ~= s then return end
        s.quiet = GetGameTimer() + 700 -- 連打で、そのまま次の料金を払わないように
        setPhase(s, 'idle')
        St.seat(s, r.info)
        send('over', { wins = r.wins, failed = r.failed })
        tellHeld()
    end
    v.over, v.overAt = r, GetGameTimer()
end)

RegisterNetEvent('ta-arcade:crane:info', function(id, info)
    local s = mine(id)
    if not s then return end
    if s.v.over then
        s.v.over.info = info -- 動きを見せ終わったところで反映する
    else
        St.seat(s, info)
    end
end)

RegisterNetEvent('ta-arcade:crane:pending', function(got, left)
    if #got > 0 then AC.notify(('預かっていた景品を受け取りました: %s'):format(table.concat(got, '、')), 'success', 8000) end
    if left > 0 then AC.notify(('預かっている景品が %d 個あります。荷物を減らして、もう一度台の前に立ってください'):format(left), 'info', 8000) end
end)

RegisterNetEvent('ta-arcade:crane:left', function(reason, yen)
    St.forceClose('crane')
    AC.notify(reason, 'info')
    if yen and yen > 0 then AC.notify(('料金 %s を返しました'):format(AC.yen(yen)), 'success') end
end)

---------------------------------------------------------------------------
-- 視点: 正面と左右の横の間を、台のまわりに沿って回り込む
---------------------------------------------------------------------------

local function cam(s, dt)
    local front, side = C.Camera.front, C.Camera.side
    s.u = s.u or 0.0
    local want = s.look or 0.0
    if s.u == want and s.camSet then return end
    s.camSet = true
    s.u = s.u + (want - s.u) * min(1.0, dt * 7.0)
    if abs(want - s.u) < 0.001 then s.u = want end
    local w, sign = abs(s.u), s.u < 0.0 and -1.0 or 1.0
    -- 真ん中からの角度と距離で補う（台の角を突き抜けない）
    local a0, a1 = atan(front.pos.y, front.pos.x), atan(side.pos.y, side.pos.x)
    local r0, r1 = (front.pos.x ^ 2 + front.pos.y ^ 2) ^ 0.5, (side.pos.x ^ 2 + side.pos.y ^ 2) ^ 0.5
    local a, r = a0 + (a1 - a0) * w, r0 + (r1 - r0) * w
    local look = front.look + (side.look - front.look) * w
    SetCamCoord(s.cam, St.world(s.v.fr, cos(a) * r * sign, sin(a) * r, front.pos.z + (side.pos.z - front.pos.z) * w))
    PointCamAtCoord(s.cam, St.world(s.v.fr, look.x * sign, look.y, look.z))
    SetCamFov(s.cam, front.fov + (side.fov - front.fov) * w)
end

local function setLook(s, look)
    s.look = clamp(look, -1.0, 1.0)
    local name = s.look < -0.5 and 'left' or s.look > 0.5 and 'right' or 'front'
    if name ~= s.view then
        s.view = name
        send('view', { view = name })
    end
end

local function lookControl(s, dt)
    local look = s.look
    if IsDisabledControlJustPressed(0, 44) then look = look < -0.5 and 0.0 or -1.0 end -- Q: 左から
    if IsDisabledControlJustPressed(0, 38) then look = look > 0.5 and 0.0 or 1.0 end   -- E: 右から
    if IsDisabledControlJustPressed(0, 0) then look = abs(look) <= 0.5 and 1.0 or look > 0.5 and -1.0 or 0.0 end -- V: 順に
    local n = GetDisabledControlNormal(0, 1)
    if IsUsingKeyboard(0) then
        look = look + n * C.LookSpeed
    elseif abs(n) > 0.15 then
        look = look + n * C.LookPadSpeed * dt
    end
    if look ~= s.look then setLook(s, look) end
end

---------------------------------------------------------------------------
-- 操作
---------------------------------------------------------------------------

local function axis(control, minus, plus)
    local n = GetDisabledControlNormal(0, control)
    if abs(n) < 0.2 then n = 0.0 end
    if IsDisabledControlPressed(0, minus) then n = -1.0 end
    if IsDisabledControlPressed(0, plus) then n = 1.0 end
    return clamp(n, -1.0, 1.0)
end

local function control(s, dt, now)
    local v = s.v
    lookControl(s, dt)
    if s.phase == 'move' then
        v.ix, v.iy, v.inAt = axis(30, 174, 175), -axis(31, 172, 173), now
    end
    if IsDisabledControlJustPressed(0, 22) or IsDisabledControlJustPressed(0, 191) then
        if s.phase == 'move' then
            dropNow(v)
        elseif s.phase == 'idle' and now > (s.quiet or 0) then
            CreateThread(function() begin(s) end)
        end
    end
end

local seat = {
    game = 'crane', conf = C, unit = '料金', paid = '料金 %s を返しました', control = control, cam = cam,
    open = function(s, info)
        s.phase, s.look, s.view = 'idle', 0.0, 'front'
        s.v.price = info.price
        return { moveTime = C.MoveTime }
    end,
    stay = function(s)
        if s.phase == 'play' then return 'アームが止まってからやめられます' end
        if s.phase == 'paying' then return '少し待ってください' end
        return nil
    end,
}

St.registerNui('crane')

AC.registerGame('crane', {
    lampLight = C.LampLight,
    targetOptions = function(id)
        return {
            {
                name = 'ta_arcade_crane_play', icon = 'fa-solid fa-gift', label = 'クレーンゲームで遊ぶ', distance = 2.0,
                canInteract = function() return not AC.busy and AC.machines[id] ~= nil and not AC.machines[id].busy end,
                onSelect = function() St.play(id, seat) end,
            },
            {
                name = 'ta_arcade_crane_data', icon = 'fa-solid fa-chart-column', label = '景品とデータを見る', distance = 2.5,
                canInteract = function() return not AC.busy end,
                onSelect = function() St.showData('crane', id) end,
            },
        }
    end,
    -- 台のガラスと、遠くから見る台のための、動かないアームとカプセルの山を置いておく
    onSpawn = function(m)
        setHeap(m)
        for _, key in ipairs(FIXED) do
            if not lib.requestModel(M[key], 10000) then return end
            if m.obj and not m[key] then
                m[key] = St.prop(M[key])
                SetEntityHeading(m[key], m.heading)
                SetEntityCoordsNoOffset(m[key], m.coords.x, m.coords.y, m.coords.z, false, false, false)
                local v = St.get(m.id)
                if key == 'still' and v and v.ready then SetEntityVisible(m.still, false, false) end
            end
            SetModelAsNoLongerNeeded(M[key])
        end
    end,
    onLook = setHeap,
    onDespawn = function(m)
        St.drop(m.id)
        St.remove(m.heap)
        m.heap, m.heapNo = nil, nil
        for _, key in ipairs(FIXED) do
            St.remove(m[key])
            m[key] = nil
        end
    end,
    forceClose = function() St.forceClose('crane') end,
})
