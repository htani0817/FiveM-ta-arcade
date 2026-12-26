-- ta-arcade のコインプッシャー クライアント: 盤面のコインと押し板をゲームの世界に出して動かす、カメラ、操作
-- コインの動きは、サーバーと同じ計算（shared/pusher_field.lua）を少し遅れて追いかける。枚数とお金はサーバーが決める
-- 盤面を 1 枚ずつ出すのは、いちばん近い 1 台だけ（周りで見ている人にも同じ動きが見える）。ほかの台は「コインの山」の模型を出す
local AC = ArcadeClient
local C = Config.Pusher
local F = PusherField
local G, P = F.Geo, F.Pegs

local COIN, PLATE, PILE = `ta_pusher_coin`, `ta_pusher_plate`, `ta_pusher_pile`

local LAG = 4.0            -- サーバーの盤面より、これだけ遅れて動かす（きざみ。通信の揺れを吸う）
local AHEAD = 10           -- 便りが途切れても、最後に聞いた時刻からここまでは進める
local MAX_NEW = 40         -- 1 フレームに作るコインの数（一度に作ると画面が引っかかる）
local REST_Y = G.back - G.pushMax -- 押し板がいちばん出たときの、模型での y
local WALL_Y = 0.012       -- 釘の間を落ちるコインの、奥の壁からの距離

local board = nil          -- いま 1 枚ずつ出している台
local seated = nil         -- 遊んでいる台 { id, aim, auto, ... }
local play, showData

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

