Config = {}

---------------------------------------------------------------------------
-- ta-arcade 共通
---------------------------------------------------------------------------

-- 管理者の権限（permissions.cfg に add_ace group.admin taArcade.admin allow）
Config.AdminAce = 'taArcade.admin'
-- 管理画面を開くコマンド
Config.AdminCommand = 'arcadeadmin'

-- この距離より近い台だけ置く（メートル）
Config.SpawnDistance = 80.0
-- 遊べる距離（サーバーで確かめる）
Config.UseDistance = 3.0

-- 画面の大きさ（画面の高さに対する倍率）
Config.UiScale = 1.0

-- 置けるゲームの種類。ゲームを足すときはここに 1 つ足し、server/ と client/ にそのゲームの処理を書く
--   model / chair: stream/ のモデル、chairOffset: 台から見た椅子の位置（台の正面は台の -Y 側）
--   width: 「隣にそろえる」ときの台の間隔（メートル）
Config.Games = {
    slot = {
        label = 'スロット NEON SEVENS',
        model = `ta_slot_machine`,
        chair = `ta_pusher_chair`, -- 椅子はどのゲームも同じもの
        chairOffset = vec3(0.0, -0.98, 0.0),
        width = 0.66,
        settings = true, -- 設定 1〜6 がある
        defaultSetting = 1,
    },
    pachi = {
        label = 'パチンコ NOVA DROP',
        model = `ta_pachi_machine`,
        chair = `ta_pusher_chair`,
        chairOffset = vec3(0.0, -0.98, 0.0),
        width = 0.66,
        settings = true,
        defaultSetting = 1,
    },
    pusher = {
        label = 'コインプッシャー',
        model = `ta_pusher_machine`,
        chair = `ta_pusher_chair`,
        chairOffset = vec3(0.0, -1.02, 0.0),
        width = 0.90,
        settings = true,
        defaultSetting = 1,
    },
    crane = {
        label = 'クレーンゲーム NEON CLAW',
        model = `ta_crane_machine`, -- 立って遊ぶので椅子は無い
        width = 1.10,
        settings = true, -- 設定 1〜6 はアームの握力
        defaultSetting = 3,
    },
}
Config.GameOrder = { 'slot', 'pachi', 'pusher', 'crane' }

---------------------------------------------------------------------------
-- スロット（slot）
---------------------------------------------------------------------------
Config.Slot = {}

-- お金（現金で直接遊ぶ）
Config.Slot.MedalPrice = 100000 -- メダル1枚の値段（円）。3枚掛けで1ゲーム 30万円（最低 BET）
Config.Slot.Bet = 3            -- 1ゲームに掛ける枚数
Config.Slot.MaxCredit = 50     -- 台にためておける枚数。超えた分はその場で現金で受け取る
Config.Slot.GameWait = 4100    -- 1ゲームの最短の間隔（ミリ秒）。サーバーでも確かめる

-- 台の設定（1〜6）。台を置くときに管理者が選ぶ。高いほど当たりやすい
Config.Slot.DefaultSetting = 1

-- 内部抽選（通常時）。数字は「何ゲームに1回」。設定ごとに書く
-- big_cherry / reg_cherry はチェリーとボーナスが同時に当たる（チェリーが揃い、ボーナスは次のゲームへ持ち越す）
-- 払い出しの割合の目安は README の表（tests/rtp.js で計算）
Config.Slot.Lottery = {
    [1] = { replay = 7.3, bell = 6.2, suika = 64, cherry = 40, big = 315, reg = 455, big_cherry = 1800, reg_cherry = 2400 },
    [2] = { replay = 7.3, bell = 6.1, suika = 64, cherry = 40, big = 300, reg = 420, big_cherry = 1700, reg_cherry = 2200 },
    [3] = { replay = 7.3, bell = 6.0, suika = 64, cherry = 40, big = 290, reg = 380, big_cherry = 1600, reg_cherry = 2000 },
    [4] = { replay = 7.3, bell = 5.9, suika = 60, cherry = 40, big = 275, reg = 340, big_cherry = 1500, reg_cherry = 1800 },
    [5] = { replay = 7.3, bell = 5.9, suika = 60, cherry = 38, big = 268, reg = 320, big_cherry = 1500, reg_cherry = 1700 },
    [6] = { replay = 7.3, bell = 5.8, suika = 56, cherry = 36, big = 255, reg = 290, big_cherry = 1400, reg_cherry = 1500 },
}

