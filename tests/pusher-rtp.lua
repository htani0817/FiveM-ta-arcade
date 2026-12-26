-- コインプッシャーの払い出し率。node tests/pusher-run.js tests/pusher-rtp.lua x=0 v=0.08 cyc=300 seed=1 scale=1
-- x・v は狙い（shared/pusher_field.lua の F.Aim。v が負なら奥の壁の高さ）。mode=mix は奥のほうへ散らす人、mode=chase はいちばん手前の玉の後ろを狙い続ける人
-- gap は投げる間隔（きざみ）。phase を付けると、押し板の先がその位置より奥にあるときだけ投げる人になる
-- 盤面は実際に動かし、抽選だけは平均の枚数（期待値）を降らせる（ジャックポットは稀で、実際に引くとぶれるため）。real=1 なら実際に引く
load(ROOT_READ('shared/pusher_field.lua'))()
load(ROOT_READ('server/pusher_lottery.lua'))()
local F, L = PusherField, PusherLottery
local A = { x = 0, v = 0.08, cyc = 300, seed = 1, scale = 1, gap = 15, real = 0, phase = 1 }
for k, v in ARGS:gmatch('(%w+)=(%S+)') do A[k] = tonumber(v) or v end
for i = 1, 6 do L.Scale[i] = A.scale end
math.randomseed(A.seed)
local rnd = math.random

local st = F.fresh(150, 2000, L.Balls)
local pool, credit, queue, count, wait = L.Pool.base, 0, 0, 0, 0
local ins, bonus, front, side, balls, lost, draws, sum, most = 0, 0, 0, 0, 0, 0, 0, 0, 0
local gaps, lastDraw = {}, 0

local function aim()
    if A.mode == 'mix' then return rnd() * 0.3 - 0.15, 0.03 + rnd() * 0.15 end
    if A.mode == 'chase' then
        local b
        for _, o in ipairs(st.balls) do if not b or o.y > b.y then b = o end end
        if b then return b.x, b.y - F.Geo.ball - 0.012 end
    end
    return A.x, A.v
end

-- 1 回の抽選の平均の枚数。ジャックポットの積み立ては、抽選 1 回までに入る枚数から決まる
local perDraw = 45
local function ev()
    local p = A.scale / L.Odds.jackpot
    local grow, avg, left, k = perDraw / L.Pool.per, 0, 1, 0
    while left > 1e-6 do
        k = k + 1
        avg, left = avg + left * p * math.min(L.Pool.base + grow * k, L.Pool.max), left * (1 - p)
    end
    return A.scale * (L.Coins.small / L.Odds.small + L.Coins.mid / L.Odds.mid) + p * avg, avg
end

local warm = F.Geo.period * 40
local steps = warm + F.Geo.period * A.cyc
local cpu = now()
for i = 1, steps do
    if i == warm then ins, bonus, front, side, balls, lost, draws, gaps = 0, 0, 0, 0, 0, 0, 0, {} end
    if A.mode ~= 'idle' and i % A.gap == 0 and #st.coins < F.MAX_COINS and F.pusherAt(st.t + F.THROW_STEPS) < A.phase then
        local ax, av = aim()
        local x, y, len = F.throw(ax, av, rnd(), rnd())
        F.drop(st, st.t + len, x, y)
        ins, credit = ins + 1, credit + 1
        if credit >= L.Pool.per then credit, pool = 0, math.min(pool + 1, L.Pool.max) end
    end
    local have = #st.balls
    for _, a in ipairs(st.air) do if a.ball then have = have + 1 end end
    wait = have < L.Balls and wait + 1 or 0
    if wait >= L.Refill then
        wait = 0
        local x, y = F.ballSpot(rnd(), rnd())
        F.drop(st, st.t + F.BALL_STEPS, x, y, nil, 1)
    end
    if queue >= 1 and i % 4 == 0 and #st.coins + #st.air < F.MAX_COINS then
        queue, bonus = queue - 1, bonus + 1
        local x, y = F.bonusSpot(rnd(), rnd())
        F.drop(st, st.t + F.BONUS_STEPS, x, y)
    end
    local out = {}
    local a, b, c = F.step(st, out)
    for _, o in ipairs(out) do if o.ball and not o.front then lost = lost + 1 end end
    front, side, balls, sum = front + a, side + b, balls + c, sum + #st.coins
    for _ = 1, c do
        count = count + 1
        if count == L.Need then
            count, draws = 0, draws + 1
            gaps[#gaps + 1], lastDraw = (i - lastDraw) / F.HZ, i
            if draws > 3 then perDraw = ins / draws end
            if A.real == 1 then
                local kind = L.draw(1, rnd)
                if kind == 'jackpot' then queue, pool = queue + pool, L.Pool.base
                elseif kind then queue = queue + L.Coins[kind] end
            else
                queue = queue + ev()
            end
        end
    end
    if #st.coins > most then most = #st.coins end
end
cpu = (now() - cpu) / steps
local e, avg = ev()
table.sort(gaps)
print(('[%s] 払い出し率 %.1f%%  投入 %d 当たり %d 前 %d 横 %d 玉 %d（溝 %d） 抽選 %d回（%.0f枚に1回・間隔 最短%.0f 中央%.0f秒） 1回の平均 %.1f枚 JP平均 %.0f 枚数 平均%.0f 最大%d 1きざみ %.2fms')
    :format(ARGS, front / math.max(ins, 1) * 100, ins, bonus, front, side, balls, lost, draws, ins / math.max(draws, 1), gaps[1] or 0, gaps[(#gaps + 1) // 2] or 0, e, avg, sum / steps, most, cpu))
