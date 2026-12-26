-- コインプッシャーの払い出し率。node tests/pusher-run.js tests/pusher-rtp.lua aim=0 cyc=300 seed=1 scale=1
-- phase=（0〜107）を付けると、押し板の動きに合わせて投入する人になる（1 往復に n 枚。30 きざみおき）
-- 盤面は「前に落ちる割合」を実際に動かして測り、抽選の分は式で足す（ジャックポットは稀で、数えるだけではぶれるため）
load(ROOT_READ('shared/pusher_field.lua'))()
load(ROOT_READ('server/pusher_lottery.lua'))()
local F, L = PusherField, PusherLottery
local A = { aim = 0, cyc = 300, seed = 1, scale = 1, gap = 30, n = 3 }
for k, v in ARGS:gmatch('(%w+)=(%S+)') do A[k] = tonumber(v) end
for i = 1, 6 do L.Scale[i] = A.scale end
math.randomseed(A.seed)
local rnd = math.random
local function rolls() local r = {} for k = 1, F.Pegs.rows + 1 do r[k] = rnd() end return r end

-- チャッカー率
local hit, N = 0, 100000
for _ = 1, N do local _, _, _, g = F.pegPath(A.aim, rolls()) if g then hit = hit + 1 end end
local gate = hit / N

local st = F.fresh(150, 2000)
local pool, credit, queue = L.Pool.base, 0, 0
local ins, bonus, front, side, sum, most = 0, 0, 0, 0, 0, 0
local function insertAt(i)
    if not A.phase then return i % A.gap == 0 end
    local k = (st.t - A.phase) % F.Geo.period
    return k % A.gap == 0 and k // A.gap < A.n
end
local warm = F.Geo.period * 40
local steps = warm + F.Geo.period * A.cyc
for i = 1, steps do
    if i == warm then ins, bonus, front, side = 0, 0, 0, 0 end
    if insertAt(i) and #st.coins < F.MAX_COINS then
        local _, x, y, g = F.pegPath(A.aim, rolls())
        F.drop(st, st.t + F.pegSteps(), x, y)
        ins, credit = ins + 1, credit + 1
        if credit >= L.Pool.per then credit, pool = 0, math.min(pool + 1, L.Pool.max) end
        local kind = g and L.draw(1, rnd)
        if kind == 'jackpot' then queue, pool = queue + pool, L.Pool.base
        elseif kind then queue = queue + L.Coins[kind] end
    end
    if queue > 0 and i % 4 == 0 and #st.coins + #st.air < F.MAX_COINS then
        queue, bonus = queue - 1, bonus + 1
        local x, y = F.bonusSpot(rnd(), rnd())
        F.drop(st, st.t + F.BONUS_STEPS, x, y)
    end
    local a, b = F.step(st)
    front, side, sum = front + a, side + b, sum + #st.coins
    if #st.coins > most then most = #st.coins end
end
local rate = front / (front + side)

-- ジャックポットの平均の枚数: 1 回の抽選で当たる確率 p、抽選は 1 枚あたり gate 回
local function ev(scale)
    local p = scale / L.Odds.jackpot * gate -- 1 枚あたり
    local avg, left = 0, 1
    for k = 0, L.Pool.max - L.Pool.base do
        local q = k == L.Pool.max - L.Pool.base and 0 or (1 - p) ^ L.Pool.per
        avg, left = avg + left * (1 - q) * (L.Pool.base + k), left * q
    end
    return scale * (L.Coins.small / L.Odds.small + L.Coins.mid / L.Odds.mid + avg / L.Odds.jackpot), avg
end
local e, avg = ev(A.scale)
print(('%saim %.3f scale %.2f チャッカー %.1f%% 前に落ちる %.1f%% 投入 %d 当たり %d 前 %d 横 %d 枚数 平均%.0f 最大%d JP平均 %.0f 払い出し率 %.1f%%')
    :format(A.phase and ('位相 %d×%d '):format(A.phase, A.n) or '', A.aim, A.scale, gate * 100, rate * 100, ins, bonus, front, side, sum / steps, most, avg, rate * (1 + gate * e) * 100))