-- ボーナス。払い出しの合計が endPay 枚を超えたら終わる。毎ゲーム bellChance の確率でベル（15枚）
Config.Slot.Bonus = {
    big = { endPay = 252, bellChance = 0.92, label = 'BIG' },
    reg = { endPay = 96, bellChance = 0.92, label = 'REG' },
}

-- 告知ランプ。ボーナスが当たったゲームで、レバーを叩いた時に光らせる割合（残りは第3停止の後に光る）
Config.Slot.LampPreChance = 0.25

-- データカウンターに残すボーナスの履歴の数
Config.Slot.HistorySize = 10

-- 座った時の体の位置（台から見た位置）と、PROP_HUMAN_SEAT_CHAIR_MP_PLAYER の高さ合わせ
Config.Slot.SitOffset = vec3(0.0, -0.98, 0.65)
Config.Slot.SitScenario = 'PROP_HUMAN_SEAT_CHAIR_MP_PLAYER'
-- 立ったときに降りる位置（椅子の後ろ）
Config.Slot.StandOffset = vec3(0.0, -1.56, 0.0)

-- 遊んでいる間のカメラ。near = 台に寄る、wide = 台の全体を見る（V で切り替え）
Config.Slot.Camera = {
    near = { pos = vec3(0.0, -0.95, 1.42), look = vec3(0.0, -0.255, 1.09), fov = 50.0 },
    wide = { pos = vec3(0.0, -1.75, 1.45), look = vec3(0.0, -0.255, 1.08), fov = 50.0 },
}

-- 近くの台のリールや玉を動かす距離（メートル）。周りの人が遊んでいる台も、この距離から動いて見える
Config.Slot.WatchDistance = 12.0

-- 告知ランプが光っている台は周りの人からも光って見える（台から見た位置・色・強さ）
Config.Slot.LampLight = { offset = vec3(-0.214, -0.32, 1.03), color = { 255, 90, 160 }, range = 1.6, intensity = 6.0 }

---------------------------------------------------------------------------
-- パチンコ（pachi）
---------------------------------------------------------------------------
Config.Pachi = {}

-- お金（現金で直接遊ぶ）
Config.Pachi.BallPrice = 20000  -- 玉1個の値段（円）
Config.Pachi.LendUnit = 25      -- 持ち玉が無いときに現金から借りる数（25玉 = 50万円）
Config.Pachi.MaxBalls = 2500    -- 持ち玉の上限。超えた分はその場で現金で受け取る
Config.Pachi.ShotInterval = 600 -- 打ち出しの間隔（ミリ秒）。サーバーでも確かめる

-- 玉がどこへ行くかは、盤面（shared/pachi_board.lua）の釘の並びと物理計算（server/pachi_physics.lua）で決まる
-- ヘソに入る割合は、釘とハンドルの強さ（ストローク）から生まれる。割合を変えたいときは命釘の間隔（PachiBoard.hesoGap）を変える

-- 台の設定（1〜6）。高いほど当たりやすい
Config.Pachi.DefaultSetting = 1

-- 大当たりの確率。数字は「何回転に1回」。通常時は設定ごと、確変中は共通
-- 払い出しの割合の目安は README の表（tests/pachi-rtp.lua で計算）
Config.Pachi.HitChance = { [1] = 280, [2] = 271, [3] = 261, [4] = 251, [5] = 243, [6] = 235 }
Config.Pachi.HighChance = 40

-- 大当たりのうち確変（奇数の図柄）になる割合。残りは通常当たり（偶数の図柄）で、時短が付く
Config.Pachi.KakuhenRate = 0.5
Config.Pachi.JitanSpins = 100 -- 時短の回転数

-- 保留の上限
Config.Pachi.HoldMax = 4

-- 入賞口に入ったときの賞球
--   heso: ヘソ、denchu: 電チュー（確変・時短中だけ開く）、attacker: アタッカー（大当たり中だけ開く）、general: 一般入賞口
Config.Pachi.Pay = { heso = 3, denchu = 2, attacker = 15, general = 5 }

-- 大当たり。1ラウンドは、アタッカーに RoundCount 個目の玉が届くまで（閉じる前に届いた玉は、数を超えても入る）
-- Rounds は { ラウンド数, 割合 } の並び。ヘソで当たったときと電チューで当たったときで分ける
Config.Pachi.RoundCount = 9
Config.Pachi.Rounds = {
    heso = { { 4, 0.8 }, { 10, 0.2 } },
    denchu = { { 4, 0.6 }, { 10, 0.4 } },
}

