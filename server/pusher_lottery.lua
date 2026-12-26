-- ta-arcade のコインプッシャーの抽選（サーバーだけで使う）
-- コインに紛れた玉を手前へ L.Need 個落とすたびに 1 回引く。当たると、決まった枚数のコインが盤面に降る（持ち枚数に直接は入らない）
PusherLottery = {}
local L = PusherLottery

L.Balls = 5      -- 盤面にいつもある玉の数。落ちた分は奥の払い出し口から足す
L.Need = 3       -- 抽選 1 回に要る玉の数（横の溝に落ちた玉は数えない）
L.Refill = 60    -- 玉が減ってから足すまでのきざみ（2 秒）

L.Coins = { small = 15, mid = 50 }                -- 降ってくる枚数（ジャックポットは積み立ての枚数）
L.Odds = { small = 3, mid = 12, jackpot = 60 }    -- 1/n（設定の倍率を掛ける前）
L.Pool = { base = 100, per = 20, max = 300 }      -- ジャックポットの積み立て: 初めの枚数・何枚入れるごとに 1 枚増えるか・上限
-- 設定 1〜6 の当たりやすさの倍率（払い出し率は README の表。tests/pusher-rtp.lua で測る）
L.Scale = { 0.50, 0.66, 0.80, 0.94, 1.07, 1.20 }

-- 1 回引く。rnd は 0 以上 1 未満を返す関数。戻り値: 'jackpot' | 'mid' | 'small' | nil
function L.draw(setting, rnd)
    local k = L.Scale[setting] or L.Scale[1]
    local v = rnd()
    for _, kind in ipairs({ 'jackpot', 'mid', 'small' }) do
        local p = k / L.Odds[kind]
        if v < p then return kind end
        v = v - p
    end
    return nil
end

-- 表示する 3 桁。777 = ジャックポット、333 と 555 = 中当たり、ほかのゾロ目 = 小当たり
function L.digits(kind, rnd)
    local function pick(t) return t[math.floor(rnd() * #t) + 1] end
    if kind == 'jackpot' then return { 7, 7, 7 } end
    if kind == 'mid' then local n = pick({ 3, 5 }) return { n, n, n } end
    if kind == 'small' then local n = pick({ 0, 1, 2, 4, 6, 8, 9 }) return { n, n, n } end
    local a, b, c = math.floor(rnd() * 10), math.floor(rnd() * 10), math.floor(rnd() * 10)
    if rnd() < 0.10 then b = a end -- リーチ
    if a == b and b == c then c = (c + 1 + math.floor(rnd() * 9)) % 10 end
    return { a, b, c }
end
