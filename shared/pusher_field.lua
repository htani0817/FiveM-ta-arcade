-- ta-arcade のコインプッシャーの盤面。台の寸法と、コインの動きの計算
-- サーバーとクライアントが同じ計算をして、同じ結果になるように作ってある（サーバーが配るのは「いつ・どこへ落としたか」だけ）
--   ・きざみは 1/30 秒で固定。+ - * / と平方根だけを使う（三角関数は環境で最後の桁が変わる）
--   ・乱数は引かない。乱数が要る所はサーバーが引いて、drop の引数で渡す
-- コインは滑らせた分だけ動く（勢いは持たない）。重なりは「段」の番号で持つ
-- 座標: x は台の中央が 0・右が +、y は奥の壁が 0・手前が +（メートル）。台の模型との対応は Geo.back / Geo.top / Geo.bed
PusherField = {}
local F = PusherField

F.HZ = 30

-- 台の寸法（blender/build_pusher.py も同じ値で模型を作る。変えたら模型も作り直す）
F.Geo = {
    R = 0.019,           -- コインの半径
    T = 0.0030,          -- コインの厚み
    halfW = 0.28,        -- 盤面の幅の半分
    edge = 0.44,         -- 手前の端（ここを越えると払い出し）
    openFrom = 0.22,     -- 横の壁が切れて、溝になる所（ここから手前は、下の台の横が溝）
    sideX = 0.24,        -- 溝の内側のふち（コインの中心がここを越えると溝へ落ちる）
    pushMin = 0.155,     -- 押し板の先の位置（いちばん引いたとき・いちばん出たとき）
    pushMax = 0.235,
    period = 108,        -- 押し板の 1 往復（きざみの数。108 = 3.6 秒）
    back = 0.30,         -- 模型での奥の壁の y（模型の y = back - y）
    bed = 1.000,         -- 模型での下の台の高さ
    top = 1.032,         -- 模型での押し板の上面の高さ
}
local G = F.Geo
local R, D = G.R, G.R * 2
local D2 = D * D
local MAX_LAYER = 4
F.MAX_COINS = 300        -- これより多くは盤面に載せない（払い出しのコインは空くまで待つ）

-- 釘の並び（奥の壁）。奇数の段は半分ずらす
F.Pegs = { rows = 4, pitch = 0.080, top = 0.265, rowGap = 0.050, r = 0.004, exit = 0.045 }
-- チャッカー（入賞口）。中心の x と、入る幅の半分。中央には置かない（中央は前に落ちやすく、端寄りは抽選が多い）
F.Gates = { { x = -0.16, half = 0.036 }, { x = 0.16, half = 0.036 } }
F.AimMax = 0.22          -- 投入口を動かせる幅
F.ROW_STEPS = 5          -- 釘 1 段を落ちるのにかかるきざみ
F.FALL_STEPS = 6         -- 最後の段から押し板に着くまで
F.BONUS_STEPS = 16       -- 払い出し口から落ちるコインが着くまで

local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

-- 押し板の先の位置（t はきざみの番号）
function F.pusherAt(t)
    local u = (t % G.period) / G.period
    local s = u < 0.5 and u * 2.0 or 2.0 - u * 2.0
    s = s * s * (3.0 - 2.0 * s)
    return G.pushMin + (G.pushMax - G.pushMin) * s
end

