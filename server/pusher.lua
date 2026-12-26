-- ta-arcade のコインプッシャー サーバー: 席、コインの投入と払い出し、抽選、盤面の時計、見ている人への配信
-- 盤面はサーバーが 1 秒に 30 きざみで動かす（shared/pusher_field.lua）。クライアントは「いつ・どこへ落としたか」を受け取り、同じ計算で追いかける
-- 払い出しの枚数を決めるのはサーバーの盤面だけ。クライアントから受け取るのは、投入の合図と投入口の位置だけ
local A = Arcade
local C = Config.Pusher
local F, L = PusherField, PusherLottery

local STEP_MS = 1000 / F.HZ
local MAX_CATCHUP = 15     -- 遅れをまとめて取り返すきざみの上限（これより遅れた分は、盤面の時間が止まっていたことにする）
local SYNC_STEPS = 6       -- 配信の間隔（きざみ）
local HASH_STEPS = 150     -- 照合用の値を付ける間隔（きざみ）
local SAVE_MS = 10000      -- 盤面を控える間隔
local JITTER = 150         -- 投入の間隔を、これだけ早くても通す（ミリ秒）
local WATCH_RANGE = 30.0   -- これより遠い台の盤面は配らない

-- 抽選の時間（きざみ）
local SPIN = { normal = 105, fast = 36, reach = 60, gap = 15, fastFrom = 3, holdMax = 10, bonusGap = 4 }
-- 押し板がいちばん出る位置。盤面を止めるときはここで止める（模型の「コインの山」と同じ位置）
local REST = F.Geo.period // 2

local sessions = {}  -- [src] = { src, id, cid, balls, lastDrop, dropAt, sent }
local active = {}    -- [id] = 盤面が動いている台
local watching = {}  -- [src] = 盤面を配っている台の id
local watchAsk = {}  -- [src] = 最後に盤面を渡した時刻

local function rnd() return math.random() end

local function emptyData()
    return { total = 0, paid = 0, jackpot = 0, mid = 0, small = 0, since = 0, credit = 0, pool = L.Pool.base, history = {} }
end

-- 盤面と、持ち枚数の控え（owner）は見せない
local function publicData(m)
    local d = m.data
    return { total = d.total, paid = d.paid, jackpot = d.jackpot, mid = d.mid, small = d.small, since = d.since, pool = d.pool, history = d.history }
end

-- 台の表示（3 桁・保留・積み立て）。変わったときだけ配る
local function view(m)
    local g = m.state
    local sp = g.spin
    return {
        hold = g.hold, queue = g.queue, pool = m.data.pool, jp = g.jpLeft > 0, last = g.last,
        spin = sp and { from = sp.from, till = sp.till, d = sp.d, kind = sp.kind } or nil,
    }
end

-- まだ盤面に降っていない当たりのコイン（変動中の当たりも含む）
local function owed(g) return g.queue + (g.spin and g.spin.coins or 0) end

local function sessionOf(m)
    local s = m.seat and sessions[m.seat]
    return s and s.id == m.id and s or nil
end

-- サーバーが落ちたときに返せるよう、持ち枚数と降る前の枚数を控える
local function updateOwner(m)
    local g = m.state
    local s = sessionOf(m)
    if s then
        m.data.owner = { cid = s.cid, balls = s.balls + owed(g) }
    elseif g.tail then
        m.data.owner = { cid = g.tail.cid, balls = g.tail.coins + owed(g) }
    else
        m.data.owner = nil
    end
end

local function keepField(m)
    m.data.field = F.freeze(m.state.st)
    updateOwner(m)
    A.markDirty(m)
end

---------------------------------------------------------------------------
-- 配信
---------------------------------------------------------------------------

local function sendAll(m, name, ...)
    for src in pairs(m.state.watchers) do TriggerClientEvent(name, src, m.id, ...) end
end

local function sync(m, stop)
    local g = m.state
    local st = g.st
    local p = { t = st.t }
    if #g.drops > 0 then p.d, g.drops = g.drops, {} end
    if st.t - g.hashAt >= HASH_STEPS or stop then
        g.hashAt = st.t
        p.h = F.hash(st)
    end
    if g.viewDirty then p.v, g.viewDirty = view(m), false end
    if stop then p.stop = true end
    g.syncAt = st.t
    g.flush = false
    sendAll(m, 'ta-arcade:pusher:sync', p)
end

local function seatInfo(m, s)
    return {
        id = m.id, t = m.state.st.t, balls = s.balls, cash = exports.qbx_core:GetMoney(s.src, 'cash') or 0,
        admin = A.isAdmin(s.src) and { setting = m.setting, force = m.state.force } or nil,
    }
