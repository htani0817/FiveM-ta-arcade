-- ta-arcade のクレーンゲーム「NEON CLAW」: 料金、カプセルの動きの計算、景品の受け渡し、周りの人への知らせ、管理者の景品の設定
-- 取れたかどうかは shared/crane_physics.lua の計算をサーバーでも行って決める（クライアントが送るのは下ろす位置だけ）
local A = Arcade
local P = CranePhysics
local C = Config.Crane

local COUNT = P.Geo.count
local MAX_ROWS = 20           -- 1 台に登録できる景品の種類
local MAX_PRICE = 9999999     -- 料金の上限（台の数字の窓が 7 けた）
local MAX_CASH = 1000000000   -- 現金の景品の上限（円）
local MAX_ITEMS = 10000       -- 1 つのカプセルに入れるアイテムの個数の上限
local STEPS_PER_TICK = 10     -- 1 回に進める計算のきざみ（ほかの処理を待たせないよう小分けにする。掴む瞬間は 1 きざみ 1 ミリ秒近くかかることがある）
local MOVE_GRACE = 5000       -- 制限時間を過ぎても下ろす便りが来ないとき、サーバーが下ろすまでの余裕（ミリ秒）

local sessions = {} -- [src] = { id, src, citizenid, last, paid }

---------------------------------------------------------------------------
-- 景品
---------------------------------------------------------------------------

local function oxReady() return GetResourceState('ox_inventory') == 'started' end

-- ox_inventory のアイテムの定義。無ければ nil（お金は「現金」の景品を使うので、アイテムとしては扱わない）
local function itemDef(name)
    if type(name) ~= 'string' or name == '' or not oxReady() then return nil end
    local ok, def = pcall(function() return exports.ox_inventory:Items(name) end)
    if not ok or type(def) ~= 'table' or not def.name or def.name == 'money' then return nil end
    return def
end

local function comma(n)
    local out = tostring(math.floor(n)):reverse():gsub('(%d%d%d)', '%1,'):reverse()
    return (out:gsub('^,', ''))
end

local function itemText(name, count)
    local def = itemDef(name)
    return ('%s%s'):format(def and def.label or name, count > 1 and (' ×' .. comma(count)) or '')
end

local function prizeText(p)
    if not p then return '空のカプセル' end -- 4.1.0 までの記録
    if p.kind == 'cash' then return '現金 ' .. comma(p.amount) .. '円' end
    return itemText(p.name, p.count)
end

local function int(v, lo, hi)
    v = tonumber(v)
    if not v or v ~= v or v < lo or v > hi or v % 1 ~= 0 then return nil end
    return math.tointeger(v)
end

-- 景品の行を、台ごとの通し番号で探す
local function rowById(d, id)
    for _, p in ipairs(d.prizes) do
        if p.id == id then return p end
    end
    return nil
end

local function newRowId(d)
    d.nextRow = (d.nextRow or 0) + 1
    return d.nextRow
end

