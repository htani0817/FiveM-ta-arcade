-- ta-arcade のコインプッシャーの盤面。台の寸法と、コインの動きの計算
-- サーバーとクライアントが同じ計算をして、同じ結果になるように作ってある（サーバーが配るのは「いつ・どこへ落としたか」だけ）
--   ・きざみは 1/30 秒で固定。+ - * / と平方根だけを使う（三角関数は環境で最後の桁が変わる）
--   ・乱数は引かない。乱数が要る所はサーバーが引いて、drop の引数で渡す
-- コインは滑らせた分だけ動く（勢いは持たない）。重なりは「段」の番号で持つ
-- 玉はコインに紛れて前へ運ばれる大きい玉。手前に落とした数で抽選する（数えるのはサーバー）。いつも面に接していて、どの段のコインとも押し合う
-- 座標: x は台の中央が 0・右が +、y は奥の壁が 0・手前が +（メートル）。台の模型との対応は Geo.back / Geo.top / Geo.bed
PusherField = {}
local F = PusherField

F.HZ = 30

-- 台の寸法（blender/build_pusher.py も同じ値で模型を作る。変えたら模型も作り直す）
F.Geo = {
    R = 0.019,           -- コインの半径
    T = 0.0040,          -- コインの厚み
    ball = 0.026,        -- 玉の半径
    halfW = 0.28,        -- 盤面の幅の半分
    edge = 0.44,         -- 手前の端（ここを越えると払い出し）
    openFrom = 0.22,     -- 横の壁が切れて、溝になる所（ここから手前は、下の台の横が溝）
    sideX = 0.212,       -- 溝の内側のふち（コインの中心がここを越えると溝へ落ちる）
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
local MAX_LAYER = 1      -- 積み重なる段の上限（0 から数える。押し板の上も下の台も同じ）
                         -- これより上に載るコインは、同じ段のコインを押しのけて入る（高く積むと、空いた床の横に固まって見える）
F.MAX_COINS = 300        -- これより多くは盤面に載せない（払い出しのコインは空くまで待つ）

-- 投げる狙い (x, v)。盤面と奥の壁を、ひと続きの 1 枚の面とみなす
--   v が 0 以上: 盤面の上の y（押し板の上でも、下の台でもよい）
--   v が負     : 奥の壁。-v が押し板の上面からの高さ（壁に当たって、すぐ下の押し板へ落ちる）
F.Aim = { x = 0.28 - 0.019 - 0.002, wall = 0.54, near = 0.32 }
F.SCATTER = 0.035        -- 狙いからのずれの最大（真ん中ほど出やすい。平均で約 1.2cm）
F.THROW_STEPS = 15       -- 投げてから、狙った所に着くまでのきざみ（0.5 秒）
F.BONUS_STEPS = 16       -- 払い出し口から落ちるコインが着くまで
F.BALL_STEPS = 20        -- 払い出し口から落ちる玉が着くまで
F.BALL_COLORS = 3        -- 玉の色の数（計算には効かない。見た目だけ）

local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

-- 押し板の先の位置（t はきざみの番号）
function F.pusherAt(t)
    local u = (t % G.period) / G.period
    local s = u < 0.5 and u * 2.0 or 2.0 - u * 2.0
    s = s * s * (3.0 - 2.0 * s)
    return G.pushMin + (G.pushMax - G.pushMin) * s
end

-- 狙いを、投げられる範囲に収める
function F.clampAim(x, v) return clamp(x, -F.Aim.x, F.Aim.x), clamp(v, -F.Aim.wall, F.Aim.near) end

-- 0〜1 の数を、真ん中ほど出やすい -1〜1 の数にする
local function centered(r)
    local u = r * 2.0 - 1.0
    if u < 0.0 then return math.sqrt(1.0 + u) - 1.0 end
    return 1.0 - math.sqrt(1.0 - u)
end

-- 投げたコインの行き先。(ax, av) は狙い、r1, r2 は 0〜1 の数
-- 戻り値: 着く x、着く y、着くまでのきざみ、最初に当たる所の x と v
function F.throw(ax, av, r1, r2)
    local hx, hv = F.clampAim(ax + centered(r1) * F.SCATTER, av + centered(r2) * F.SCATTER)
    if hv >= 0.0 then return hx, hv < R and R or hv, F.THROW_STEPS, hx, hv end
    -- 奥の壁に当たった
    -- 跳ね返りの強さは、乱数の下の桁から作る
    local k = r1 * 13.0 + r2 * 7.0
    k = k - math.floor(k)
    return hx, R + 0.004 + k * 0.034, F.THROW_STEPS + 2 + math.floor(math.sqrt(-hv) * 14.0), hx, hv
end

-- 当たりのコインが落ちる場所（奥の払い出し口から、押し板の奥寄りへ）。a, b は 0〜1 の数
function F.bonusSpot(a, b) return (a * 2.0 - 1.0) * 0.17, R + 0.004 + b * 0.060 end

-- 玉が落ちる場所（同じ払い出し口から）
function F.ballSpot(a, b) return (a * 2.0 - 1.0) * 0.15, G.ball + 0.004 + b * 0.050 end

---------------------------------------------------------------------------
-- 状態
---------------------------------------------------------------------------

-- coins の 1 枚: id・x・y・l（段。0 がいちばん下）・s（1 = 押し板の上、0 = 下の台）・vx, vy（直前のきざみで動いた量）
-- balls の 1 個: id・x・y・s・c（色 1〜）
function F.new()
    return { t = 0, nextId = 1, coins = {}, balls = {}, air = {} }
end

-- コイン（ball に色の番号を渡すと玉）を落とす。at きざみ目に (x, y) へ着く。view は見た目の道すじ用（計算には使わない）
function F.drop(st, at, x, y, view, ball)
    local id = st.nextId
    st.nextId = id + 1
    st.air[#st.air + 1] = { id = id, at = at, x = x, y = y, view = view, ball = ball }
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

-- 玉とコインが触れる距離（段ごと）。玉は丸いので、上の段ほど太い所に当たる
local touch = {}
for l = 0, MAX_LAYER do
    local h = G.ball - (l + 1) * G.T
    if h < 0.0 then h = 0.0 end
    touch[l] = R + math.sqrt(G.ball * G.ball - h * h)
end
local PUSH = 0.0008      -- 玉とコインが 1 回の押し合いで動く量の上限（玉が落ちた所のコインが飛び退かず、ゆっくり沈む）
local CARRY = 2.0         -- 玉がまわりのコインに乗って運ばれる速さ（コインの動きの何倍か。コインが動かなければ玉も動かない）
local B2 = G.ball * 2

-- 投げたコインが玉の上に着くときは、玉の外へずらす（玉を直接はじいて前へ飛ばすことはできない）
local function besideBall(st, x, y)
    for i = 1, #st.balls do
        local b = st.balls[i]
        local dx, dy = x - b.x, y - b.y
        local d2 = dx * dx + dy * dy
        if d2 < touch[0] * touch[0] then
            local d = math.sqrt(d2)
            if d < 1e-6 then dx, dy, d = 0.0, -1.0, 1.0 end
            x, y = b.x + dx / d * touch[0], b.y + dy / d * touch[0]
        end
    end
    local lim = G.halfW - R
    return clamp(x, -lim, lim), y < R and R or y
end

-- 組を集める表。1 きざみごとに作り直すとごみが増えるので、使い回す（使うのは np・ns 個目まで）
local pa, pb, sa, sb = {}, {}, {}, {}
local ba, bc = {}, {}    -- 玉とコイン

-- 1 きざみ進める。out（省略可）に、落ちたコインを { id, x, y, front（true = 手前、false = 横の溝）, ball（玉なら色） } で足す
-- 戻り値: 手前に落ちたコインの枚数、横に落ちたコインの枚数、手前に落ちた玉の数
function F.step(st, out)
    local coins, balls = st.coins, st.balls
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
            if a.ball then
                balls[#balls + 1] = { id = a.id, x = a.x, y = a.y, s = a.y < p1 and 1 or 0, c = a.ball }
            else
                local x, y = besideBall(st, a.x, a.y)
                local s = y < p1 and 1 or 0
                coins[#coins + 1] = { id = a.id, x = x, y = y, l = landLayer(st, x, y, s), s = s, vx = 0.0, vy = 0.0 }
            end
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

    local m = #balls
    for i = 1, m do
        local b = balls[i]
        b.x0, b.y0 = b.x, b.y
        if b.s == 1 then b.y = b.y + dp end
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
    local np, ns = 0, 0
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

    -- 玉のまわりのコイン
    local nb = 0
    local breach = touch[MAX_LAYER] + 0.004
    for i = 1, m do
        local b = balls[i]
        for j = 1, n do
            local c = coins[j]
            local dy = c.y - b.y
            if dy > breach then break end
            if dy > -breach and c.s == b.s then
                local dx = c.x - b.x
                if dx < breach and dx > -breach then
                    nb = nb + 1
                    ba[nb], bc[nb] = b, c
                end
            end
        end
    end

    -- 押し合い。奥の 1 枚は壁や押し板に支えられているので、手前の 1 枚を大きく動かす
    local face = p1 + R
    local bface, blim = p1 + G.ball, G.halfW - G.ball
    for it = 1, 5 do
        for i = 1, m do
            local b = balls[i]
            local lo = b.s == 1 and G.ball or bface
            if b.y < lo then b.y = lo end
            if b.s == 1 or b.y < G.openFrom then
                if b.x > blim then b.x = blim elseif b.x < -blim then b.x = -blim end
            end
            for j = i + 1, m do
                local o = balls[j]
                local dx, dy = o.x - b.x, o.y - b.y
                local d2 = dx * dx + dy * dy
                if o.s == b.s and d2 < B2 * B2 then
                    local d = math.sqrt(d2)
                    if d < 1e-6 then dx, dy, d = 1.0, 0.0, 1.0 end
                    local over = (B2 - d) * 0.5
                    if over > PUSH then over = PUSH end
                    over = over / d
                    b.x, b.y = b.x - dx * over, b.y - dy * over
                    o.x, o.y = o.x + dx * over, o.y + dy * over
                end
            end
        end
        for i = 1, nb do
            local b, c = ba[i], bc[i]
            local dx, dy = c.x - b.x, c.y - b.y
            local reachB = touch[c.l]
            local d2 = dx * dx + dy * dy
            if d2 < reachB * reachB then
                local d = math.sqrt(d2)
                if d < 1e-6 then dx, dy, d = 0.0, 1.0, 1.0 end
                local over = reachB - d
                if over > PUSH then over = PUSH end
                over = over / d
                local kb = dy > 0.0 and 0.15 or 0.85 -- 手前にあるほうが大きく動く
                b.x, b.y = b.x - dx * over * kb, b.y - dy * over * kb
                c.x, c.y = c.x + dx * over * (1.0 - kb), c.y + dy * over * (1.0 - kb)
            end
        end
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

    -- 玉は、触れているコインの動きの平均に乗って前へ運ばれる
    for i = 1, m do balls[i].n, balls[i].mx, balls[i].my = 0, 0.0, 0.0 end
    for i = 1, nb do
        local b, c = ba[i], bc[i]
        local dx, dy, d = c.x - b.x, c.y - b.y, touch[c.l] + 0.003
        if c.s == b.s and dx * dx + dy * dy < d * d then
            b.n = b.n + 1
            b.mx, b.my = b.mx + c.x - c.x0, b.my + c.y - c.y0 - (b.s == 1 and dp or 0.0)
        end
    end

    local fell = 0
    w = 0
    for i = 1, m do
        local b = balls[i]
        local gone = false
        if b.n > 0 and b.my > 0.0 then
            b.x, b.y = b.x + b.mx / b.n, b.y + b.my / b.n * CARRY
        end
        if b.s == 1 then
            if b.y > p1 then
                b.s = 0
                if b.y < p1 + G.ball * 0.5 then b.y = p1 + G.ball * 0.5 end
            end
        elseif b.y > G.edge then
            fell = fell + 1
            gone = true
        elseif b.y > G.openFrom and (b.x > G.sideX or b.x < -G.sideX) then
            gone = true
        end
        if gone then
            if out then out[#out + 1] = { id = b.id, x = b.x, y = b.y, l = 0, front = b.y > G.edge, ball = b.c } end
        else
            w = w + 1
            balls[w] = b
        end
    end
    for i = m, w + 1, -1 do balls[i] = nil end
    return front, side, fell
end

-- 照合用の値。サーバーと違えば、盤面を取り直す
function F.hash(st)
    local h = st.t + 0.0
    for i = 1, #st.coins do
        local c = st.coins[i]
        h = (h * 31.0 + math.floor(c.x * 1e7) + 0.0) % 2147483647.0
        h = (h * 31.0 + math.floor(c.y * 1e7) + c.l * 7.0 + c.s + 0.0) % 2147483647.0
    end
    for i = 1, #st.balls do
        local b = st.balls[i]
        h = (h * 31.0 + math.floor(b.x * 1e7) + 0.0) % 2147483647.0
        h = (h * 31.0 + math.floor(b.y * 1e7) + b.s + 0.0) % 2147483647.0
    end
    return h
end

---------------------------------------------------------------------------
-- 落とすコイン（view は通信用の整数の並び。サーバーが作り、全員が同じ計算で場所に直す）
--   投げたコイン: { 狙いの x, 狙いの v（どちらも 0.1mm）, 乱数, 乱数（0〜9999） }、当たりのコイン: { 乱数, 乱数 }、玉: { 乱数, 乱数, 色 }
---------------------------------------------------------------------------

function F.isBonus(view) return #view < 4 end -- 台の払い出し口から落ちる物（当たりのコインか玉）
function F.isBall(view) return #view == 3 end

-- 戻り値: 着く x、着く y、着くまでのきざみ、最初に当たる所の x と v（払い出し口から落ちる物は nil）
function F.place(view)
    if F.isBonus(view) then
        local ball = F.isBall(view)
        local x, y = (ball and F.ballSpot or F.bonusSpot)(view[1] / 10000.0, view[2] / 10000.0)
        return x, y, ball and F.BALL_STEPS or F.BONUS_STEPS
    end
    return F.throw(view[1] / 10000.0, view[2] / 10000.0, view[3] / 10000.0, view[4] / 10000.0)
end

---------------------------------------------------------------------------
-- 盤面の受け渡し（並びの順も計算の結果に効くので、そのまま渡す）
---------------------------------------------------------------------------

-- 1 枚ぶん: 番号・段・面・位置・動き。小数は桁を落とさず 8 バイトのまま入れる（途中で丸まると計算がずれる）
local COIN = '<I4BBdddd'
local BALL = '<I4BBdd'     -- 玉: 番号・色・面・位置

function F.pack(st)
    local c, b, a = {}, {}, {}
    for i = 1, #st.coins do
        local v = st.coins[i]
        c[i] = string.pack(COIN, v.id, v.l, v.s, v.x, v.y, v.vx, v.vy)
    end
    for i = 1, #st.balls do
        local v = st.balls[i]
        b[i] = string.pack(BALL, v.id, v.c, v.s, v.x, v.y)
    end
    for i = 1, #st.air do
        local v = st.air[i]
        a[i] = { v.id, v.at, v.view }
    end
    return { t = st.t, n = st.nextId, c = table.concat(c), b = table.concat(b), a = a }
end

function F.unpack(d)
    local st = { t = d.t, nextId = d.n, coins = {}, balls = {}, air = {} }
    local pos = 1
    while pos <= #d.c do
        local id, l, s, x, y, vx, vy
        id, l, s, x, y, vx, vy, pos = string.unpack(COIN, d.c, pos)
        st.coins[#st.coins + 1] = { id = id, x = x, y = y, l = l, s = s, vx = vx, vy = vy }
    end
    pos = 1
    while pos <= #d.b do
        local id, c, s, x, y
        id, c, s, x, y, pos = string.unpack(BALL, d.b, pos)
        st.balls[#st.balls + 1] = { id = id, x = x, y = y, s = s, c = c }
    end
    for i, v in ipairs(d.a) do
        local x, y = F.place(v[3])
        st.air[i] = { id = v[1], at = v[2], x = x, y = y, view = v[3], ball = F.isBall(v[3]) and v[3][3] or nil }
    end
    return st
end

-- DB に残す形: 0.1mm の整数を 1 列に並べる（x, y, 段＋面×10）。玉は別の列（x, y, 色＋面×10）。空中の物は含まない
function F.freeze(st)
    local out = {}
    for i = 1, #st.coins do
        local c = st.coins[i]
        out[#out + 1] = math.floor(c.x * 10000 + 0.5)
        out[#out + 1] = math.floor(c.y * 10000 + 0.5)
        out[#out + 1] = c.l + c.s * 10
    end
    local balls = {}
    for i = 1, #st.balls do
        local b = st.balls[i]
        balls[#balls + 1] = math.floor(b.x * 10000 + 0.5)
        balls[#balls + 1] = math.floor(b.y * 10000 + 0.5)
        balls[#balls + 1] = b.c + b.s * 10
    end
    return { p = st.t % G.period, c = out, b = balls }
end

-- freeze の逆。形がおかしければ nil。玉の列が無い 3.4.0 までの盤面も nil（5 段まで積んでいたので、そのまま読むとあふれる）
function F.thaw(d)
    if type(d) ~= 'table' or type(d.c) ~= 'table' or type(d.b) ~= 'table' or type(d.p) ~= 'number' then return nil end
    local st = F.new()
    st.t = math.floor(d.p)
    for i = 1, #d.c - 2, 3 do
        local x, y, k = tonumber(d.c[i]), tonumber(d.c[i + 1]), tonumber(d.c[i + 2])
        if not (x and y and k) then return nil end
        x, y, k = clamp(x / 10000.0, -G.halfW, G.halfW), clamp(y / 10000.0, 0.0, G.edge), math.floor(k)
        st.coins[#st.coins + 1] = { id = st.nextId, x = x, y = y, l = math.min(k % 10, MAX_LAYER), s = k // 10 >= 1 and 1 or 0, vx = 0.0, vy = 0.0 }
        st.nextId = st.nextId + 1
    end
    for i = 1, #d.b - 2, 3 do
        local x, y, k = tonumber(d.b[i]), tonumber(d.b[i + 1]), tonumber(d.b[i + 2])
        if not (x and y and k) then return nil end
        x, y, k = clamp(x / 10000.0, -G.halfW, G.halfW), clamp(y / 10000.0, 0.0, G.edge), math.floor(k)
        st.balls[#st.balls + 1] = { id = st.nextId, x = x, y = y, s = k // 10 >= 1 and 1 or 0, c = clamp(k % 10, 1, F.BALL_COLORS) }
        st.nextId = st.nextId + 1
    end
    return st
end

-- 最初の盤面。乱数は決まった式で作るので、いつも同じ形になる（模型の「コインの山」もこれから作る）
function F.fresh(count, settle, balls)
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
    for i = 1, balls or 0 do
        st.balls[i] = { id = st.nextId, x = ((i * 2 - 1) / balls - 1.0) * 0.17, y = 0.05 + (i * 3 % balls) / balls * 0.28, s = 0, c = (i - 1) % F.BALL_COLORS + 1 }
        st.nextId = st.nextId + 1
        if st.balls[i].y < F.pusherAt(0) then st.balls[i].s = 1 end
    end
    for i = 1, settle do
        if i % 12 == 0 and i < settle - G.period then
            F.drop(st, st.t + 1, (rnd() * 2.0 - 1.0) * (G.halfW - R), R + 0.004 + rnd() * 0.05)
        end
        if balls and #st.balls < balls and #st.air == 0 then
            local x, y = F.ballSpot(rnd(), rnd())
            F.drop(st, st.t + 1, x, y, nil, i % F.BALL_COLORS + 1)
        end
        F.step(st)
    end
    while st.t % G.period ~= 0 do F.step(st) end
    return st
end