-- 釘の間を落ちる道すじ。aim は投入口の x、rolls は 0〜1 の数（1 段に 1 つ ＋ 最後の y 用に 1 つ）
-- 戻り値: { {x, z}, ... }（段ごとの位置。z は押し板の上面からの高さ）、着く x、着く y、入ったチャッカーの番号（無ければ nil）
function F.pegPath(aim, rolls)
    local P = F.Pegs
    local x = clamp(aim, -F.AimMax, F.AimMax)
    local lim = G.halfW - R - 0.002
    local pts = { { x, P.top + 0.03 } }
    for row = 1, P.rows do
        local shift = (row % 2 == 0) and P.pitch / 2 or 0.0
        local k = math.floor((x - shift) / P.pitch + 0.5)
        local peg = shift + k * P.pitch
        local dx = x - peg
        local z = P.top - (row - 1) * P.rowGap
        if dx < R + P.r and dx > -(R + P.r) and peg < G.halfW and peg > -G.halfW then
            -- 釘に当たった。当たった側に寄りやすい
            local side = rolls[row] < 0.5 + dx / (R + P.r) * 0.45 and 1.0 or -1.0
            local spread = rolls[row] * 7.0
            spread = spread - math.floor(spread)
            x = peg + side * (R + P.r + 0.004 + spread * 0.018)
        end
        x = clamp(x, -lim, lim)
        pts[#pts + 1] = { x, z }
    end
    local gate
    for i, g in ipairs(F.Gates) do
        local d = x - g.x
        if d < g.half and d > -g.half then gate = i end
    end
    pts[#pts + 1] = { x, P.exit }
    return pts, x, R + 0.004 + rolls[P.rows + 1] * 0.030, gate
end

-- 当たりのコインが落ちる場所（奥の払い出し口から、押し板の奥寄りへ）。a, b は 0〜1 の数
function F.bonusSpot(a, b) return (a * 2.0 - 1.0) * 0.17, R + 0.004 + b * 0.060 end

function F.pegSteps() return (F.Pegs.rows + 1) * F.ROW_STEPS + F.FALL_STEPS end

---------------------------------------------------------------------------
-- 状態
---------------------------------------------------------------------------

-- coins の 1 枚: id・x・y・l（段。0 がいちばん下）・s（1 = 押し板の上、0 = 下の台）・vx, vy（直前のきざみで動いた量）
function F.new()
    return { t = 0, nextId = 1, coins = {}, air = {} }
end

-- コインを落とす。at きざみ目に (x, y) へ着く。view は見た目の道すじ用（計算には使わない）
function F.drop(st, at, x, y, view)
    local id = st.nextId
    st.nextId = id + 1
    st.air[#st.air + 1] = { id = id, at = at, x = x, y = y, view = view }
    return id
end

-- (x, y) に置いたときの段。しっかり重なるコインのうち、いちばん上の次
local function landLayer(st, x, y, s, skip)
    local l = 0
    local near = 2.4 * R * R -- 中心どうしがおよそ 1.55R より近ければ「載る」
    for i = 1, #st.coins do
        local c = st.coins[i]
        if c ~= skip and c.s == s and c.l >= l then
            local dx, dy = c.x - x, c.y - y
            if dx * dx + dy * dy < near then l = c.l + 1 end
        end
    end
    return l > MAX_LAYER and MAX_LAYER or l
end

-- 1 きざみ進める。out（省略可）に、落ちたコインを { id, x, y, front（true = 払い出し、false = 横の溝） } で足す
-- 戻り値: 払い出しの枚数、横に落ちた枚数
function F.step(st, out)
    local coins = st.coins
    local p0 = F.pusherAt(st.t)
    st.t = st.t + 1
    local t = st.t
    local p1 = F.pusherAt(t)
    local dp = p1 - p0
    local lim = G.halfW - R

    -- 着いたコインを盤面に載せる
    local air = st.air
    local k = 1
    while k <= #air do
        local a = air[k]
        if a.at <= t then
            table.remove(air, k)
            local s = a.y < p1 and 1 or 0
            coins[#coins + 1] = { id = a.id, x = a.x, y = a.y, l = landLayer(st, a.x, a.y, s), s = s, vx = 0.0, vy = 0.0 }
        else
            k = k + 1
        end
    end

    -- 押し板の上のコインは板と一緒に動く。上の段は、支えているコインの動きに付いていく（下の sup で決めた量）
    local n = #coins
    for i = 1, n do
        local c = coins[i]
        c.x0, c.y0 = c.x, c.y
        if c.l == 0 then
            if c.s == 1 then c.y = c.y + dp end
        else
            c.x = c.x + c.vx
            c.y = c.y + (c.s == 1 and dp or 0.0) + c.vy
        end
    end

    -- 奥から手前の順に並べる（ほとんど並んでいるので挿入ソート）
    for i = 2, n do
        local c = coins[i]
        local y = c.y
        local j = i - 1
        while j >= 1 and coins[j].y > y do
            coins[j + 1] = coins[j]
            j = j - 1
        end
        coins[j + 1] = c
    end

    -- 近い組を集める: 同じ段（押し合う）と、1 つ違いの段（支える）
    local pa, pb, np = {}, {}, 0
    local sa, sb, ns = {}, {}, 0
    local reach = D + 0.004
    for i = 1, n - 1 do
        local a = coins[i]
        local ax, ay, as, al = a.x, a.y, a.s, a.l
        for j = i + 1, n do
            local b = coins[j]
            if b.y - ay > reach then break end
            if b.s == as then
                local dx = b.x - ax
                if dx < reach and dx > -reach then
                    local dl = b.l - al
                    if dl == 0 then
                        np = np + 1
                        pa[np], pb[np] = a, b
                    elseif dl == 1 then
                        ns = ns + 1
                        sa[ns], sb[ns] = a, b -- a が b を支える
                    elseif dl == -1 then
                        ns = ns + 1
                        sa[ns], sb[ns] = b, a
                    end
                end
            end
        end
    end

    -- 押し合い。奥の 1 枚は壁や押し板に支えられているので、手前の 1 枚を大きく動かす
    local face = p1 + R
    for it = 1, 5 do
        for i = 1, n do
            local c = coins[i]
            if c.s == 1 then
                if c.y < R then c.y = R end
                if c.x > lim then c.x = lim elseif c.x < -lim then c.x = -lim end
            else
                if c.y < face then c.y = face end
                if c.y < G.openFrom then
                    if c.x > lim then c.x = lim elseif c.x < -lim then c.x = -lim end
                end
            end
        end
        for i = 1, np do
            local a, b = pa[i], pb[i]
            local dx, dy = b.x - a.x, b.y - a.y
            local d2 = dx * dx + dy * dy
            if d2 < D2 then
                local d = math.sqrt(d2)
                if d < 1e-6 then dx, dy, d = 0.0, 1.0, 1.0 end
                local over = (D - d) / d
                if over > 1.0 then over = 1.0 end
                a.x, a.y = a.x - dx * over * 0.15, a.y - dy * over * 0.15
                b.x, b.y = b.x + dx * over * 0.85, b.y + dy * over * 0.85
            end
        end
    end

    -- 支え: 上の段のコインごとに、下のコインの向きと動きを足し合わせる
    for i = 1, n do
        local c = coins[i]
        if c.l > 0 then c.n, c.ux, c.uy, c.mx, c.my, c.on = 0, 0.0, 0.0, 0.0, 0.0, false end
    end
    for i = 1, ns do
        local a, b = sa[i], sb[i]
        local dx, dy = b.x - a.x, b.y - a.y
        local d2 = dx * dx + dy * dy
        if d2 < D2 * 0.94 then
            local d = math.sqrt(d2)
            b.n = b.n + 1
            if d < R * 0.9 then b.on = true end
            if d > 1e-6 then b.ux, b.uy = b.ux + dx / d, b.uy + dy / d end
            b.mx, b.my = b.mx + a.x - a.x0, b.my + a.y - a.y0
        end
    end

    local front, side = 0, 0
    local w = 0
    for i = 1, n do
        local c = coins[i]
        local gone = false
        if c.s == 1 then
            if c.y > p1 then
                -- 押し板の先から下の台へ落ちる
                c.s = 0
                if c.y < p1 + R * 0.5 then c.y = p1 + R * 0.5 end
                c.l = landLayer(st, c.x, c.y, 0, c)
                c.n = nil
                c.vx, c.vy = 0.0, 0.0
            end
        elseif c.y > G.edge then
            front = front + 1
            gone = true
        elseif c.y > G.openFrom and (c.x > G.sideX or c.x < -G.sideX) then
            side = side + 1
            gone = true
        end
        if gone then
            if out then out[#out + 1] = { id = c.id, x = c.x, y = c.y, l = c.l, front = c.y > G.edge } end
        else
            if c.l > 0 and c.n then
                if c.n == 0 then
                    c.l = c.l - 1
                    c.vx, c.vy = 0.0, 0.0
                else
                    c.vx, c.vy = c.mx / c.n, c.my / c.n
                    if c.s == 1 then c.vy = c.vy - dp end -- 押し板の上では、板に対する滑りだけを持つ
                    if not c.on then
                        -- 片側だけで支えられているコインは、外へ滑り落ちる
                        local ul = math.sqrt(c.ux * c.ux + c.uy * c.uy)
                        if ul > c.n * 0.72 then
                            c.vx, c.vy = c.vx + c.ux / ul * 0.0016, c.vy + c.uy / ul * 0.0016
                        end
                    end
                end
            end
            w = w + 1
            coins[w] = c
        end
    end
    for i = n, w + 1, -1 do coins[i] = nil end
    return front, side
end

-- 照合用の値。サーバーと違えば、盤面を取り直す
function F.hash(st)
    local h = st.t + 0.0
    for i = 1, #st.coins do
        local c = st.coins[i]
        h = (h * 31.0 + math.floor(c.x * 1e7) + 0.0) % 2147483647.0
        h = (h * 31.0 + math.floor(c.y * 1e7) + c.l * 7.0 + c.s + 0.0) % 2147483647.0
    end
    return h
end

---------------------------------------------------------------------------
-- 落とすコイン（view は通信用の整数の並び。サーバーが作り、全員が同じ計算で場所に直す）
--   投入: { 投入口の x（0.1mm）, 乱数 0〜9999 が rows + 1 個 }、当たりのコイン: { 乱数, 乱数 }
---------------------------------------------------------------------------

function F.isBonus(view) return #view == 2 end

-- 戻り値: 着く x、着く y、チャッカーの番号（無ければ nil）、道すじ（当たりのコインは nil）
function F.place(view)
    if F.isBonus(view) then
        local x, y = F.bonusSpot(view[1] / 10000.0, view[2] / 10000.0)
        return x, y
    end
    local rolls = {}
    for i = 1, F.Pegs.rows + 1 do rolls[i] = view[i + 1] / 10000.0 end
    local pts, x, y, gate = F.pegPath(view[1] / 10000.0, rolls)
    return x, y, gate, pts
end

-- 投入してから着くまでのきざみ
function F.airSteps(view) return F.isBonus(view) and F.BONUS_STEPS or F.pegSteps() end

---------------------------------------------------------------------------
-- 盤面の受け渡し（並びの順も計算の結果に効くので、そのまま渡す）
---------------------------------------------------------------------------

-- 1 枚ぶん: 番号・段・面・位置・動き。小数は桁を落とさず 8 バイトのまま入れる（途中で丸まると計算がずれる）
local COIN = '<I4BBdddd'

function F.pack(st)
    local c, a = {}, {}
    for i = 1, #st.coins do
        local v = st.coins[i]
        c[i] = string.pack(COIN, v.id, v.l, v.s, v.x, v.y, v.vx, v.vy)
    end
    for i = 1, #st.air do
        local v = st.air[i]
        a[i] = { v.id, v.at, v.view }
    end
    return { t = st.t, n = st.nextId, c = table.concat(c), a = a }
end

function F.unpack(d)
    local st = { t = d.t, nextId = d.n, coins = {}, air = {} }
    local pos = 1
    while pos <= #d.c do
        local id, l, s, x, y, vx, vy
        id, l, s, x, y, vx, vy, pos = string.unpack(COIN, d.c, pos)
        st.coins[#st.coins + 1] = { id = id, x = x, y = y, l = l, s = s, vx = vx, vy = vy }
    end
    for i, v in ipairs(d.a) do
        local x, y = F.place(v[3])
        st.air[i] = { id = v[1], at = v[2], x = x, y = y, view = v[3] }
    end
    return st
end

-- DB に残す形: 0.1mm の整数を 1 列に並べる（x, y, 段＋面×10）。空中のコインは含まない
function F.freeze(st)
    local out = {}
    for i = 1, #st.coins do
        local c = st.coins[i]
        out[#out + 1] = math.floor(c.x * 10000 + 0.5)
        out[#out + 1] = math.floor(c.y * 10000 + 0.5)
        out[#out + 1] = c.l + c.s * 10
    end
    return { p = st.t % G.period, c = out }
end

-- freeze の逆。形がおかしければ nil
function F.thaw(d)
    if type(d) ~= 'table' or type(d.c) ~= 'table' or type(d.p) ~= 'number' then return nil end
    local st = F.new()
    st.t = math.floor(d.p)
    for i = 1, #d.c - 2, 3 do
        local x, y, k = tonumber(d.c[i]), tonumber(d.c[i + 1]), tonumber(d.c[i + 2])
        if not (x and y and k) then return nil end
        x, y, k = clamp(x / 10000.0, -G.halfW, G.halfW), clamp(y / 10000.0, 0.0, G.edge), math.floor(k)
        st.coins[#st.coins + 1] = { id = st.nextId, x = x, y = y, l = k % 10, s = k // 10 >= 1 and 1 or 0, vx = 0.0, vy = 0.0 }
        st.nextId = st.nextId + 1
    end
    return st
end

-- 最初の盤面。乱数は決まった式で作るので、いつも同じ形になる（模型の「コインの山」もこれから作る）
function F.fresh(count, settle)
    local st = F.new()
    local seed = 20261226.0
    local function rnd()
        seed = (seed * 16807.0) % 2147483647.0
        return seed / 2147483647.0
    end
    -- 台の上に重ならないように散らしてから、しばらく動かしてならす
    local placed, tries = 0, 0
    while placed < count and tries < count * 60 do
        tries = tries + 1
        local x = (rnd() * 2.0 - 1.0) * (G.halfW - R)
        local y = R + rnd() * (G.edge - 2.0 * R)
        local p = F.pusherAt(0)
        local s = y < p and 1 or 0
        if landLayer(st, x, y, s) == 0 then
            st.coins[#st.coins + 1] = { id = st.nextId, x = x, y = y, l = 0, s = s, vx = 0.0, vy = 0.0 }
            st.nextId = st.nextId + 1
            placed = placed + 1
        end
    end
    for i = 1, settle do
        if i % 12 == 0 and i < settle - G.period then
            F.drop(st, st.t + 1, (rnd() * 2.0 - 1.0) * (G.halfW - R), R + 0.004 + rnd() * 0.05)
        end
        F.step(st)
    end
    while st.t % G.period ~= 0 do F.step(st) end
    return st
end
