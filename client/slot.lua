-- ta-arcade のスロット（クライアント）: リール・レバー・ボタン・数字を、ゲームの中の台で動かす
-- 止まる位置は shared/slot_engine.lua で先に計算して止め、サーバーが同じ計算で答え合わせをする
local AC = ArcadeClient
local St = AC.stage
local E = SlotEngine
local C = Config.Slot

-- 部品の位置（blender/build_slot.py の layout と同じ。変えるときは両方）
local REEL = { -0.127, 0.0, 0.127 }
local REEL_Y, REEL_Z = -0.035, 1.200
local LEVER = { -0.225, -0.3585, 0.895 }
local BUTTON_Y, BUTTON_Z = -0.3626, 0.8922
local NY, NZ = -0.5547, 0.8321 -- 操作盤の面の向き
local FACE = -0.2585           -- 数字と光を描く面（盤面の少し手前）
local ROW = { 0.0591, 0.0, -0.0591 } -- 上段・中段・下段の高さ（リールの中心から）
local STEP = 360.0 / E.Size

local SPEED = 28.0    -- コマ / 秒（約 80 回転 / 分）
local ACCEL = 260     -- 回り始めて定速になるまで（ミリ秒）
local COUNT_MS = 45   -- 払い出しを 1 枚数える時間
local REST = { 17, 3, 3 } -- 遠くの台（動かないモデル）と同じ出目

local M = {
    reel = { `ta_slot_reel_l`, `ta_slot_reel_c`, `ta_slot_reel_r` },
    lever = `ta_slot_lever`, btn = `ta_slot_btn`, lamp = `ta_slot_lamp`, still = `ta_slot_still`,
}

local function sfx(v, name, x)
    if St.isSeated(v.id) then SendNUIMessage({ action = 'slot:sfx', name = name, v = x }) end
end

---------------------------------------------------------------------------
-- リール。位置 x は実数で、増えると図柄は下へ流れる。x = p で 下段 p・中段 p+1・上段 p+2
---------------------------------------------------------------------------

local function setReel(r, p)
    r.x, r.state, r.bounce, r.dirty = p + 0.0, 'stop', 0.0, true
end

local function spin(v, now)
    v.hits, v.pay, v.result, v.count = nil, 0, nil, nil
    for i = 1, 3 do
        local r = v.reels[i]
        r.x = r.x % E.Size
        r.state, r.t0 = 'spin', now
        v.pressAt[i] = nil
    end
end

-- press（滑り 0 で止まるコマ）から stop まで送って止める
local function stopAt(r, press, stop)
    r.target = press + (stop - press) % E.Size
    r.state = 'stopping'
end

local function stepReel(v, r, now, dt)
    if r.state == 'stop' then
        if r.bounce > 0.0 then
            r.bounce = math.max(0.0, r.bounce - dt / 0.09)
            r.dirty = true
        end
        return
    end
    r.x = r.x + SPEED * math.min(1.0, (now - r.t0) / ACCEL) * dt
    r.dirty = true
    if r.state == 'stopping' and r.x >= r.target then
        r.x, r.state, r.bounce = r.target % E.Size, 'stop', 1.0
        sfx(v, 'stop')
    end
end

---------------------------------------------------------------------------
-- 1 ゲームの結果を台に出す（遊んでいる人も、見ている人も同じ）
---------------------------------------------------------------------------

local finish -- 前方宣言