-- 演出の割合
--   当たりの変動: hitFull = 全回転、hitSp = スーパーリーチ、残りはノーマルリーチ
--   ハズレの変動: missReach = リーチになる割合、そのうち missSp = スーパーリーチに進む割合
Config.Pachi.Stage = { hitFull = 0.04, hitSp = 0.62, missReach = 0.08, missSp = 0.18 }

-- 保留の色（先読み）。当たりの保留とハズレの保留が、赤・緑に変わる割合（残りは白）
Config.Pachi.Hot = { hitRed = 0.30, hitGreen = 0.35, missRed = 0.002, missGreen = 0.03 }

-- 時間（ミリ秒）
Config.Pachi.Time = {
    spin = 6000,          -- ハズレの変動
    spinShort = 3500,     -- 保留が2個以上あるときのハズレ
    spinSupport = 1800,   -- 確変・時短中のハズレ
    reach = 12000,        -- ノーマルリーチ
    reachSupport = 6000,
    sp = 26000,           -- スーパーリーチ
    spSupport = 13000,
    full = 18000,         -- 全回転
    fullSupport = 10000,
    hitTail = 4000,       -- 当たりのときに足す時間（図柄が揃ってからの祝い）
    fanfare = 2500,       -- 変動が終わってからアタッカーが開くまで
    roundGap = 1200,      -- ラウンドの間
    ending = 2500,        -- 大当たりが終わってから次の変動まで
}

-- データカウンターに残す大当たりの履歴の数
Config.Pachi.HistorySize = 10

-- 座った時の体の位置（台から見た位置）
Config.Pachi.SitOffset = vec3(0.0, -0.98, 0.65)
Config.Pachi.SitScenario = 'PROP_HUMAN_SEAT_CHAIR_MP_PLAYER'
-- 立ったときに降りる位置（椅子の後ろ）
Config.Pachi.StandOffset = vec3(0.0, -1.56, 0.0)

-- 遊んでいる間のカメラ。near = 台に寄る、wide = 台の全体を見る（V で切り替え）
Config.Pachi.Camera = {
    near = { pos = vec3(0.0, -0.95, 1.36), look = vec3(0.0, -0.255, 1.17), fov = 50.0 },
    wide = { pos = vec3(0.0, -1.75, 1.45), look = vec3(0.0, -0.255, 1.12), fov = 50.0 },
}

-- 近くの台のリールや玉を動かす距離（メートル）。周りの人が遊んでいる台も、この距離から動いて見える
Config.Pachi.WatchDistance = 12.0

-- 大当たり中・確変中・時短中の台は周りの人からも光って見える（台から見た位置・色・強さ）
Config.Pachi.LampLight = { offset = vec3(0.0, -0.45, 1.80), color = { 90, 190, 255 }, range = 1.8, intensity = 6.0 }

---------------------------------------------------------------------------
-- コインプッシャー（pusher）
---------------------------------------------------------------------------
Config.Pusher = {}

-- お金（現金で直接遊ぶ）
Config.Pusher.CoinPrice = 50000   -- コイン1枚の値段（円）
Config.Pusher.LendUnit = 10       -- 持ち枚数が無いときに現金から借りる数（10枚 = 50万円）
Config.Pusher.MaxCoins = 1000     -- 持ち枚数の上限。超えたら CashOutUnit 枚ぶん余裕ができるまで現金で受け取る
Config.Pusher.CashOutUnit = 100
Config.Pusher.DropInterval = 500  -- 投入の間隔（ミリ秒）。サーバーでも確かめる
Config.Pusher.IdleLimit = 180     -- これだけ投入が無ければ、精算して席を空ける（秒）

-- 盤面の寸法・投げられる範囲・玉の大きさは shared/pusher_field.lua（変えたら台の模型も作り直す）
-- 抽選に要る玉の数・台に置く玉の数・当たる割合・降ってくる枚数・ジャックポットの積み立ては server/pusher_lottery.lua
-- 払い出しの割合の目安は README の表（tests/pusher-rtp.lua で計算）

-- データカウンターに残す当たり（ジャックポットと中当たり）の数
Config.Pusher.HistorySize = 10

