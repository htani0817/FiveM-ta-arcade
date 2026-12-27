-- ta-arcade のパチンコ「NOVA DROP」（クライアント）: 玉・風車・電チュー・アタッカー・ハンドル・液晶を、ゲームの中の台で動かす
-- 玉の動きも当たり外れもサーバーが決める。ここは「打つ / 打たない」を伝え、返ってきた軌道をなぞるだけ
local AC = ArcadeClient
local St = AC.stage
local B = PachiBoard
local C = Config.Pachi

-- 部品の位置（blender/build_pachi.py の layout と同じ。変えるときは両方）
local BOARD_Z, PX = 1.25, 0.00075        -- 盤面の中心の高さ、1 ピクセルの長さ
local BALL_Y = -0.2345                   -- 玉が転がる面
local GLOW_Y = -0.2425                   -- 入賞口の光を描く面（玉の少し手前）
local FACE = -0.255
local MILL = { { -0.123, -0.2285, 1.2305 }, { 0.1425, -0.2285, 1.244 } }
local WING = { { 0.11025, -0.2285, 1.1705 }, { 0.12375, -0.2285, 1.1705 } }
local WING_CLOSE, WING_OPEN = 25.0, -35.0
local DOOR = { 0.0885, -0.2285, 1.11258 }
local DOOR_OPEN = 70.0
local HANDLE = { 0.215, -0.44, 0.715 }
local LCD = { x0 = -0.0825, x1 = 0.0825, z0 = 1.2755, z1 = 1.37, y = -0.2054 }
local LENS_X, LENS_Z, LENS_STEP = 0.2475, 1.085, 0.082
local LENS_W, LENS_H, LENS_SKEW = 0.040, 0.066, 0.009
local LENS_RGB = { { 60, 150, 255 }, { 150, 80, 255 }, { 255, 70, 170 }, { 150, 80, 255 }, { 60, 150, 255 } }

local SAMPLE = 20       -- 軌道の 1 点の間隔（ミリ秒）
local MAX_BALLS = 20    -- 同時に見せる玉（打ち出し 0.6 秒おきなら 10 個ほど）
local MILL_SLOW, MILL_KICK = 1.2, 22.0 -- 風車の速さ（ラジアン / 秒）
local RIGHT = 92        -- 右打ちにするハンドルの強さ
local RIGHT_FROM = 78   -- これ以上なら右打ちとみなす
local TURN = 32.0       -- ハンドルを回す速さ（強さ / 秒）
local LCD_KEEP = 20000  -- 台から離れてから液晶を片付けるまで（ミリ秒）

local M = {
    ball = `ta_pachi_ball`, mill = `ta_pachi_windmill`, wing = `ta_pachi_wing`, door = `ta_pachi_door`,
    handle = `ta_pachi_handle`, heap = `ta_pachi_heap`, still = `ta_pachi_still`,
}

local function wx(x) return (x - B.cx) * PX end
local function wz(y) return BOARD_Z - (y - B.cy) * PX end

---------------------------------------------------------------------------
-- 液晶（別のページをゲームの中の面に貼る）。同時に動かす台は 1 台なので 1 枚だけ持ち、使い回す
---------------------------------------------------------------------------

local lcd = nil -- { dui, tex, v = 映している台（nil なら休み）, readyAt, idleAt }
local lcdNo = 0

local function lcdClose()
    if not lcd then return end
    local l = lcd
    lcd = nil
    DestroyDui(l.dui)
end

local function lcdOpen(v)
    if lcd then
        lcd.v, lcd.idleAt = v, nil
        if lcd.readyAt then lcd.again = 0 end -- 次のコマで今の状態を送る
        return
    end
    -- 同じ名前のテクスチャは作り直せないので、作るたびに番号を変える
    lcdNo = lcdNo + 1
    local dui = CreateDui(('nui://%s/html/pachi_lcd.html'):format(GetCurrentResourceName()), 960, 550)
    if not dui then return end
    lcd = { dui = dui, tex = 'lcd' .. lcdNo, v = v }
    CreateRuntimeTextureFromDuiHandle(St.txd, lcd.tex, GetDuiHandle(dui))
end