end

-- 遊んでいる人へ持ち枚数を送る。extra には stop（投入できない理由）・cashOut・lent など
local function sendSeat(m, s, extra)
    local info = seatInfo(m, s)
    for k, v in pairs(extra or {}) do info[k] = v end
    s.sent = s.balls
    TriggerClientEvent('ta-arcade:pusher:seat', s.src, info)
end

local function dropWatch(src)
    local id = watching[src]
    local m = id and A.machines[id]
    if m and m.state.watchers then m.state.watchers[src] = nil end
    watching[src] = nil
end

local function giveField(src, m)
    if watching[src] ~= m.id then dropWatch(src) end
    watching[src] = m.id
    watchAsk[src] = A.now()
    m.state.watchers[src] = true
    TriggerClientEvent('ta-arcade:pusher:full', src, m.id, F.pack(m.state.st), view(m), active[m.id] ~= nil)
end

-- 近くの 1 台の盤面を見たい（id が nil なら、もう見ない）。計算がずれたときの取り直しも同じ
RegisterNetEvent('ta-arcade:pusher:watch', function(id)
    local src = source
    local m = A.machines[tonumber(id)]
    if not m or m.game ~= 'pusher' then return dropWatch(src) end
    if watching[src] == m.id and A.now() - (watchAsk[src] or 0) < 500 then return end
    if #(GetEntityCoords(GetPlayerPed(src)) - m.coords) > WATCH_RANGE then return dropWatch(src) end
    giveField(src, m)
end)

---------------------------------------------------------------------------
-- 盤面を動かす
---------------------------------------------------------------------------

local function run(m)
    if active[m.id] then return end
    local g = m.state
    g.clock = A.now()
    g.checkAt, g.saveAt = g.clock + 1000, g.clock + SAVE_MS
    g.syncAt, g.hashAt = g.st.t, g.st.t
    active[m.id] = m
end