local function settle(v, res, now)
    v.result = nil
    for i = 1, 3 do
        if res.stops[i] ~= math.floor(v.reels[i].x + 0.5) % E.Size then setReel(v.reels[i], res.stops[i]) end
    end
    if res.got then
        v.hits, v.hitAt = {}, now
        for _, h in ipairs(E.evaluate(res.stops)) do
            if h.combo == res.got then v.hits[#v.hits + 1] = { line = E.Lines[h.line], one = h.combo == 'cherry' } end
        end
    end
    v.won = res.won
    v.count = { left = res.pay, at = now, res = res }
end

local function countPay(v, now)
    local c = v.count
    while c.left > 0 and now >= c.at do
        c.left, c.at = c.left - 1, c.at + COUNT_MS
        v.pay = v.pay + 1
        v.credit = math.min(C.MaxCredit, v.credit + 1)
        sfx(v, 'medal')
    end
    if c.left == 0 then
        v.count = nil
        v.credit = c.res.credit
        if St.isSeated(v.id) then finish(c.res) end
    end
end

---------------------------------------------------------------------------
-- 台の部品
---------------------------------------------------------------------------

local function on(v)
    local fr = v.fr
    v.reels, v.btn, v.pressAt, v.glow, v.marks = {}, {}, {}, {}, {}
    for i = 1, 3 do
        local obj = St.prop(M.reel[i])
        St.put(fr, obj, REEL[i], REEL_Y, REEL_Z)
        v.reels[i] = { obj = obj }
        setReel(v.reels[i], REST[i])
        local b = St.prop(M.btn)
        SetEntityHeading(b, fr.h)
        St.put(fr, b, REEL[i], BUTTON_Y, BUTTON_Z)
        v.btn[i] = b
        -- ボタンの上の丸い光（面に沿わせる）
        local r = 0.0215
        v.glow[i] = St.cell(fr, REEL[i] - r, BUTTON_Y + NY * 0.0136 - NZ * r, BUTTON_Z + NZ * 0.0136 + NY * r, 2 * r, 0.0, 0.0, 0.0, NZ * 2 * r, -NY * 2 * r)
        v.marks[i] = {}
        for row = 1, 3 do v.marks[i][row] = St.cell(fr, REEL[i] - 0.060, FACE, REEL_Z + ROW[row] - 0.031, 0.120, 0.0, 0.0, 0.0, 0.0, 0.062) end
    end
    v.lever = St.prop(M.lever)
    SetEntityHeading(v.lever, fr.h)
    St.put(fr, v.lever, LEVER[1], LEVER[2], LEVER[3])
    v.led = { credit = St.led(fr, -0.102, FACE, 1.011, 2, 0.034), won = St.led(fr, 0.005, FACE, 1.011, 4, 0.034), pay = St.led(fr, 0.122, FACE, 1.011, 2, 0.034) }
    v.lamp = St.prop(M.lamp)
    SetEntityHeading(v.lamp, fr.h)
    St.put(fr, v.lamp, 0.0, 0.0, 0.0)
    SetEntityVisible(v.lamp, false, false)
    v.credit, v.won, v.pay = 0, 0, 0
    if v.m.still then SetEntityVisible(v.m.still, false, false) end
end

local function off(v)
    for i = 1, 3 do
        St.remove(v.reels[i].obj)
        St.remove(v.btn[i])
    end
    St.remove(v.lever)
    St.remove(v.lamp)
    if v.m.still and DoesEntityExist(v.m.still) then SetEntityVisible(v.m.still, true, false) end
end

-- 途中から見た人・部品を出し直したとき
local function state(v, p)
    v.credit, v.won, v.pay = p.credit, p.won, p.pay
    if St.isSeated(v.id) then return end -- 自分が回しているリールはそのまま
    v.result, v.count, v.hits = nil, nil, nil
    for i = 1, 3 do
        local r = v.reels[i]
        setReel(r, p.pos[i])
        if p.run and not p.stopped[i] then r.state, r.t0 = 'spin', GetGameTimer() - ACCEL end
    end
end

-- 同じ役の線を台の面に引く（左右のリールの中心を越えて、窓の端まで）
local function lineCell(fr, line)
    local z0, z1 = REEL_Z + ROW[line[1]], REEL_Z + ROW[line[3]]
    local k = (z1 - z0) / 0.254
    local h = 0.011
    return St.cell(fr, -0.186, FACE - 0.0004, z0 - k * 0.059 - h / 2.0, 0.372, 0.0, k * 0.372, 0.0, 0.0, h)
end

local function draw(v, now)
    local n = v.led
    St.number(n.credit, v.credit, 255, 64, 44)
    St.number(n.won, v.won > 0 and v.won or nil, 255, 64, 44)
    St.number(n.pay, v.pay > 0 and v.pay or nil, 255, 64, 44)
    for i = 1, 3 do
        local r = v.reels[i]
        if r.state == 'spin' and now - r.t0 >= ACCEL then
            St.fx(v.glow[i], 1, 70, 170, 255, 235) -- 押せる
        elseif r.state ~= 'spin' and v.pressAt[i] and now - v.pressAt[i] < 350 then
            St.fx(v.glow[i], 1, 255, 120, 90, 220) -- 押した
        end
    end
    if v.hits and (now - v.hitAt) % 520 < 340 then
        for _, h in ipairs(v.hits) do
            if h.one then
                St.fx(v.marks[1][h.line[1]], 3, 255, 196, 70, 240)
            else
                h.cell = h.cell or lineCell(v.fr, h.line)
                St.fx(h.cell, 2, 255, 196, 70, 230)
                for i = 1, 3 do St.fx(v.marks[i][h.line[i]], 3, 255, 196, 70, 240) end
            end
        end
    end
end

local function tick(v, dt, seen)
    local now = GetGameTimer()
    local moving = false
    for i = 1, 3 do
        local r = v.reels[i]
        stepReel(v, r, now, dt)
        if r.state ~= 'stop' then moving = true end
        if r.dirty and seen then
            r.dirty = false
            -- 止まった瞬間に少し行き過ぎて戻る
            St.turn(v.fr, r.obj, (r.x + 1.0 + math.sin(r.bounce * math.pi) * 0.05) * STEP)
        end
        -- ボタンの沈み
        local down = v.pressAt[i] ~= nil and now - v.pressAt[i] < 130
        if down ~= (v.btn[i + 3] == true) then
            v.btn[i + 3] = down
            local d = down and -0.004 or 0.0
            St.put(v.fr, v.btn[i], REEL[i], BUTTON_Y + NY * d, BUTTON_Z + NZ * d)
        end
    end
    if v.leverAt then
        local t = (now - v.leverAt) / 1000.0
        local k = t < 0.06 and t / 0.06 or math.max(0.0, 1.0 - (t - 0.06) / 0.20)
        St.turn(v.fr, v.lever, 15.0 * k)
        if t > 0.26 then v.leverAt = nil end
    end
    if not moving then
        if v.result then settle(v, v.result, now) end
        if v.count then countPay(v, now) end
        -- 告知ランプ（リールが止まってから。先に光るときは回り始めの前に届いている）
    end
    local lit = v.m.lamp == true
    if lit ~= (v.lit == true) and (not lit or not moving or v.reels[1].state == 'spin') then
        v.lit, v.litAt = lit, lit and now or nil
        SetEntityVisible(v.lamp, lit, false)
        if lit then sfx(v, 'lamp') end
    elseif v.litAt then
        -- 点いた直後の 1 秒は点滅
        local t = now - v.litAt
        if t > 1080 then v.litAt = nil end
        SetEntityVisible(v.lamp, t > 1080 or t % 180 < 110, false)
    end
    if seen and v.dist < 7.0 then draw(v, now) end
end

St.game('slot', {
    models = { M.reel[1], M.reel[2], M.reel[3], M.lever, M.btn, M.lamp },
    range = C.WatchDistance, max = 6,
    on = on, off = off, state = state, tick = tick,
})

---------------------------------------------------------------------------
-- 周りの人が遊んでいる台
---------------------------------------------------------------------------

local function other(id)
    local v = St.get(id)
    if not v or St.isSeated(id) then return nil end
    return v
end

RegisterNetEvent('ta-arcade:slot:spin', function(id, credit, won)
    local v = other(id)
    if not v then return end
    local now = GetGameTimer()
    if v.result then settle(v, v.result, now) end
    spin(v, now)
    v.credit, v.won, v.leverAt = credit, won, now
end)

RegisterNetEvent('ta-arcade:slot:press', function(id, reel, stop)
    local v = other(id)
    local r = v and v.reels[reel]
    if not r then return end
    if r.state == 'stop' then r.state, r.t0 = 'spin', GetGameTimer() - ACCEL end
    -- 通信の揺れで行き過ぎていたら、回っている間に少し送って合わせる（もう 1 周待たせない）
    local d = (stop - r.x) % E.Size
    if d > 8.0 then r.x = r.x + d - 5.0 end
    stopAt(r, math.ceil(r.x), stop)
    v.pressAt[reel] = GetGameTimer()
end)

RegisterNetEvent('ta-arcade:slot:result', function(id, res)
    local v = other(id)
    if not v then return end
    v.result = res
    for i = 1, 3 do
        local r = v.reels[i]
        if r.state == 'spin' then stopAt(r, math.ceil(r.x), res.stops[i]) end
    end
end)

---------------------------------------------------------------------------
-- 遊ぶ
---------------------------------------------------------------------------

local function pull(s)
    if s.phase ~= 'idle' then return end
    s.phase = 'lever'
    local v = s.v
    if not s.info.replay then sfx(v, 'bet') end
    sfx(v, 'lever')
    v.leverAt, v.hits = GetGameTimer(), nil
    -- 前のゲームから GameWait たっていなければ、待ってから回す
    local wait = C.GameWait - (GetGameTimer() - s.lastStart)
    if wait > 0 then
        SendNUIMessage({ action = 'slot:wait', on = true })
        Wait(wait)
    end
    local res
    for _ = 1, 2 do
        if St.current('slot') ~= s then return end
        res = lib.callback.await('ta-arcade:slot:lever', false, s.id)
        if not res or res.reason ~= 'wait' then break end
        Wait(math.min(1500, res.wait + 30))
    end
    if St.current('slot') ~= s then return end
    SendNUIMessage({ action = 'slot:wait', on = false })
    if not res or not res.ok then
        s.phase = 'idle'
        sfx(v, 'deny')
        AC.notify(res and (res.reason == 'wait' and '少し待ってください' or res.reason) or 'サーバーから返事がありません', 'error')
        return
    end
    local now = GetGameTimer()
    s.want, s.stops, s.stopped, s.presses, s.lastStart = res.want, res.stops, {}, {}, now
    v.credit, v.won = res.info.credit, res.won
    spin(v, now)
    s.phase = 'spin'
    St.seat(s, res.info)
end

local function press(s, i, now)
    local v = s.v
    local r = v.reels[i]
    if s.phase ~= 'spin' or r.state ~= 'spin' or now - r.t0 < ACCEL then return end
    local at = math.ceil(r.x) + 1
    local p = at % E.Size
    local stop = s.stops and s.stops[i] or E.decide(s.want, s.stopped, i, p)
    s.stopped[i] = stop
    s.presses[#s.presses + 1] = { reel = i, press = p }
    stopAt(r, at, stop)
    v.pressAt[i] = now
    if #s.presses < 3 then
        TriggerServerEvent('ta-arcade:slot:press', s.id, i, p)
        return
    end
    s.phase = 'result'
    CreateThread(function()
        local res = lib.callback.await('ta-arcade:slot:stop', false, s.id, s.presses)
        if St.current('slot') ~= s then return end
        if not res or not res.ok then
            s.phase = 'idle'
            AC.notify(res and res.reason or '結果を受け取れませんでした', 'error')
            return
        end
        v.result = res -- リールが止まってから数える
    end)
end

-- 払い出しを数え終えた
finish = function(res)
    local s = St.current('slot')
    if not s or s.phase ~= 'result' then return end
    local before = s.info.mode
    s.phase = 'idle'
    St.seat(s, res.info)
    if res.got == 'replay' then sfx(s.v, 'replay') end
    if res.started then
        sfx(s.v, 'bonus', res.started)
    elseif before ~= 'normal' and res.info.mode == 'normal' then
        sfx(s.v, 'bonusEnd', res.won)
    end
    if res.cashOut and res.cashOut > 0 then
        AC.notify(('クレジットがいっぱいなので %s を現金で受け取りました'):format(AC.yen(res.cashOut)), 'success', 3000)
    end
end

-- レバー: スペース・Enter・↑・E、停止: ←↓→ または 1・2・3
local LEVER_KEYS = { 22, 191, 172, 38 }
local STOP_KEYS = { { 174, 157 }, { 173, 158 }, { 175, 160 } }

local function pressed(keys)
    for i = 1, #keys do
        if IsDisabledControlJustPressed(0, keys[i]) then return true end
    end
    return false
end

local function control(s, _, now)
    for i = 1, 3 do
        if pressed(STOP_KEYS[i]) then press(s, i, now) end
    end
    if s.phase == 'idle' and pressed(LEVER_KEYS) then CreateThread(function() pull(s) end) end
end

local seat = {
    game = 'slot', conf = C, unit = 'クレジット', control = control,
    open = function(s, info)
        s.phase, s.lastStart = 'idle', -100000
        s.v.credit, s.v.pay = info.credit, 0
        s.v.hits, s.v.count, s.v.result = nil, nil, nil
        return { price = C.MedalPrice, bet = C.Bet }
    end,
    stay = function(s)
        return s.phase ~= 'idle' and 'リールが止まってから精算できます' or nil
    end,
}

St.registerNui('slot')

AC.registerGame('slot', {
    lampLight = C.LampLight,
    targetOptions = function(id)
        return {
            {
                name = 'ta_arcade_slot_play', icon = 'fa-solid fa-coins', label = 'スロットを打つ', distance = 2.0,
                canInteract = function() return not AC.busy and AC.machines[id] ~= nil and not AC.machines[id].busy end,
                onSelect = function() St.play(id, seat) end,
            },
            {
                name = 'ta_arcade_slot_data', icon = 'fa-solid fa-chart-column', label = 'データを見る', distance = 2.5,
                canInteract = function() return not AC.busy end,
                onSelect = function() St.showData('slot', id) end,
            },
        }
    end,
    -- 遠くから見る台には、動かないリールとボタンを 1 つにまとめたモデルを置いておく
    onSpawn = function(m)
        if not lib.requestModel(M.still, 10000) then return end
        if m.obj then
            m.still = St.prop(M.still)
            SetEntityHeading(m.still, m.heading)
            SetEntityCoordsNoOffset(m.still, m.coords.x, m.coords.y, m.coords.z, false, false, false)
            if St.get(m.id) then SetEntityVisible(m.still, false, false) end
        end
        SetModelAsNoLongerNeeded(M.still)
    end,
    onDespawn = function(m)
        St.drop(m.id)
        St.remove(m.still)
        m.still = nil
    end,
    forceClose = function() St.forceClose('slot') end,
    warmup = function(step)
        for _, want in ipairs({ false, 'replay', 'bell', 'suika', 'cherry', 'big', 'reg' }) do E.warmup(want or nil, step) end
    end,
})