local function lcdSend(v, msg)
    if lcd and lcd.v == v and lcd.readyAt then SendDuiMessage(lcd.dui, json.encode(msg)) end
end

-- 液晶に要る分だけを渡す（現金や管理者の設定は渡さない）
local function lcdState(v)
    local i = v.info
    if not i then return end
    local spin = i.spin
    if spin then
        spin = { elapsed = spin.elapsed + (GetGameTimer() - v.infoAt), duration = spin.duration, stage = spin.stage, yokoku = spin.yokoku, hit = spin.hit, digits = spin.digits }
    end
    return {
        mode = i.mode, jitanLeft = i.jitanLeft, hold = i.hold, holds = i.holds, spin = spin, jackpot = i.jackpot,
        seated = i.seated ~= false, pay = C.Pay.attacker, roundCount = C.RoundCount, jitan = C.JitanSpins,
    }
end

-- 液晶のページは読み込みに少しかかる。読み込めた直後の数秒は、今の状態を何度か送り直して取りこぼしを防ぐ
local function lcdTick(v, now)
    if not lcd or lcd.v ~= v then return end
    if not lcd.readyAt then
        if IsDuiAvailable(lcd.dui) then
            lcd.readyAt, lcd.again = now, now
        end
        return
    end
    if now < lcd.again or not v.info then return end
    lcd.again = now - lcd.readyAt < 4000 and now + 500 or math.huge
    lcdSend(v, { type = 'state', info = lcdState(v) })
end

---------------------------------------------------------------------------
-- 玉
---------------------------------------------------------------------------

local function flying(v)
    local pay = 0
    for i = 1, #v.fly do pay = pay + v.fly[i].pay end
    return pay
end

-- 画面の持ち玉。サーバーの数には飛んでいる玉の賞球も入っているので、まだ届いていない分を引く
local function shown(v)
    return math.max(0, (v.total or 0) - flying(v))
end