-- 管理画面から届いた景品の一覧を確かめる。戻り値: 使う形の一覧（だめなら nil と理由）
-- 行の qty は残りのカプセルの数。was は管理画面に出ていた数で、編集している間に取られた分が戻らないよう、増減だけを今の数に足す
local function checkPrizes(d, list)
    if type(list) ~= 'table' then return nil, '景品の一覧が正しくありません' end
    if #list > MAX_ROWS then return nil, ('景品は %d 種類までです'):format(MAX_ROWS) end
    local out, total, used = {}, 0, {}
    for i, r in ipairs(list) do
        if type(r) ~= 'table' then return nil, '景品の一覧が正しくありません' end
        local qty = int(r.qty, 0, COUNT)
        if not qty then return nil, ('%d 番目: カプセルの数は 0〜%d にしてください'):format(i, COUNT) end
        local id = int(r.id, 1, 2147483647)
        local old = id and not used[id] and rowById(d, id) or nil
        if old then
            used[id] = true
            qty = math.max(0, old.qty + qty - (int(r.was, 0, COUNT) or old.qty))
        end
        total = total + qty
        local row = { id = old and id or nil, kind = r.kind, qty = qty }
        if r.kind == 'cash' then
            row.amount = int(r.amount, 1, MAX_CASH)
            if not row.amount then return nil, ('%d 番目: 金額は 1〜%s円 にしてください'):format(i, comma(MAX_CASH)) end
        elseif r.kind == 'item' then
            local def = itemDef(r.name)
            if not def then
                return nil, oxReady() and ('%d 番目: アイテム「%s」はありません'):format(i, tostring(r.name))
                    or 'ox_inventory が動いていないので、アイテムを登録できません'
            end
            row.name, row.count = def.name, int(r.count, 1, MAX_ITEMS)
            if not row.count then return nil, ('%d 番目: 個数は 1〜%s にしてください'):format(i, comma(MAX_ITEMS)) end
        else
            return nil, ('%d 番目: 景品の種類が正しくありません'):format(i)
        end
        out[i] = row
    end
    if total > COUNT then return nil, ('カプセルの数の合計は %d 個までです（いま %d 個）'):format(COUNT, total) end
    for _, row in ipairs(out) do row.id = row.id or newRowId(d) end
    return out
end

