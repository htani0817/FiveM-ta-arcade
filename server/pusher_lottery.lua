-- ta-arcade のコインプッシャーの抽選（サーバーだけで使う）
-- チャッカーを通るたびに 1 回引く。当たると、決まった枚数のコインが盤面に降る（持ち枚数に直接は入らない）
PusherLottery = {}
local L = PusherLottery

L.Coins = { small = 8, mid = 25 }  -- 降ってくる枚数（ジャックポットは積み立ての枚数）
L.Odds = { small = 18, mid = 90, jackpot = 600 }  -- 1/n（設定の倍率を掛ける前）
L.Pool = { base = 100, per = 20, max = 300 }      -- ジャックポットの積み立て: 初めの枚数・何枚入れるごとに 1 枚増えるか・上限
-- 設定 1〜6 の当たりやすさの倍率。いちばん得な位置（チャッカーの内寄り、約 13.5cm）を狙い続けて 94・96・98・100・102・104% になる値（README の表。tests/pusher-rtp.lua で測る）
L.Scale = { 0.89, 0.96, 1.02, 1.09, 1.16, 1.23 }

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