local function launch(v, shot)
    if not shot or not shot.path or #shot.path < 2 then return end
    local b = { path = shot.path, hits = shot.hits or {}, hi = 1, t0 = GetGameTimer(), t = shot.t, to = shot.to, pay = shot.pay or 0 }
    b.obj = table.remove(v.pool) -- 足りないときは玉を見せないだけで、賞球の数え方は同じ
    v.fly[#v.fly + 1] = b
end

local GLOW = {
    heso = { 90, 220, 255 }, denchu = { 200, 120, 255 }, attacker = { 255, 170, 60 }, general = { 90, 255, 170 },
}

local function glowCell(v, to)
    v.cells = v.cells or {}
    if v.cells[to] then return v.cells[to] end
    local p = B.pocket[to]
    if to == 'general' then p = p[1] end
    local w = (to == 'attacker' and 74 or 26) * PX
    local h = 26 * PX
    v.cells[to] = St.cell(v.fr, wx(p.x) - w, GLOW_Y, wz(p.y) - h, 2 * w, 0.0, 0.0, 0.0, 0.0, 2 * h)
    return v.cells[to]
end

local function stepBalls(v, now, seen)
    for i = #v.fly, 1, -1 do
        local b = v.fly[i]
        local t = now - b.t0
        if t >= b.t then
            table.remove(v.fly, i)
            if b.obj then
                SetEntityVisible(b.obj, false, false)
                v.pool[#v.pool + 1] = b.obj
            end
            if GLOW[b.to] then v.glow = { to = b.to, at = now } end
        else
            -- 軌道の 1 点目は打ってから SAMPLE 後。点と点の間はなめらかにつなぐ
            local n = #b.path // 2
            local f = math.max(0.0, t / SAMPLE - 1.0)
            local a = math.min(n - 1, math.floor(f))
            local c = math.min(n - 1, a + 1)
            local k = f - math.floor(f)
            local x0, y0 = b.path[a * 2 + 1], b.path[a * 2 + 2]
            local x = (x0 + (b.path[c * 2 + 1] - x0) * k) / 2.0
            local y = (y0 + (b.path[c * 2 + 2] - y0) * k) / 2.0
            while b.hits[b.hi] and b.hits[b.hi] <= a + 1 do
                b.hi = b.hi + 1
                for w, mill in ipairs(B.windmills) do
                    local dx, dy = x - mill.x, y - mill.y
                    if dx * dx + dy * dy < (mill.r + 14) ^ 2 then v.mill[w].v = MILL_KICK * (dx < 0 and 1 or -1) end
                end
            end
            if b.obj and seen then
                St.put(v.fr, b.obj, wx(x), BALL_Y, wz(y))
                if not b.on then
                    b.on = true
                    SetEntityVisible(b.obj, true, false)
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- 台の部品
---------------------------------------------------------------------------

local function part(v, model, p)
    local obj = St.prop(model)
    SetEntityHeading(obj, v.fr.h)
    St.put(v.fr, obj, p[1], p[2], p[3])
    v.objs[#v.objs + 1] = obj
    return obj
end

local function on(v)
    local fr = v.fr
    v.objs, v.fly, v.pool, v.mill = {}, {}, {}, {}
    for i = 1, 2 do v.mill[i] = { obj = part(v, M.mill, MILL[i]), a = i * 0.7, v = MILL_SLOW } end
    v.wing = { part(v, M.wing, WING[1]), part(v, M.wing, WING[2]) }
    v.wingK, v.doorK = 0.0, 0.0
    v.door = part(v, M.door, DOOR)
    v.handle = part(v, M.handle, HANDLE)
    v.power, v.handleA = 0, 0.0
    v.heap = part(v, M.heap, { 0.0, 0.0, 0.0 })
    SetEntityVisible(v.heap, false, false)
    for i = 1, MAX_BALLS do
        v.pool[i] = part(v, M.ball, { 0.0, BALL_Y, BOARD_Z })
        SetEntityVisible(v.pool[i], false, false)
    end
    v.led = {
        hits = St.led(fr, -0.165, FACE - 0.0015, 0.990, 3, 0.026),
        balls = St.led(fr, 0.0, FACE - 0.0015, 0.990, 4, 0.028),
        spins = St.led(fr, 0.170, FACE - 0.0015, 0.990, 4, 0.024),
    }
    v.lens = {}
    for _, side in ipairs({ -1, 1 }) do
        for i = 1, 5 do
            local k = LENS_SKEW * side
            local x, z = side * LENS_X, LENS_Z + (i - 1) * LENS_STEP
            v.lens[#v.lens + 1] = {
                row = i,
                q = St.cell(fr, x - LENS_W / 2, FACE - 0.0052, z - LENS_H / 2 - k, LENS_W, 0.0, 2 * k, 0.0, 0.0, LENS_H),
                halo = St.cell(fr, x - LENS_W * 1.1, FACE - 0.0096, z - LENS_H * 0.95, LENS_W * 2.2, 0.0, 0.0, 0.0, 0.0, LENS_H * 1.9),
            }
        end
    end
    v.screen = St.cell(fr, LCD.x0, LCD.y, LCD.z0, LCD.x1 - LCD.x0, 0.0, 0.0, 0.0, 0.0, LCD.z1 - LCD.z0)
    lcdOpen(v)
    if v.m.still then SetEntityVisible(v.m.still, false, false) end
end

local function off(v)
    for _, obj in ipairs(v.objs) do St.remove(obj) end
    v.objs = {}
    if v.m.still and DoesEntityExist(v.m.still) then SetEntityVisible(v.m.still, true, false) end
    -- 液晶は少しの間とっておく（台の前を行き来するたびに作り直さない）
    if not lcd or lcd.v ~= v then return end
    lcdSend(v, { type = 'off' })
    local l, at = lcd, GetGameTimer()
    l.v, l.idleAt = nil, at
    SetTimeout(LCD_KEEP, function()
        if lcd == l and l.idleAt == at then lcdClose() end
    end)
end

local function setInfo(v, info)
    v.info, v.infoAt = info, GetGameTimer()
    local d = info.data
    v.total = (info.balls or 0) + (info.inflight or 0)
    v.hits = d and (d.kakuhen + d.normal) or info.hits or 0
    v.since = d and d.since or info.since or 0
end

-- 途中から見た人・部品を出し直したとき・席に着いた人と立った人が出たとき
local function state(v, p)
    if St.isSeated(v.id) then
        -- 自分の台は自分への返事の方が新しい。使うのは、部品を出し直した直後と、席が空いた知らせだけ
        if v.info and p.seated then return end
    end
    setInfo(v, p)
    if not p.seated then
        v.power = 0
        for i = 1, #v.fly do v.fly[i].pay = 0 end -- 立った人の賞球は渡し終えている
    end
    lcdSend(v, { type = 'state', info = lcdState(v) })
    if lcd and lcd.v == v and lcd.readyAt then lcd.again = math.min(lcd.again, GetGameTimer() + 500) end
end

-- 1 回分の返事を台に出す（遊んでいる人も、見ている人も同じ）
local function apply(v, res)
    launch(v, res.shot)
    setInfo(v, res.info)
    lcdSend(v, { type = 'tick', events = res.events, info = lcdState(v) })
end

-- k を目標へ近づける。動いたら true
local function approach(v, key, want, step)
    local k = v[key]
    if k == want then return false end
    v[key] = k < want and math.min(want, k + step) or math.max(want, k - step)
    return true
end

local function hsv(h)
    local r = math.abs(h * 6.0 - 3.0) - 1.0
    local g = 2.0 - math.abs(h * 6.0 - 2.0)
    local b = 2.0 - math.abs(h * 6.0 - 4.0)
    local function c(x) return math.floor(60 + 195 * math.max(0.0, math.min(1.0, x))) end
    return c(r), c(g), c(b)
end

-- 左右のランプ。ふだんはゆっくり流れ、リーチで速く、大当たりで虹色になる
local function drawLens(v, now)
    local i = v.info
    local spin = i and i.spin
    local jackpot = i and i.jackpot
    local reach = spin and (spin.stage == 'reach' or spin.stage == 'sp' or spin.stage == 'full')
        and spin.elapsed + now - v.infoAt < spin.duration
    local hot = i and i.mode ~= 'normal'
    for _, l in ipairs(v.lens) do
        local r, g, b, a
        if jackpot then
            r, g, b = hsv((now / 900.0 + l.row * 0.16) % 1.0)
            a = 235
        elseif reach then
            r, g, b = 255, 70, 90
            a = (now // 90 + l.row) % 3 == 0 and 245 or 60
        else
            local rgb = LENS_RGB[l.row]
            r, g, b = rgb[1], rgb[2], rgb[3]
            local k = 0.5 + 0.5 * math.sin(now / (hot and 170.0 or 620.0) - l.row * 1.1)
            a = math.floor((hot and 90 or 40) + 130 * k)
        end
        St.fx(l.q, 4, r, g, b, a)
        St.fx(l.halo, 1, r, g, b, a // 3)
    end
end

local function draw(v, now)
    St.number(v.led.hits, v.hits, 255, 64, 44)
    St.number(v.led.balls, shown(v), 255, 64, 44)
    St.number(v.led.spins, v.since, 255, 64, 44)
    drawLens(v, now)
    if lcd and lcd.v == v and lcd.readyAt and v.info then St.draw(v.screen, lcd.tex, 255, 255, 255, 255, 0.0, 0.0, 1.0, 1.0) end
    local g = v.glow
    if g then
        local t = now - g.at
        if t > 420 then
            v.glow = nil
        else
            local c = GLOW[g.to]
            St.fx(glowCell(v, g.to), 1, c[1], c[2], c[3], math.floor(230 * (1.0 - t / 420)))
        end
    end
end

local function tick(v, dt, seen)
    local now = GetGameTimer()
    lcdTick(v, now)
    stepBalls(v, now, seen)
    local i = v.info
    if seen then
        for _, w in ipairs(v.mill) do
            w.v = w.v + (MILL_SLOW - w.v) * math.min(1.0, dt / 0.6)
            w.a = (w.a + w.v * dt) % (2.0 * math.pi)
            St.turn(v.fr, w.obj, 0.0, math.deg(w.a))
        end
    end
    -- 電チューは確変・時短の間に開き、アタッカーはラウンドの間に開く
    if approach(v, 'wingK', i and i.mode ~= 'normal' and not i.jackpot and 1.0 or 0.0, dt / 0.12) or not v.wingSet then
        v.wingSet = true
        local a = WING_CLOSE + (WING_OPEN - WING_CLOSE) * v.wingK
        St.turn(v.fr, v.wing[1], 0.0, a)
        St.turn(v.fr, v.wing[2], 0.0, -a)
    end
    if approach(v, 'doorK', i and i.jackpot and i.jackpot.open and 1.0 or 0.0, dt / 0.15) then
        St.turn(v.fr, v.door, DOOR_OPEN * v.doorK, 0.0)
    end
    -- ハンドル（打っている間だけ、強さの分だけ回っている）
    if v.shotAt and now - v.shotAt > C.ShotInterval * 2.5 then
        v.shotAt = nil
        if not St.isSeated(v.id) then v.power = 0 end
    end
    if approach(v, 'handleA', v.power > 0 and v.power * 1.3 or 0.0, dt * 260.0) then St.turn(v.fr, v.handle, 0.0, v.handleA) end
    local full = shown(v) > 0
    if full ~= (v.full == true) then
        v.full = full
        SetEntityVisible(v.heap, full, false)
    end
    if seen and v.dist < 7.0 then draw(v, now) end
end

St.game('pachi', {
    models = { M.ball, M.mill, M.wing, M.door, M.handle, M.heap },
    range = C.WatchDistance, max = 1,
    on = on, off = off, state = state, tick = tick,
})

-- 周りの人が打っている台
RegisterNetEvent('ta-arcade:pachi:tick', function(id, res)
    local v = St.get(id)
    if not v or St.isSeated(id) then return end
    if res.shot then v.power, v.shotAt = 45, GetGameTimer() end -- 見ている人にはハンドルが回っていることだけ分かればよい
    apply(v, res)
end)

---------------------------------------------------------------------------
-- 打つ
---------------------------------------------------------------------------

local function setFire(s, fire)
    s.firing = fire
    s.v.power = fire and s.power or 0
    SendNUIMessage({ action = 'pachi:fire', on = fire })
end

local function setPower(s, pow)
    s.pow = math.max(0.0, math.min(100.0, pow))
    local p = math.floor(s.pow + 0.5)
    if p == s.power then return end
    s.power = p
    if s.firing then s.v.power = p end
    SendNUIMessage({ action = 'pachi:power', power = p })
    if p < RIGHT_FROM then
        s.left, s.saveAt = p, GetGameTimer() + 600 -- 左打ちの強さは次に座ったときも使う
    end
end

-- 打っていない間に、次にサーバーへ問い合わせる時刻を決める（要らなければ nil）
local function planSync(s, info)
    local wait = nil
    -- 飛んでいる玉がある: いちばん早く届く時刻に（賞球と保留を受け取る）
    if info.flying > 0 and info.nextLand then wait = math.max(C.ShotInterval // 2, info.nextLand + 50) end
    -- 変動中: 変動が終わる時刻に
    if info.spin then
        local left = math.max(0, info.spin.duration - info.spin.elapsed) + 50
        if not wait or left < wait then wait = left end
    end
    -- 大当たりでアタッカーが閉じている間: 開くのを見に行く
    if info.jackpot and not info.jackpot.open and (not wait or wait > 700) then wait = 700 end
    s.syncAt = wait and (GetGameTimer() + wait) or nil
end

-- サーバーの返事を台へ渡す。戻り値が false なら席を立った
local function handle(s, res)
    if St.current('pachi') ~= s then return false end
    if not res then
        -- 時間切れ。打ち出しを止めて知らせる（持ち玉はサーバーが持っている）
        if s.firing then
            setFire(s, false)
            AC.notify('サーバーから返事がありません。打ち出しを止めました', 'error')
        end
        s.syncAt = s.syncAt and GetGameTimer() + 2000 or nil
        return true
    end
    if not res.ok then
        if res.left then
            St.forceClose('pachi')
            AC.notify(res.reason or '精算しました', 'info')
            if res.yen and res.yen > 0 then AC.notify(('%s を受け取りました'):format(AC.yen(res.yen)), 'success') end
            return false
        end
        setFire(s, false)
        s.syncAt = nil -- 同じ失敗を繰り返し問い合わせない
        AC.notify(res.reason or '打てませんでした', 'error')
        return true
    end
    if res.stop then
        setFire(s, false)
        SendNUIMessage({ action = 'pachi:deny' })
        AC.notify(res.stop, 'error')
    end
    if res.cashOut and res.cashOut > 0 then
        AC.notify(('持ち玉がいっぱいなので %s を現金で受け取りました'):format(AC.yen(res.cashOut)), 'success', 3000)
    end
    planSync(s, res.info)
    apply(s.v, res)
    s.info = res.info
    -- 画面へは音と数字に使う分だけ渡す（軌道は台の中でなぞる）
    local shot = res.shot and { to = res.shot.to, t = res.shot.t, pay = res.shot.pay, hits = res.shot.hits } or nil
    SendNUIMessage({ action = 'pachi:tick', shot = shot, events = res.events, info = res.info, lent = res.lent })
    return true
end

-- 打っている間と、変動の続きがある間だけ、打ち出しの間隔でサーバーに問い合わせる
local function loop(s)
    local nextAt = GetGameTimer()
    while St.current('pachi') == s do
        local now = GetGameTimer()
        if now >= nextAt then
            nextAt = math.max(nextAt + C.ShotInterval, now + C.ShotInterval // 2)
            if s.firing then
                if not handle(s, lib.callback.await('ta-arcade:pachi:shoot', false, s.id, s.power)) then break end
            elseif s.syncAt and now >= s.syncAt then
                if not handle(s, lib.callback.await('ta-arcade:pachi:sync', false, s.id)) then break end
            end
        end
        Wait(math.max(0, math.min(nextAt - GetGameTimer(), 100)))
    end
end

-- Space: 打ち出し、←→: ハンドル、↑: 右打ち、↓: 左に戻す
local function control(s, dt, now)
    if IsDisabledControlJustPressed(0, 22) then setFire(s, not s.firing) end
    if IsDisabledControlJustPressed(0, 172) then
        setPower(s, RIGHT)
    elseif IsDisabledControlJustPressed(0, 173) then
        setPower(s, s.left)
    elseif IsDisabledControlPressed(0, 174) then
        setPower(s, s.pow - TURN * dt)
    elseif IsDisabledControlPressed(0, 175) then
        setPower(s, s.pow + TURN * dt)
    end
    if s.saveAt and now > s.saveAt then
        s.saveAt = nil
        SetResourceKvpInt('pachi_power', s.left)
    end
end

local seat = {
    game = 'pachi', conf = C, unit = '持ち玉', control = control,
    open = function(s, info)
        local kept = GetResourceKvpInt('pachi_power')
        s.left = kept > 0 and kept < RIGHT_FROM and kept or 32
        s.power, s.pow, s.firing = s.left, s.left + 0.0, false
        s.v.power = 0
        setInfo(s.v, info)
        lcdSend(s.v, { type = 'state', info = lcdState(s.v) })
        planSync(s, info)
        CreateThread(function() loop(s) end)
        return {
            price = C.BallPrice, lend = C.LendUnit, maxBalls = C.MaxBalls, power = s.power, right = RIGHT_FROM,
            pay = C.Pay, roundCount = C.RoundCount, jitan = C.JitanSpins,
        }
    end,
}

St.registerNui('pachi')

AC.registerGame('pachi', {
    lampLight = C.LampLight,
    targetOptions = function(id)
        return {
            {
                name = 'ta_arcade_pachi_play', icon = 'fa-solid fa-circle-dot', label = 'パチンコを打つ', distance = 2.0,
                canInteract = function() return not AC.busy and AC.machines[id] ~= nil and not AC.machines[id].busy end,
                onSelect = function() St.play(id, seat) end,
            },
            {
                name = 'ta_arcade_pachi_data', icon = 'fa-solid fa-chart-column', label = 'データを見る', distance = 2.5,
                canInteract = function() return not AC.busy end,
                onSelect = function() St.showData('pachi', id) end,
            },
        }
    end,
    -- 遠くから見る台には、動かない部品を 1 つにまとめたモデルを置いておく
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
    forceClose = function() St.forceClose('pachi') end,
})

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then lcdClose() end
end)