-- 近くの 1 台は、盤面のコインを 1 枚ずつ本物の位置に出す。その距離（メートル）。ほかの台は「コインの山」の模型を出す
Config.Pusher.WatchDistance = 12.0

-- 座る位置（台から見た位置。椅子の座面は床から 0.68m）と、座る動き・立ったときに降ろす場所（椅子の後ろ）
Config.Pusher.SitOffset = vec3(0.0, -1.02, 0.65)
Config.Pusher.SitScenario = 'PROP_HUMAN_SEAT_CHAIR_MP_PLAYER'
Config.Pusher.StandOffset = vec3(0.0, -1.60, 0.0)
-- 遊んでいる間のカメラ（台から見た位置・見る先・画角）。near が寄り（ガラスの内側）、wide が引き。V キーで切り替える
Config.Pusher.Camera = {
    near = { pos = vec3(0.0, -0.36, 1.62), look = vec3(0.0, 0.09, 1.185), fov = 75.0 },
    wide = { pos = vec3(0.0, -1.55, 1.62), look = vec3(0.0, 0.05, 1.32), fov = 52.0 },
}
-- コインを投げ始める場所（台から見た位置。寄りのカメラの右下で、画面の下の外・ガラスの内側）
Config.Pusher.ThrowFrom = vec3(0.070, -0.345, 1.400)
-- 照準の動く速さ。マウス（動かした量に掛ける）と、コントローラー（いっぱいに倒したとき、1 秒で動く画面の幅の割合）
Config.Pusher.AimSpeed = 0.055
Config.Pusher.AimPadSpeed = 0.45

-- ジャックポットの払い出し中の台は周りの人からも光って見える（台から見た位置・色・強さ）
Config.Pusher.LampLight = { offset = vec3(0.0, -0.45, 2.05), color = { 255, 170, 70 }, range = 2.4, intensity = 7.0 }

---------------------------------------------------------------------------
-- クレーンゲーム（crane）
---------------------------------------------------------------------------
Config.Crane = {}

-- 料金（現金）と景品は台ごとに管理画面（/arcadeadmin）で決める。ここは台を置いたときの料金（円）
Config.Crane.DefaultPrice = 100000

Config.Crane.MoveTime = 30   -- アームを動かせる時間（秒）。過ぎるとその場で下りる
Config.Crane.IdleLimit = 180 -- これだけ遊ばなければ、台の前から離れる（秒）
Config.Crane.HistorySize = 10 -- データに残す、取れた景品の数

-- 取れやすさ（設定ごとの握力）とカプセルの数・大きさは shared/crane_physics.lua の P.Grip・P.Geo
-- 確率での当たり外れは無い。狙いの正確さと、カプセルの重なり方の計算だけで決まる（目安は README の表）

-- 近くの台は、カプセルを 1 個ずつ本物の位置に出す。その距離（メートル）と台の数。ほかの台は動かないカプセルの模型を出す
Config.Crane.WatchDistance = 12.0
Config.Crane.WatchMax = 2

-- 立つ場所（台から見た位置。台の正面）と、立っている間の動き
Config.Crane.SitOffset = vec3(0.0, -0.98, 0.0)
Config.Crane.Stand = 'PROP_HUMAN_ATM'
Config.Crane.StandOffset = vec3(0.0, -1.05, 0.0)

-- 遊んでいる間のカメラ（台から見た位置・見る先・画角）。front = 正面、side = 横（右側。左は左右を反対にして使う）
-- Q・E で左右の横へ回り込み、マウスでその間の好きな所から覗き込める
Config.Crane.Camera = {
    front = { pos = vec3(0.0, -1.18, 1.52), look = vec3(0.0, 0.0, 1.16), fov = 50.0 },
    side = { pos = vec3(0.54, -0.02, 1.30), look = vec3(0.0, 0.0, 1.16), fov = 64.0 },
}
-- 覗き込みの速さ。マウス（動かした量に掛ける）と、コントローラー（いっぱいに倒したとき、正面から横まで行く速さ／秒）
Config.Crane.LookSpeed = 0.035
Config.Crane.LookPadSpeed = 1.1

-- 景品が取れた台は、しばらく周りの人からも光って見える（台から見た位置・色・強さ）と、その長さ（秒）
Config.Crane.LampLight = { offset = vec3(0.0, -0.50, 2.00), color = { 90, 220, 255 }, range = 2.2, intensity = 6.0 }
Config.Crane.LampTime = 8