local function dropCoin(m, viewNums, delay)
    local g = m.state
    local at = g.st.t + delay
    local x, y, gate = F.place(viewNums)
    local id = F.drop(g.st, at, x, y, viewNums)
    g.drops[#g.drops + 1] = { id, at, viewNums }
    -- チャッカーは、釘を抜けて押し板へ落ちる途中にある
    if gate then g.gates[#g.gates + 1] = at - F.FALL_STEPS end
    return id
end

local function addHistory(d, kind)
    table.insert(d.history, 1, { t = kind, g = d.since })
    while #d.history > C.HistorySize do table.remove(d.history) end
    d.since = 0
end

local function lottery(m)
    local g, d = m.state, m.data
    local t = g.st.t
    -- チャッカーを通った
    for i = #g.gates, 1, -1 do
        if g.gates[i] <= t then
            table.remove(g.gates, i)
            if g.hold < SPIN.holdMax then
                g.hold = g.hold + 1
                g.viewDirty = true
            end
        end
    end
    -- 変動が終わった
    local sp = g.spin
    if sp and t >= sp.till then
        g.spin, g.last, g.spinAt = nil, sp.d, t + SPIN.gap
        g.viewDirty = true
        if sp.kind then
            d[sp.kind] = d[sp.kind] + 1
            if sp.kind ~= 'small' then addHistory(d, sp.kind) end
            g.queue = g.queue + sp.coins
            if sp.kind == 'jackpot' then
                g.jpLeft = g.jpLeft + sp.coins
                A.broadcastState(m)
            end
            A.markDirty(m)
        end
    end
    -- 次の変動
    if not g.spin and g.hold > 0 and t >= g.spinAt then
        local fast = g.hold >= SPIN.fastFrom
        g.hold = g.hold - 1
        local kind = g.force or L.draw(m.setting, rnd)
        g.force = nil
        local digits = L.digits(kind, rnd)
        local coins = 0
        if kind == 'jackpot' then
            coins = d.pool
            d.pool, d.credit = L.Pool.base, 0
        elseif kind then
            coins = L.Coins[kind]
        end
        local len = (fast and SPIN.fast or SPIN.normal) + (digits[1] == digits[2] and SPIN.reach or 0)
        g.spin = { from = t, till = t + len, d = digits, kind = kind, coins = coins }
        g.viewDirty = true
    end
    -- 当たりのコインを 1 枚ずつ降らせる（盤面がいっぱいなら空くまで待つ）
    if g.queue > 0 and t >= g.bonusAt and #g.st.coins + #g.st.air < F.MAX_COINS then
        g.bonusAt = t + SPIN.bonusGap
        g.queue = g.queue - 1
        dropCoin(m, { math.random(0, 9999), math.random(0, 9999) }, F.BONUS_STEPS)
        if g.jpLeft > 0 then
            g.jpLeft = g.jpLeft - 1
            if g.jpLeft == 0 then A.broadcastState(m) end
        end
        g.viewDirty = true
    end
end

-- 降っている途中・変動の途中の物が残っているか
local function pending(g)
    return g.spin ~= nil or g.hold > 0 or g.queue > 0 or #g.gates > 0 or #g.st.air > 0
end

-- 立った人の残りを払い終える
local function settleTail(m, direct)
    local g = m.state
    local tail = g.tail
    if not tail then return end
    g.tail = nil
    local function pay() A.pay(tail.cid, tail.coins * C.CoinPrice, 'ta-arcade コインプッシャー 払い出し') end
    if direct then pay() else CreateThread(pay) end
end

-- 盤面を止める（席が空いて、残りが全部片付いたとき）
local function rest(m)
    local g = m.state
    active[m.id] = nil
    local tail = g.tail
    g.tail = nil
    keepField(m)       -- 持ち枚数の控えもここで消える
    A.saveMachine(m)   -- 二重に払わないよう、払うより先に書く
    g.tail = tail
    settleTail(m)
    sync(m, true)
end

local function stepOnce(m)
    local g = m.state
    lottery(m)
    local front = F.step(g.st)
    if front > 0 then
        m.data.paid = m.data.paid + front
        local s = sessionOf(m)
        if s then
            s.balls = s.balls + front
        elseif g.tail then
            g.tail.coins = g.tail.coins + front
        end
    end
    if g.st.t - g.syncAt >= SYNC_STEPS or g.flush then sync(m) end
    if not m.seat and g.st.t % F.Geo.period == REST and not pending(g) then rest(m) end
end

-- 1 秒に 1 回: 席の確認と控え
local function check(m, now)
    local g = m.state
    updateOwner(m)
    local s = sessionOf(m)
    if s then
        if not A.distanceOk(s.src, m) then
            CreateThread(function() A.pusherLeave(s.src, '台から離れたので精算しました') end)
        elseif now - s.lastDrop > C.IdleLimit * 1000 then
            CreateThread(function() A.pusherLeave(s.src, 'しばらく投入が無かったので精算しました') end)
        end
    end
    if now >= g.saveAt then
        g.saveAt = now + SAVE_MS
        keepField(m)
    end
end

local function tick(m, now)
    local g = m.state
    -- 台が撤去された。立った人の残りがあれば払って終わる
    if A.machines[m.id] ~= m then
        active[m.id] = nil
        if g.tail then g.tail.coins = g.tail.coins + owed(g) end
        settleTail(m)
        return
    end
    local due = math.floor((now - g.clock) / STEP_MS)
    if due > MAX_CATCHUP then
        g.clock = g.clock + (due - MAX_CATCHUP) * STEP_MS
        due = MAX_CATCHUP
    end
    for _ = 1, due do
        stepOnce(m)
        if not active[m.id] then return end
    end
    g.clock = g.clock + due * STEP_MS

    local s = sessionOf(m)
    if s and s.balls ~= s.sent then
        -- 持ち枚数がいっぱい。まとめて現金で渡す
        if s.balls > C.MaxCoins then
            local coins = math.min(s.balls, s.balls - C.MaxCoins + C.CashOutUnit)
            s.balls = s.balls - coins
            updateOwner(m)
            A.saveMachine(m)
            CreateThread(function()
                local yen = A.pay(s.cid, coins * C.CoinPrice, 'ta-arcade コインプッシャー 払い出し')
                if sessions[s.src] == s then sendSeat(m, s, { cashOut = yen }) end
            end)
        end
        sendSeat(m, s)
    end
    if now >= g.checkAt then
        g.checkAt = now + 1000
        check(m, now)
    end
end

CreateThread(function()
    while true do
        local list = {}
        for _, m in pairs(active) do list[#list + 1] = m end
        for i = 1, #list do
            local ok, err = pcall(tick, list[i], A.now())
            if not ok then
                -- 1 台の不具合で、ほかの台まで止めない。その台は精算して止める
                print(('[ta-arcade] コインプッシャー #%s の計算で失敗しました: %s'):format(list[i].id, err))
                active[list[i].id] = nil
                if list[i].seat then A.pusherLeave(list[i].seat, '台の不具合のため精算しました') end
                active[list[i].id] = nil
                settleTail(list[i])
            end
        end
        Wait(#list > 0 and 33 or 200)
    end
end)

---------------------------------------------------------------------------
-- 登録
---------------------------------------------------------------------------

A.registerGame('pusher', {
    emptyData = emptyData,
    init = function(m)
        -- 壊れたデータや古い形のデータは、足りない所を初期値で埋める
        for k, v in pairs(emptyData()) do
            if type(m.data[k]) ~= type(v) then m.data[k] = v end
        end
        -- 前回サーバーが落ちたときに遊んでいた人へ返す
        local owner = m.data.owner
        if type(owner) == 'table' and owner.cid and (tonumber(owner.balls) or 0) > 0 then
            A.pay(owner.cid, math.floor(owner.balls) * C.CoinPrice, 'ta-arcade コインプッシャー 精算（サーバー停止）')
        end
        if owner ~= nil then
            m.data.owner = nil
            A.saveMachine(m)
        end
        m.state = {
            st = F.thaw(m.data.field) or F.thaw(PusherStart),
            watchers = {}, drops = {}, gates = {},
            hold = 0, queue = 0, jpLeft = 0, spin = nil, spinAt = 0, bonusAt = 0, last = { 7, 7, 7 },
            viewDirty = false, flush = false, syncAt = 0, hashAt = 0, clock = 0, checkAt = 0, saveAt = 0,
            tail = nil, force = nil,
        }
    end,
    lamp = function(m) return m.state.jpLeft > 0 end,
    publicData = publicData,
    adminState = function(m)
        local g = m.state
        return {
            hold = g.hold, queue = g.queue, pool = m.data.pool, coins = #g.st.coins, running = active[m.id] ~= nil,
            jp = g.jpLeft > 0, tail = g.tail ~= nil, spin = g.spin and { kind = g.spin.kind } or nil,
        }
    end,
    onDrop = function(src)
        A.pusherLeave(src, nil)
        dropWatch(src)
        watchAsk[src] = nil
    end,
    onStop = function()
        -- 降る前の当たりの分も含めて、その場で精算する
        for _, m in pairs(active) do
            local g = m.state
            local s = sessionOf(m)
            local cid = s and s.cid or (g.tail and g.tail.cid)
            local coins = (s and s.balls or (g.tail and g.tail.coins) or 0) + owed(g)
            if s then sessions[s.src] = nil end
            m.seat, g.tail, g.queue, g.spin = nil, nil, 0, nil
            keepField(m)
            A.saveMachine(m)
            if cid then A.pay(cid, coins * C.CoinPrice, 'ta-arcade コインプッシャー 精算（サーバー停止）') end
        end
        active = {}
    end,
})

---------------------------------------------------------------------------
-- 席
---------------------------------------------------------------------------

-- 席を立つ。reason は画面に出す文（nil なら切断・切り替え、false なら自分で立った）。戻り値: 渡した金額
-- 盤面は、降っている途中のコインが片付くまで動き続ける。その間に前から落ちた分も、立った人に払う（rest）
function A.pusherLeave(src, reason)
    local s = sessions[src]
    if not s then return 0 end
    sessions[src] = nil
    local m = A.machines[s.id]
    if m and m.seat == src then
        m.seat = nil
        m.state.force = nil
        m.state.tail = { cid = s.cid, coins = 0 }
        keepField(m)
        A.saveMachine(m) -- 二重に払わないよう、払うより先に書く
        A.broadcastState(m)
    end
    local yen = A.pay(s.cid, s.balls * C.CoinPrice, reason == nil and 'ta-arcade コインプッシャー 精算（切断）' or 'ta-arcade コインプッシャー 精算')
    if reason then TriggerClientEvent('ta-arcade:pusher:left', src, reason, yen) end
    return yen
end

lib.callback.register('ta-arcade:pusher:sit', function(src, id)
    local m = A.machines[tonumber(id)]
    if not m or m.game ~= 'pusher' then return { ok = false, reason = 'この台はもうありません' } end
    if sessions[src] then return { ok = false, reason = 'もう別の台で遊んでいます' } end
    if m.seat then return { ok = false, reason = 'ほかの人が遊んでいます' } end
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return { ok = false, reason = 'キャラクターの情報がありません' } end
    if not A.distanceOk(src, m) then return { ok = false, reason = '台から離れすぎています' } end
    local cid = player.PlayerData.citizenid
    local g = m.state
    local coins = 0
    if g.tail then
        if g.tail.cid == cid then
            coins, g.tail = g.tail.coins, nil -- 続きから遊ぶ
        elseif pending(g) then
            return { ok = false, reason = '前の人の払い出し中です。少し待ってください' }
        end
    end
    -- ここから席の確保まで、待つ処理を挟まない（二人が同時に座れてしまう）
    local tail = g.tail
    g.tail = nil
    local now = A.now()
    local s = { src = src, id = m.id, cid = cid, balls = coins, sent = coins, lastDrop = now, dropAt = 0 }
    sessions[src] = s
    m.seat = src
    keepField(m)
    A.saveMachine(m)
    if tail then CreateThread(function() A.pay(tail.cid, tail.coins * C.CoinPrice, 'ta-arcade コインプッシャー 払い出し') end) end
    run(m)
    A.broadcastState(m)
    A.retryUnpaidLater(cid)
    giveField(src, m)
    return { ok = true, info = seatInfo(m, s) }
end)

lib.callback.register('ta-arcade:pusher:leave', function(src)
    if not sessions[src] then return { ok = false } end
    return { ok = true, yen = A.pusherLeave(src, false) }
end)

-- 前回から interval たっていれば true。少し早いだけなら許すが、その分は次の時刻に積むので、平均では速くならない
local function allow(s, now)
    if now < s.dropAt - JITTER then return false end
    s.dropAt = math.max(now, s.dropAt) + C.DropInterval
    return true
end

-- コインを 1 枚入れる。aim は投入口の x（0.1mm）
RegisterNetEvent('ta-arcade:pusher:drop', function(aim)
    local src = source
    local s = sessions[src]
    local m = s and A.machines[s.id]
    if not m or m.seat ~= src then return end
    aim = tonumber(aim)
    if not aim or aim ~= aim then return end
    local lim = math.floor(F.AimMax * 10000)
    aim = math.floor(math.max(-lim, math.min(lim, aim)))
    local g = m.state
    if #g.st.coins + #g.st.air >= F.MAX_COINS then return sendSeat(m, s, { full = true }) end
    if not allow(s, A.now()) then return end

    local lent
    if s.balls < 1 then
        -- 持ち枚数が無い。現金から借りる
        local yen = C.LendUnit * C.CoinPrice
        if (exports.qbx_core:GetMoney(src, 'cash') or 0) < yen
            or not exports.qbx_core:RemoveMoney(src, 'cash', yen, 'ta-arcade コインプッシャー コイン貸し') then
            return sendSeat(m, s, { stop = ('現金が足りません（%d 枚で %d万円）'):format(C.LendUnit, yen // 10000) })
        end
        if sessions[src] ~= s then return A.pay(s.cid, yen, 'ta-arcade コインプッシャー 払い戻し') end
        s.balls = s.balls + C.LendUnit
        lent = C.LendUnit
    end
    s.balls = s.balls - 1
    s.lastDrop = A.now()
    local d = m.data
    d.total, d.since, d.credit = d.total + 1, d.since + 1, d.credit + 1
    if d.credit >= L.Pool.per then
        d.credit = 0
        if d.pool < L.Pool.max then
            d.pool = d.pool + 1
            g.viewDirty = true
        end
    end
    local nums = { aim }
    for _ = 1, F.Pegs.rows + 1 do nums[#nums + 1] = math.random(0, 9999) end
    dropCoin(m, nums, F.pegSteps())
    g.flush = true -- 手元の動きが遅れて見えないよう、次のきざみですぐ配る
    updateOwner(m)
    A.markDirty(m)
    sendSeat(m, s, { lent = lent, inserted = true })
end)

---------------------------------------------------------------------------
-- 遊んでいる管理者だけ（台の横の管理パネル）
---------------------------------------------------------------------------

local function adminSeat(src)
    if not A.adminOnly(src) then return nil end
    local s = sessions[src]
    local m = s and A.machines[s.id]
    return m, s
end

-- 次の抽選の結果を 1 回だけ決める。変動が無くても、保留が 1 つ入れば引かれる
lib.callback.register('ta-arcade:pusher:adminForce', function(src, mode)
    local m, s = adminSeat(src)
    if not m then return { ok = false, reason = '台で遊んでいません' } end
    m.state.force = (mode == 'jackpot' or mode == 'mid' or mode == 'small') and mode or nil
    return { ok = true, info = seatInfo(m, s) }
end)

lib.callback.register('ta-arcade:pusher:adminSetting', function(src, setting)
    local m, s = adminSeat(src)
    if not m then return { ok = false, reason = '台で遊んでいません' } end
    m.setting = A.clampSetting(setting)
    A.saveMachine(m)
    return { ok = true, info = seatInfo(m, s) }
end)