local function freeCoin(b, o)
    -- 消したコインは次のコインに使い回す
    SetEntityVisible(o.obj, false, false)
    b.spare[#b.spare + 1] = o.obj
end

local function takeCoin(b)
    local obj = table.remove(b.spare)
    if obj then
        SetEntityVisible(obj, true, false)
        return obj
    end
    return makeProp(COIN)
end

local function closeBoard()
    local b = board
    if not b then return end
    board = nil
    for _, o in pairs(b.objs) do removeProp(o.obj) end
    for _, f in ipairs(b.falls) do removeProp(f.obj) end
    for _, obj in ipairs(b.spare) do removeProp(obj) end
    removeProp(b.nextCoin)
    SetModelAsNoLongerNeeded(COIN)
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
    board = { id = id, m = m, fr = frameOf(m), objs = {}, falls = {}, spare = {}, views = {}, seats = {}, askedAt = 0, view = nil, st = nil }
    askField(id)
end

-- 盤面をまるごと受け取った
RegisterNetEvent('ta-arcade:pusher:full', function(id, packed, view, running)
    local b = board
    if not b or b.id ~= id then return end
    local st = F.unpack(packed)
    b.st, b.view, b.views = st, view, {}
    b.play = st.t + 0.0
    b.serverT, b.heardAt = st.t, GetGameTimer()
    b.stopT = not running and st.t or nil
    b.hash = nil
    b.broken = false
    -- 残っていないコインを片付ける（同じ番号のコインはそのまま使う）
    local keep = {}
    for _, c in ipairs(st.coins) do keep[c.id] = true end
    for _, a in ipairs(st.air) do keep[a.id] = true end
    for cid, o in pairs(b.objs) do
        if not keep[cid] then
            freeCoin(b, o)
            b.objs[cid] = nil
        end
    end
    b.fill = true
    if seated and seated.id == id then SendNUIMessage({ action = 'pusher:view', view = view }) end
end)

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
            F.drop(b.st, at, x, y, nums)
        end
    end
    if p.h then b.hash = { t = p.t, h = p.h } end
    if p.v then b.views[#b.views + 1] = { t = p.t, v = p.v } end
end)

-- コインの見た目の位置を決める
local function mix(a, b, u) return a + (b - a) * u end

-- 空中のコイン。戻り値: 模型の x, y, z と傾き（度。90 で縦、0 で平ら）。まだ出ていなければ nil
local function airPose(a, now)
    if not a.look then
        local _, _, gate, pts = F.place(a.view)
        a.look, a.gate = pts or false, gate
    end
    local land = G.top + G.T * 0.5
    if not a.look then
        -- 当たりのコイン: 数字の箱の下の口から落ちる
        local e = now - (a.at - F.BONUS_STEPS)
        if e < 0 then return nil end
        local u = math.min(1.0, e / F.BONUS_STEPS)
        return a.x, G.back - mix(0.075, a.y, u), mix(1.358, land, u * u), 70.0 * (1.0 - u) * (a.id % 2 == 0 and 1.0 or -1.0)
    end
    local e = now - (a.at - F.pegSteps())
    if e < 0 then return nil end
    local rows = P.rows + 1
    local k = math.floor(e / F.ROW_STEPS)
    if k < rows then
        -- 釘の間。当たるたびに少し跳ねる
        local p0, p1 = a.look[k + 1], a.look[k + 2]
        local u = e / F.ROW_STEPS - k
        local hop = k > 0 and 0.007 * 4.0 * u * (1.0 - u) or 0.0
        if k ~= a.row then
            a.row = k
            if k > 0 then sfx('peg') end
        end
        return mix(p0[1], p1[1], u), G.back - WALL_Y, G.top + mix(p0[2], p1[2], u ^ 1.5) + hop, 90.0
    end
    -- 押し板へ落ちて、寝る
    if a.gate and not a.rang then
        a.rang = true
        sfx('gate')
    end
    local u = math.min(1.0, (e - rows * F.ROW_STEPS) / F.FALL_STEPS)
    return a.x, G.back - mix(WALL_Y, a.y, u), mix(G.top + P.exit, land, u * u), 90.0 * (1.0 - u)
end

local function moveCoin(b, o, x, y, z, tilt)
    if tilt ~= o.tilt then
        o.tilt = tilt
        SetEntityRotation(o.obj, tilt, 0.0, b.m.heading + (tilt == 0.0 and o.yaw or 0.0), 2, false)
    end
    local dx, dy, dz = x - o.x, y - o.y, z - o.z
    if dx > 5e-5 or dx < -5e-5 or dy > 5e-5 or dy < -5e-5 or dz > 5e-5 or dz < -5e-5 then
        o.x, o.y, o.z = x, y, z
        put(b.fr, o.obj, x, y, z)
    end
end

local function newCoin(b, id)
    -- 平らに置いたときの向きは、コインごとに変える（同じ向きに揃うと作り物に見える）
    local o = { obj = takeCoin(b), x = 99.0, y = 0.0, z = 0.0, tilt = nil, yaw = (id * 47 % 360) + 0.0 }
    b.objs[id] = o
    return o
end

-- 1 きざみ進める。落ちたコインには、落ちる動きを付ける
local function stepBoard(b)
    local out = {}
    local air = #b.st.air
    F.step(b.st, out)
    if #b.st.air < air then sfx('land') end
    for _, c in ipairs(out) do
        local o = b.objs[c.id]
        if o then
            b.objs[c.id] = nil
            b.falls[#b.falls + 1] = {
                obj = o.obj, x = c.x, y = G.back - c.y, z = G.bed + G.T * (c.l + 0.5), e = 0.0,
                vx = c.front and 0.0 or (c.x > 0 and 0.12 or -0.12), vy = c.front and -0.16 or 0.0, front = c.front, yaw = o.yaw,
            }
        end
        sfx(c.front and 'front' or 'side')
    end
    if b.hash and b.hash.t <= b.st.t then
        if b.hash.t == b.st.t and b.hash.h ~= F.hash(b.st) then resync(b) end
        b.hash = nil
    end
end

local function drawFalls(b, dt)
    for i = #b.falls, 1, -1 do
        local f = b.falls[i]
        f.e = f.e + dt
        local e = f.e
        if e > 0.42 then
            table.remove(b.falls, i)
            freeCoin(b, f)
        else
            put(b.fr, f.obj, f.x + f.vx * e, f.y + f.vy * e, f.z - 4.9 * e * e)
            if f.front then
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
        local v = table.remove(b.views, 1).v
        if v.spin and (not b.view.spin or b.view.spin.from ~= v.spin.from) then b.reels = 0 end
        b.view = v
        if seated and seated.id == b.id then SendNUIMessage({ action = 'pusher:view', view = v }) end
    end
    while b.seats[1] and b.seats[1].t <= b.play + 0.5 do
        SendNUIMessage({ action = 'pusher:seat', info = table.remove(b.seats, 1) })
    end

    drawFalls(b, dt)
    if not (smooth or stepped or b.fill or b.settling) then return end

    local u = smooth and math.max(0.0, math.min(1.0, b.play - (st.t - 1))) or 1.0
    local t0 = math.max(0, st.t - 1)
    local push = mix(F.pusherAt(t0), F.pusherAt(st.t), u)
    if push ~= b.push then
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
                local dz = z - o.z
                if dz > 1e-4 or dz < -1e-4 then
                    z = o.z + dz * soft
                    b.settling = true
                end
            end
            moveCoin(b, o, mix(x0, c.x, u), G.back - mix(y0, c.y, u), z, 0.0)
        end
    end
    for i = 1, #st.air do
        local a = st.air[i]
        local x, y, z, tilt = airPose(a, b.play)
        if x then moveCoin(b, b.objs[a.id] or newCoin(b, a.id), x, y, z, tilt) end
    end
    -- 全部並んだら、模型の山と入れ替える
    if b.fill and fresh < MAX_NEW then
        b.fill = false
        SetEntityVisible(b.m.pile, false, false)
    end
end

---------------------------------------------------------------------------
-- 数字の表示（台の中の 3 桁と、ジャックポットの枚数）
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

-- 台の正面から見て (x, z) を中心に、幅 w・高さ h の桁を描く
local FACE_Y = 0.2360
local function drawDigit(fr, n, x, z, w, h, r, g, b, a)
    local u0, u1 = n / CELLS, (n + 1) / CELLS
    local lx, ly = toWorld(fr, x - w * 0.5, FACE_Y, 0.0)
    local rx, ry = toWorld(fr, x + w * 0.5, FACE_Y, 0.0)
    local zt, zb = fr.z + z + h * 0.5, fr.z + z - h * 0.5
    drawPoly(lx, ly, zt, lx, ly, zb, rx, ry, zt, r, g, b, a, TXD, LED, u0, 0.0, 1.0, u0, 1.0, 1.0, u1, 0.0, 1.0)
    drawPoly(rx, ry, zt, lx, ly, zb, rx, ry, zb, r, g, b, a, TXD, LED, u1, 0.0, 1.0, u0, 1.0, 1.0, u1, 1.0, 1.0)
end

local STOPS = { 0.42, 0.66, 0.95 } -- 変動のうち、1〜3 桁目が止まる所

local function drawDisplay(b)
    local v = b.view
    if not v then return end
    local fr = b.fr
    local sp = v.spin
    local d = sp and sp.d or v.last or { 7, 7, 7 }
    local ticks = math.floor(b.play)
    local u = sp and (b.play - sp.from) / (sp.till - sp.from) or 1.0
    local reach = sp and d[1] == d[2] and u >= STOPS[2] and u < STOPS[3]
    local win = (sp and sp.kind and u >= STOPS[3]) or v.queue > 0
    local stopped = 0
    for i = 1, 3 do
        local x = (i - 2) * 0.118
        local n = d[i]
        if sp and u < STOPS[i] then
            n = (ticks // 2 * 3 + i * 4) % 10
        else
            stopped = stopped + 1
        end
        drawDigit(fr, 8, x, 1.430, 0.0587, 0.088, 255, 40, 24, 26)
        if not (win and ticks // 5 % 2 == 1) then
            if reach and i < 3 then drawDigit(fr, n, x, 1.430, 0.0587, 0.088, 255, 176, 40, 255)
            else drawDigit(fr, n, x, 1.430, 0.0587, 0.088, 255, 48, 28, 255) end
        end
    end
    if sp and stopped > (b.reels or 0) then
        b.reels = stopped
        sfx(stopped == 2 and d[1] == d[2] and 'reach' or 'reel')
        if stopped == 3 and sp.kind then sfx('win', sp.kind) end
    end
    local pool = v.pool or 0
    for i = 1, 3 do
        local n = pool // (10 ^ (3 - i)) % 10
        drawDigit(fr, 8, 0.040 + (i - 1) * 0.026, 1.512, 0.0173, 0.026, 255, 150, 30, 26)
        if pool >= 10 ^ (3 - i) then
            drawDigit(fr, math.floor(n), 0.040 + (i - 1) * 0.026, 1.512, 0.0173, 0.026, 255, 170, 48, 255)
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
                if lib.requestModel(COIN, 10000) then openBoard(best) end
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
            updateBoard(b, dt, seated ~= nil and seated.id == b.id)
            drawDisplay(b)
            Wait(0)
        else
            last = GetGameTimer()
            Wait(100)
        end
    end
end)

---------------------------------------------------------------------------
-- 遊ぶ
---------------------------------------------------------------------------

local function camPoint(m, v)
    local p = GetOffsetFromEntityInWorldCoords(m.obj, v.x, v.y, v.z)
    return p
end

local function aimCam(s, dt)
    -- 寄りと引きの間をなめらかに動かす。投入口の位置に合わせて、少しだけ横を向く
    local want = s.wide and 1.0 or 0.0
    s.zoom = s.zoom + (want - s.zoom) * math.min(1.0, dt * 6.0)
    s.camAim = s.camAim + (s.aim - s.camAim) * math.min(1.0, dt * 5.0)
    local n, w = C.Camera.near, C.Camera.wide
    local m = AC.machines[s.id]
    if not m or not m.obj then return end
    local side = vec3(s.camAim * 0.25, 0.0, 0.0)
    local p = camPoint(m, n.pos + (w.pos - n.pos) * s.zoom + side)
    local l = camPoint(m, n.look + (w.look - n.look) * s.zoom + side)
    SetCamCoord(s.cam, p.x, p.y, p.z)
    PointCamAtCoord(s.cam, l.x, l.y, l.z)
    SetCamFov(s.cam, n.fov + (w.fov - n.fov) * s.zoom)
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
        FreezeEntityPosition(ped, false)
        ClearPedTasks(ped)
        if board and board.nextCoin then
            removeProp(board.nextCoin)
            board.nextCoin = nil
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
        AC.notify(info.stop, 'error')
        SendNUIMessage({ action = 'pusher:auto', on = false })
    end
    if info.inserted then sfx('insert') end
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
    s.balls = info.balls
end)

local function control(s, dt)
    DisableAllControlActions(0)
    EnableControlAction(0, 245, true) -- チャット
    EnableControlAction(0, 249, true) -- 声
    if s.panel then return end
    local move = 0.0
    if IsDisabledControlPressed(0, 34) then move = move - 1.0 end
    if IsDisabledControlPressed(0, 35) then move = move + 1.0 end
    if move ~= 0.0 then
        s.aim = math.max(-F.AimMax, math.min(F.AimMax, s.aim + move * dt * 0.20))
    end
    local press = IsDisabledControlPressed(0, 38) or IsDisabledControlPressed(0, 22) or IsDisabledControlPressed(0, 24)
    if not press then s.held = false end
    if IsDisabledControlJustPressed(0, 45) then
        s.auto = not s.auto
        SendNUIMessage({ action = 'pusher:auto', on = s.auto })
    end
    if IsDisabledControlJustPressed(0, 0) then s.wide = not s.wide end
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
        TriggerServerEvent('ta-arcade:pusher:drop', math.floor(s.aim * 10000 + 0.5))
    end
end

-- 次に入れるコインを、投入口に見せる
local function drawNext(s)
    local b = board
    if not b or b.id ~= s.id then return end
    if not b.nextCoin then
        b.nextCoin = makeProp(COIN)
        SetEntityRotation(b.nextCoin, 90.0, 0.0, b.m.heading, 2, false)
    end
    put(b.fr, b.nextCoin, s.aim, G.back - WALL_Y, G.top + P.top + 0.03)
end

play = function(id)
    local m = AC.machines[id]
    if not m or not m.obj or AC.busy then return end
    AC.busy = true
    -- 隣の台の盤面を出していたら、先にこの台へ切り替える（席に着くと盤面が届く）
    if (not board or board.id ~= id) and lib.requestModel(COIN, 10000) then openBoard(id) end
    local res = lib.callback.await('ta-arcade:pusher:sit', false, id)
    if not res or not res.ok then
        AC.busy = false
        AC.notify(res and res.reason or '始められませんでした', 'error')
        return
    end
    local s = {
        id = id, aim = 0.0, camAim = 0.0, auto = false, held = true, wide = false, zoom = 1.0, balls = res.info.balls,
        nextDrop = GetGameTimer() + 500, admin = res.info.admin ~= nil, panel = false,
    }
    local ped = cache.ped
    local o = C.StandOffset
    local p = GetOffsetFromEntityInWorldCoords(m.obj, o.x, o.y, o.z)
    SetEntityCoords(ped, p.x, p.y, p.z, false, false, false, false)
    SetEntityHeading(ped, m.heading)
    FreezeEntityPosition(ped, true)
    TaskStandStill(ped, -1)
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
            drawNext(s)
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
        FreezeEntityPosition(cache.ped, false)
        ClearPedTasks(cache.ped)
    end
    closeBoard()
end)