-- 台に残っている景品の一覧（遊ぶ人に見せる形）。取り切られた景品は出さない
local function stock(m)
    local list, count = {}, 0
    for _, p in ipairs(m.data.prizes) do
        count = count + p.qty
        if p.qty > 0 then list[#list + 1] = { k = p.kind, t = prizeText(p), name = p.name, qty = p.qty } end
    end
    return { list = list, count = count, max = COUNT }
end

---------------------------------------------------------------------------
-- 箱の中のカプセル
---------------------------------------------------------------------------

-- できあいの並びから n 個だけを使った並び。0 個なら空の箱
local function newPiles(n)
    local ints = {}
    for i, v in ipairs(P.stack(CranePiles[math.random(1, #CranePiles)], n)) do ints[i] = math.floor(v * 10000 + 0.5) end
    return ints
end

local function shuffle(t)
    for i = #t, 2, -1 do
        local j = math.random(1, i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end

-- 箱の中のカプセルを、景品の残りの数に合わせる。アームが止まっているときだけ呼ぶ
--   d.piles = カプセルの並び（箱に無い番号は 0）、d.slots = 番号ごとの景品の行（箱に無い番号は 0）
-- 数が同じなら並びは動かさず、中身だけを入れ替える。数が変わったら（管理者が足した・減らした）積み直す
-- 戻り値: 並びが変わったか
local function fill(m, again)
    local d, st = m.data, m.state
    local want, need = 0, {}
    for _, p in ipairs(d.prizes) do
        want = want + p.qty
        need[p.id] = p.qty
    end

    -- 今の並びと景品の行が食い違っていないか
    local flat = P.load(d.piles)
    local ok, have = flat ~= nil and type(d.slots) == 'table' and #d.slots == COUNT, 0
    if ok then
        for i = 1, COUNT do
            if (d.slots[i] == 0) ~= P.gone(flat, i) then ok = false end
            if d.slots[i] ~= 0 then have = have + 1 end
        end
    end

    local stacked = again or not ok or have ~= want
    if stacked then
        d.piles, d.slots = newPiles(want), {}
        flat = P.load(d.piles)
    end
    -- 行の数より多く使っている番号・行の無い番号を空けて、足りない行へ回す
    local free = {}
    for i = 1, COUNT do
        local id = d.slots[i] or 0
        if P.gone(flat, i) then
            d.slots[i] = 0
        elseif (need[id] or 0) > 0 then
            need[id] = need[id] - 1
        else
            free[#free + 1] = i
        end
    end
    shuffle(free) -- 同じ景品が固まらないように
    local at = 0
    for _, p in ipairs(d.prizes) do
        for _ = 1, need[p.id] do
            at = at + 1
            d.slots[free[at]] = p.id
        end
    end

    local map, kinds = {}, {}
    for i = 1, COUNT do
        local p = d.slots[i] ~= 0 and rowById(d, d.slots[i]) or nil
        map[i] = p
        kinds[i] = not p and '-' or p.kind == 'cash' and 'm' or 'g'
    end
    st.map, st.kinds, st.count = map, table.concat(kinds), want
    return stacked
end

---------------------------------------------------------------------------
-- 台の情報
---------------------------------------------------------------------------

local function publicData(m)
    local d = m.data
    return { total = d.total or 0, won = d.won or 0, since = d.since or 0, history = d.history or {}, price = d.price, stock = stock(m) }
end

local function moveLeft(m)
    return math.max(0, C.MoveTime * 1000 - (A.now() - (m.state.moveAt or 0)))
end

-- 今のプレイを同じ計算で再生するのに要るもの
local function playInfo(job)
    return { aim = job.aim, grip = job.grip, at = A.now() - job.started }
end

-- 近くで見ている人が、台を今の姿にするのに要るもの
local function watchState(m)
    local st = m.state
    return {
        piles = m.data.piles, kinds = st.job and st.job.kinds or st.kinds, price = m.data.price, phase = st.phase,
        pos = st.phase == 'move' and { st.pos.x, st.pos.y } or nil, left = st.phase == 'move' and moveLeft(m) or nil,
        play = st.job and playInfo(st.job) or nil,
    }
end

local function seatInfo(m, s)
    local info = {
        id = m.id, phase = m.state.phase, price = m.data.price, moveTime = C.MoveTime, left = moveLeft(m),
        data = publicData(m), cash = exports.qbx_core:GetMoney(s.src, 'cash') or 0,
    }
    if A.isAdmin(s.src) then info.admin = { setting = m.setting } end
    return info
end

-- 見ている人と、遊んでいる本人の両方へ
local function tellAll(m, event, ...)
    A.tell(m, event, ...)
    if m.seat then TriggerClientEvent(event, m.seat, m.id, ...) end
end

---------------------------------------------------------------------------
-- 景品を渡す
---------------------------------------------------------------------------

local function online(src, citizenid)
    if not src then return false end
    local ok, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
    return ok and player ~= nil and player.PlayerData ~= nil and player.PlayerData.citizenid == citizenid
end

local function giveItem(src, name, count)
    if not oxReady() then return false end
    local ok, done = pcall(function()
        if not exports.ox_inventory:CanCarryItem(src, name, count) then return false end
        return exports.ox_inventory:AddItem(src, name, count)
    end)
    if not ok then print(('[ta-arcade] ox_inventory が景品を受け付けませんでした: %s'):format(tostring(done))) end
    return ok and done == true
end

local function hold(citizenid, name, count)
    MySQL.insert('INSERT INTO ta_arcade_prizes (citizenid, name, count) VALUES (?, ?, ?)', { citizenid, name, count })
end

-- 1 つ渡す。戻り値: 渡せたか。渡せなければ、現金は未払い、アイテムは預かりとして残る
local function give(job, p, here)
    if p.kind == 'cash' then return A.pay(job.citizenid, p.amount, 'ta-arcade クレーンゲーム 景品') > 0 end
    if here and giveItem(job.src, p.name, p.count) then return true end
    hold(job.citizenid, p.name, p.count)
    return false
end

-- 預かっている景品を渡す（台の前に立ったとき）。DB を待つので別のスレッドで呼ぶ
local function givePending(src, citizenid)
    local rows = MySQL.query.await('SELECT id, name, count FROM ta_arcade_prizes WHERE citizenid = ?', { citizenid }) or {}
    local got, left = {}, 0
    for _, r in ipairs(rows) do
        local can = false
        if online(src, citizenid) and oxReady() then
            local ok, carry = pcall(function() return exports.ox_inventory:CanCarryItem(src, r.name, r.count) end)
            can = ok and carry == true
        end
        -- 先に行を消し、消せたときだけ渡す（同時に 2 か所から呼ばれても二重に渡さない）
        if can and MySQL.update.await('DELETE FROM ta_arcade_prizes WHERE id = ?', { r.id }) == 1 then
            if online(src, citizenid) and giveItem(src, r.name, r.count) then
                got[#got + 1] = itemText(r.name, r.count)
            else
                hold(citizenid, r.name, r.count)
                left = left + 1
            end
        elseif not can then
            left = left + 1
        end
    end
    if (#got > 0 or left > 0) and online(src, citizenid) then
        TriggerClientEvent('ta-arcade:crane:pending', src, got, left)
    end
end

---------------------------------------------------------------------------
-- 1 プレイの計算と終わり
---------------------------------------------------------------------------

local function advance(job, steps)
    if job.done then return end
    local ok, err = pcall(function()
        for _ = 1, steps do
            local pl = job.st.play
            job.steps = job.steps + 1
            if not P.step(job.st) then
                job.wins, job.done = pl.wins, true
                return
            end
        end
    end)
    if not ok then
        print(('[ta-arcade] クレーンゲームの計算に失敗しました（料金を返します）: %s'):format(tostring(err)))
        job.failed, job.done, job.wins = true, true, {}
    end
end

local function lampOn(m)
    local st = m.state
    local mark = {}
    st.lamp = mark
    SetTimeout(C.LampTime * 1000, function()
        if st.lamp == mark and A.machines[m.id] == m then
            st.lamp = nil
            A.broadcastState(m)
        end
    end)
end

-- プレイを締める: 並びとデータを書き、景品を渡す。left = 途中で席を離れた・切断した（映像の途中でも最後まで計算する）
local function finish(m, left, dropped)
    local st, d = m.state, m.data
    local job = st.job
    if not job then return nil end
    while not job.done do advance(job, 500) end
    st.job, st.phase = nil, 'idle'
    local s = sessions[job.src]
    if s then s.last, s.paid = A.now(), nil end

    local results, yen = {}, 0
    if job.failed then
        -- 取れた扱いにはせず、カプセルも減らさない
        yen = A.pay(job.citizenid, job.price, 'ta-arcade クレーンゲーム 返金')
    else
        d.piles = P.save(job.st) -- 壊れていたら、下の fill が積み直す
        d.total = d.total + 1
        d.since = d.since + 1
        local won = false
        for _, i in ipairs(job.wins) do
            local p = job.map[i]
            local row = rowById(d, d.slots[i])
            if row then row.qty = math.max(0, row.qty - 1) end
            d.slots[i] = 0
            won = won or p ~= nil
            d.won = d.won + 1
            table.insert(d.history, 1, { t = prizeText(p), k = p and p.kind or 'empty', g = d.since })
            while #d.history > C.HistorySize do table.remove(d.history) end
            d.since = 0
            results[#results + 1] = { n = i, k = p and p.kind or 'empty', t = prizeText(p), name = p and p.name, p = p }
        end
        if won then lampOn(m) end
    end
    fill(m, job.failed) -- 遊んでいる間に管理者が景品を変えていたら、ここで箱に入る
    A.saveMachine(m) -- 渡している間に止まっても二重にならないよう、渡すより先に書く
    A.broadcastState(m)
    A.tell(m, 'ta-arcade:crane:result', { piles = d.piles, kinds = st.kinds, price = d.price })

    local here = not dropped and online(job.src, job.citizenid)
    for _, r in ipairs(results) do
        if r.p then r.held = not give(job, r.p, here) end
        r.p = nil
    end
    if here and sessions[job.src] == s and s then
        TriggerClientEvent('ta-arcade:crane:over', job.src, m.id, {
            piles = d.piles, kinds = st.kinds, wins = results, failed = job.failed, left = left, info = seatInfo(m, s),
        })
    end
    return yen
end

-- 下ろし始める。aim は P.aim を通した値
local function begin(m, s, aim)
    local st = m.state
    local ints = P.aimSave(aim)
    local job = {
        src = s.src, citizenid = s.citizenid, price = s.paid or 0,
        aim = ints, grip = m.setting,
        map = st.map, kinds = st.kinds, -- 途中で景品が変わっても、払ったときの中身で渡す
        st = P.new(P.load(m.data.piles)), steps = 0, wins = {}, done = false, started = A.now(),
    }
    P.start(job.st, P.aimLoad(ints), job.grip)
    st.job, st.phase = job, 'play'
    A.tell(m, 'ta-arcade:crane:drop', playInfo(job))
    CreateThread(function()
        while st.job == job and not job.done do
            advance(job, STEPS_PER_TICK)
            Wait(0)
        end
        -- 映像が終わるころに締める
        local wait = job.started + job.steps * 1000 // P.HZ + 400 - A.now()
        if wait > 0 then Wait(wait) end
        if st.job == job then finish(m) end
    end)
    return job
end

---------------------------------------------------------------------------
-- 台の前に立つ・離れる
---------------------------------------------------------------------------

function A.craneLeave(src, dropped)
    local s = sessions[src]
    if not s then return 0 end
    local yen = 0
    local m = A.machines[s.id]
    if m and m.seat == src then
        local st = m.state
        local was = st.phase
        if was == 'play' then
            yen = finish(m, true, dropped) or 0
        elseif was == 'move' and s.paid then
            yen = A.pay(s.citizenid, s.paid, 'ta-arcade クレーンゲーム 返金') -- まだ下ろしていないので返す
        end
        st.phase = 'idle'
        m.seat = nil
        if was ~= 'idle' then fill(m) end
        A.markDirty(m)
        A.broadcastState(m)
        if was ~= 'idle' then A.tell(m, 'ta-arcade:watchState', watchState(m)) end
    end
    sessions[src] = nil
    return yen
end

local function kick(s, reason)
    local yen = A.craneLeave(s.src, false)
    TriggerClientEvent('ta-arcade:crane:left', s.src, reason, yen)
end

local function seated(src, id)
    local s = sessions[src]
    local m = s and A.machines[s.id]
    if not m or m.id ~= tonumber(id) or m.seat ~= src then return nil end
    return s, m
end

A.registerGame('crane', {
    emptyData = function()
        return { total = 0, won = 0, since = 0, history = {}, price = C.DefaultPrice, prizes = {} }
    end,
    -- 「データを消す」で消すのは数字だけ。料金・景品・箱の中のカプセルは残す
    resetData = function(m)
        local d = m.data
        return { total = 0, won = 0, since = 0, history = {}, price = d.price, prizes = d.prizes, nextRow = d.nextRow, piles = d.piles, slots = d.slots }
    end,
    init = function(m)
        local d = m.data
        d.total, d.won, d.since = d.total or 0, d.won or 0, d.since or 0
        if type(d.history) ~= 'table' then d.history = {} end
        for i = #d.history, 1, -1 do -- 4.1.0 までにあった「空のカプセル」の記録は出さない
            if d.history[i].k == 'empty' then table.remove(d.history, i) end
        end
        -- 景品の行。数の合計は箱に入る数までに収める（4.1.0 までの行には番号が無いので、ここで付ける）
        local rows, room, used = {}, COUNT, {}
        d.nextRow = int(d.nextRow, 0, 2147483647) or 0
        for _, p in ipairs(type(d.prizes) == 'table' and d.prizes or {}) do
            if type(p) == 'table' and (p.kind == 'cash' and tonumber(p.amount) or p.kind == 'item' and p.name and tonumber(p.count)) then
                p.qty = math.min(room, int(p.qty, 0, COUNT) or 0)
                room = room - p.qty
                p.id = int(p.id, 1, 2147483647)
                if p.id and not used[p.id] then d.nextRow = math.max(d.nextRow, p.id) else p.id = nil end
                if p.id then used[p.id] = true end
                rows[#rows + 1] = p
            end
        end
        for _, p in ipairs(rows) do p.id = p.id or newRowId(d) end
        d.prizes = rows
        d.price = int(d.price, 0, MAX_PRICE) or C.DefaultPrice
        m.state = { phase = 'idle', pos = { x = P.Geo.homeX, y = P.Geo.homeY } } -- phase: idle / paying / move / play
        if fill(m) then A.markDirty(m) end
    end,
    lamp = function(m) return m.state.lamp ~= nil end,
    look = function(m) return m.state.count end, -- 遠くから見える箱の中身（残りのカプセルの数）
    watch = { range = C.WatchDistance + 6.0, state = watchState },
    publicData = publicData,
    adminState = function(m)
        local prizes = {}
        for i, p in ipairs(m.data.prizes) do
            local def = p.kind == 'item' and itemDef(p.name) or nil
            prizes[i] = {
                id = p.id, kind = p.kind, name = p.name, count = p.count, amount = p.amount, qty = p.qty,
                label = def and def.label or p.name, missing = p.kind == 'item' and def == nil or nil,
            }
        end
        return { phase = m.state.phase, price = m.data.price, prizes = prizes, count = COUNT, maxRows = MAX_ROWS }
    end,
    onDrop = function(src) A.craneLeave(src, true) end,
    onStop = function() for src in pairs(sessions) do A.craneLeave(src, true) end end,
})

lib.callback.register('ta-arcade:crane:sit', function(src, id)
    id = tonumber(id)
    local m = A.machines[id]
    if not m or m.game ~= 'crane' then return { ok = false, reason = 'この台はもうありません' } end
    if sessions[src] then return { ok = false, reason = 'もう別の台で遊んでいます' } end
    if m.seat and m.seat ~= src then return { ok = false, reason = 'ほかの人が遊んでいます' } end
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return { ok = false, reason = 'キャラクターの情報がありません' } end
    if not A.distanceOk(src, m) then return { ok = false, reason = '台から離れすぎています' } end
    local citizenid = player.PlayerData.citizenid
    m.seat = src
    m.state.phase = 'idle'
    local s = { id = id, src = src, citizenid = citizenid, last = A.now() }
    sessions[src] = s
    A.broadcastState(m)
    A.retryUnpaidLater(citizenid)
    CreateThread(function() givePending(src, citizenid) end)
    return { ok = true, info = seatInfo(m, s) }
end)

lib.callback.register('ta-arcade:crane:leave', function(src)
    return { ok = true, yen = A.craneLeave(src, false) }
end)

---------------------------------------------------------------------------
-- 遊ぶ
---------------------------------------------------------------------------

-- 料金を払って、アームを動かし始める。price = 画面に出ていた料金（変わっていたら払わずに知らせる）
lib.callback.register('ta-arcade:crane:start', function(src, id, price)
    local s, m = seated(src, id)
    if not m then return { ok = false, reason = '台の前にいません' } end
    local st = m.state
    if st.phase ~= 'idle' then return { ok = false, reason = 'アームが動いています' } end
    if st.count == 0 then return { ok = false, reason = 'カプセルが入っていません', info = seatInfo(m, s) } end
    local yen = m.data.price
    if tonumber(price) ~= yen then
        return { ok = false, reason = ('料金が %s円 に変わりました'):format(comma(yen)), info = seatInfo(m, s) }
    end
    st.phase = 'paying'
    if yen > 0 then
        local ok, done = pcall(function()
            return (exports.qbx_core:GetMoney(src, 'cash') or 0) >= yen
                and exports.qbx_core:RemoveMoney(src, 'cash', yen, 'ta-arcade クレーンゲーム 料金')
        end)
        if sessions[src] ~= s or m.seat ~= src or st.phase ~= 'paying' then
            -- 払っている間に台を離れた
            if ok and done then A.pay(s.citizenid, yen, 'ta-arcade クレーンゲーム 返金') end
            return { ok = false, reason = '台の前にいません' }
        end
        if not ok or not done then
            st.phase = 'idle'
            if fill(m) then tellAll(m, 'ta-arcade:watchState', watchState(m)) end
            return { ok = false, reason = ('現金が足りません（%s円いります）'):format(comma(yen)) }
        end
    end
    local now = A.now()
    s.paid, s.last = yen, now
    st.phase, st.moveAt, st.sentAt = 'move', now, 0
    st.pos = { x = P.Geo.homeX, y = P.Geo.homeY }
    A.tell(m, 'ta-arcade:crane:move', C.MoveTime * 1000)
    return { ok = true, info = seatInfo(m, s) }
end)

-- 始めてからの時間で届く範囲に収める（一瞬で端まで動かすような値は通さない）
local function reach(m, x, y)
    local lim = P.Speed.move * ((A.now() - m.state.moveAt) / 1000.0 + 0.5)
    local G = P.Geo
    return math.max(G.homeX - lim, math.min(G.homeX + lim, x)), math.max(G.homeY - lim, math.min(G.homeY + lim, y))
end

-- アームの今の位置（周りの人に見せる。時間切れのときに下ろす位置にも使う）
RegisterNetEvent('ta-arcade:crane:move', function(id, x, y, ix, iy)
    local _, m = seated(source, id)
    if not m or m.state.phase ~= 'move' then return end
    local st, now = m.state, A.now()
    if now - st.sentAt < 60 then return end
    local a = P.aim({ x = x, y = y, sx = 0, sy = 0, vx = 0, vy = 0 })
    ix, iy = tonumber(ix), tonumber(iy)
    if not a or not ix or not iy or ix ~= ix or iy ~= iy then return end
    st.sentAt = now
    st.pos.x, st.pos.y = reach(m, a.x, a.y)
    A.tell(m, 'ta-arcade:crane:pos', st.pos.x, st.pos.y, math.max(-1.0, math.min(1.0, ix)), math.max(-1.0, math.min(1.0, iy)))
end)

lib.callback.register('ta-arcade:crane:drop', function(src, id, ints)
    local s, m = seated(src, id)
    if not m then return { ok = false, reason = '台の前にいません' } end
    local st = m.state
    -- 時間切れでサーバーが先に下ろしていたら、その続きを返す
    if st.phase == 'play' then return { ok = true, play = playInfo(st.job) } end
    if st.phase ~= 'move' then return { ok = false, reason = 'まだ始まっていません', info = seatInfo(m, s) } end
    local a = P.aimLoad(ints)
    if not a then a = { x = st.pos.x, y = st.pos.y, sx = 0.0, sy = 0.0, vx = 0.0, vy = 0.0 } end
    a.x, a.y = reach(m, a.x, a.y)
    return { ok = true, play = playInfo(begin(m, s, a)) }
end)

-- 便りが抜けたときに、今の状態を取り直す
lib.callback.register('ta-arcade:crane:sync', function(src, id)
    local s, m = seated(src, id)
    if not m then return nil end
    return { state = watchState(m), info = seatInfo(m, s) }
end)

-- 1 秒に 1 回: 離れた人・遊んでいない人・時間切れ
CreateThread(function()
    while true do
        Wait(1000)
        local now = A.now()
        local list = {}
        for _, s in pairs(sessions) do list[#list + 1] = s end
        for _, s in ipairs(list) do
            local m = A.machines[s.id]
            local ok, err = pcall(function()
                if not m or m.seat ~= s.src then
                    sessions[s.src] = nil
                elseif not A.distanceOk(s.src, m) then
                    kick(s, '台から離れたので終わりました')
                elseif m.state.phase == 'idle' and now - s.last > C.IdleLimit * 1000 then
                    kick(s, 'しばらく遊んでいなかったので台を離れました')
                elseif m.state.phase == 'move' and now - m.state.moveAt > C.MoveTime * 1000 + MOVE_GRACE then
                    local pos = m.state.pos
                    local job = begin(m, s, { x = pos.x, y = pos.y, sx = 0.0, sy = 0.0, vx = 0.0, vy = 0.0 })
                    TriggerClientEvent('ta-arcade:crane:drop', s.src, m.id, playInfo(job))
                end
            end)
            if not ok then print(('[ta-arcade] クレーンゲームの見回りに失敗しました: %s'):format(tostring(err))) end
        end
    end
end)

---------------------------------------------------------------------------
-- 管理者: 料金と景品・設定・カプセルの積み直し
---------------------------------------------------------------------------

-- 登録できるアイテムの一覧（管理画面の検索用）
local itemCache, itemAt = nil, 0
lib.callback.register('ta-arcade:crane:items', function(src)
    if not A.adminOnly(src) then return { ok = false } end
    if not oxReady() then return { ok = false, reason = 'ox_inventory が動いていません' } end
    if itemCache and A.now() - itemAt < 60000 then return { ok = true, items = itemCache } end
    local ok, all = pcall(function() return exports.ox_inventory:Items() end)
    if not ok or type(all) ~= 'table' then return { ok = false, reason = 'アイテムの一覧を読めませんでした' } end
    local list, seen = {}, {}
    for _, def in pairs(all) do
        if type(def) == 'table' and def.name and def.name ~= 'money' and not seen[def.name] then
            seen[def.name] = true
            list[#list + 1] = { name = def.name, label = def.label or def.name }
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    itemCache, itemAt = list, A.now()
    return { ok = true, items = list }
end)

lib.callback.register('ta-arcade:crane:adminPrizes', function(src, id, p)
    if not A.adminOnly(src) then return { ok = false } end
    local m = A.machines[tonumber(id)]
    if not m or m.game ~= 'crane' then return { ok = false, reason = 'この台はありません' } end
    if type(p) ~= 'table' then return { ok = false, reason = '内容が正しくありません' } end
    local price = int(p.price, 0, MAX_PRICE)
    if not price then return { ok = false, reason = ('料金は 0〜%s円 にしてください'):format(comma(MAX_PRICE)) } end
    local prizes, why = checkPrizes(m.data, p.prizes)
    if not prizes then return { ok = false, reason = why } end
    m.data.price, m.data.prizes = price, prizes
    -- アームが動いている間は、箱の中を変えるのは終わってから（finish と craneLeave が fill を呼ぶ）
    local stacked = m.state.phase == 'idle' and fill(m)
    A.saveMachine(m)
    A.broadcastState(m)
    if stacked then
        tellAll(m, 'ta-arcade:watchState', watchState(m))
    elseif not m.state.job then
        tellAll(m, 'ta-arcade:crane:stock', m.state.kinds, price)
    end
    local s = m.seat and sessions[m.seat]
    if s then TriggerClientEvent('ta-arcade:crane:info', s.src, m.id, seatInfo(m, s)) end
    return { ok = true, row = A.adminRow(m) }
end)

local function restack(m)
    if m.state.phase ~= 'idle' then return false end
    fill(m, true)
    A.saveMachine(m)
    tellAll(m, 'ta-arcade:watchState', watchState(m))
    return true
end

lib.callback.register('ta-arcade:crane:adminRestack', function(src, id)
    if not A.adminOnly(src) then return { ok = false } end
    local m = A.machines[tonumber(id)]
    if not m or m.game ~= 'crane' then return { ok = false, reason = 'この台はありません' } end
    if not restack(m) then return { ok = false, reason = '遊んでいる途中なので、終わってから積み直してください' } end
    return { ok = true, row = A.adminRow(m) }
end)

-- 遊んでいる管理者のパネル
lib.callback.register('ta-arcade:crane:adminForce', function(src)
    if not A.adminOnly(src) then return { ok = false } end
    local s = sessions[src]
    local m = s and A.machines[s.id]
    if not m then return { ok = false, reason = '台の前にいません' } end
    if not restack(m) then return { ok = false, reason = 'アームが止まってから積み直してください' } end
    return { ok = true, info = seatInfo(m, s) }
end)

lib.callback.register('ta-arcade:crane:adminSetting', function(src, setting)
    if not A.adminOnly(src) then return { ok = false } end
    local s = sessions[src]
    local m = s and A.machines[s.id]
    if not m then return { ok = false, reason = '台の前にいません' } end
    m.setting = A.clampSetting(setting)
    A.saveMachine(m)
    return { ok = true, info = seatInfo(m, s) }
end)
