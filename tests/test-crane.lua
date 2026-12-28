-- クレーンゲーム（shared/crane_physics.lua・server/crane.lua・client/crane.lua）の通しテスト。1 = 管理者で遊ぶ人、2 = 見ている人、3 = ふつうの人
-- node tests/lua-run.js tests/test-crane.lua [seed]
math.randomseed(tonumber(ARGS[1]) or 1)
local W = load(ROOT_READ('tests/world.lua'), '@world')()
local ok, run = W.ok, W.run

-- ---- ox_inventory と、景品の預かり・未払いの表 ----
local ITEMS = { water = { name = 'water', label = '水' }, bread = { name = 'bread', label = 'パン' }, money = { name = 'money', label = 'お金' } }
local bag, full, oxState, addFails = { {}, {}, {} }, false, 'started', false
function GetResourceState(n) return n == 'ox_inventory' and oxState or 'missing' end
exports.ox_inventory = {
  Items = function(_, n) if n then return ITEMS[n] end return ITEMS end,
  CanCarryItem = function() return not full end,
  AddItem = function(_, s, n, c) if full or addFails then return false, 'inventory_full' end bag[s][n] = (bag[s][n] or 0) + c; return true, {} end,
}
function SetTimeout(ms, fn) CreateThread(function() Wait(ms); fn() end) end
local tables, rowId, saves = { ta_arcade_prizes = {}, ta_arcade_unpaid = {} }, 0, {}
local function tableOf(sql) return sql:match('ta_arcade_prizes') or sql:match('ta_arcade_unpaid') end
local base = { query = MySQL.query.await, update = MySQL.update.await, insert = MySQL.insert.await }
local machineUpdate = getmetatable(MySQL.update).__call
MySQL.insert = setmetatable({ await = base.insert }, { __call = function(_, sql, p)
  rowId = rowId + 1
  local t = tableOf(sql)
  table.insert(tables[t], t == 'ta_arcade_prizes' and { id = rowId, citizenid = p[1], name = p[2], count = p[3] } or { id = rowId, citizenid = p[1], amount = p[2], reason = p[3] })
end })
MySQL.query.await = function(sql, p)
  local t = tableOf(sql)
  if not t or not sql:find('^SELECT id') then return base.query(sql, p) end
  local out = {}
  for _, r in ipairs(tables[t]) do if not p or r.citizenid == p[1] then out[#out + 1] = W.deep(r) end end
  return out
end
MySQL.update = setmetatable({ await = function(sql, p)
  local t = tableOf(sql)
  if not t then return base.update(sql, p) end
  for i, r in ipairs(tables[t]) do if r.id == p[1] then table.remove(tables[t], i); return 1 end end
  return 0
end }, { __call = function(self, sql, p) saves[p[3]] = p[2]; return machineUpdate(self, sql, p) end })

W.server({ 'config.lua', 'shared/crane_physics.lua', 'shared/crane_piles.lua', 'server/main.lua', 'server/watch.lua', 'server/crane.lua', 'server/start.lua' })
local P, G, C, A = CranePhysics, CranePhysics.Geo, Config.Crane, Arcade
local COUNT = G.count
run(1000)
local id = W.call('admin:place', 1, 'crane', 0, 0, 10, 30, 1).id
local far = W.call('admin:place', 1, 'crane', 60, 60, 10, 30, 1).id
local m = A.machines[id]
local files = { 'client/stage.lua', 'client/crane.lua' }
local function client(src, ms)
  local c = W.client(src, ms, files)
  c.axis = {}
  -- client/main.lua の代わり: 残りの数が変わったら、遠くから見る山の模型を替える
  c.env.RegisterNetEvent('ta-arcade:machineState', function(i, _, _, look)
    local mm = c.AC.machines[i]
    if mm and mm.look ~= look then mm.look = look; c.AC.games.crane.onLook(mm) end
  end)
  c.env.GetDisabledControlNormal = function(_, k) return c.axis[k] or 0.0 end
  return c
end
local a, b = client(1, 16), client(2, 33)
for _, c in ipairs({ a, b }) do c.spawn(id); c.spawn(far) end
run(2500)

local function near(p, q, e) return math.abs(p - q) < (e or 1e-6) end
local function caps(c) -- 箱の中に見えているカプセルの数（取り出し口に見せている分は除く）
  local v = c.view(id)
  return c.count('ta_crane_cap') - (v and #v.outs or 0)
end
local function heaps(c) return #c.all('ta_crane_heap') end
local function inBox() -- サーバーの並びに入っているカプセルの数
  local f, k = P.load(m.data.piles), 0
  for i = 1, COUNT do if not P.gone(f, i) then k = k + 1 end end
  return k
end
local function remain() local k = 0; for _, p in ipairs(m.data.prizes) do k = k + p.qty end return k end
local function samePile(c) -- 画面のカプセルの場所が、サーバーの並びと合うか
  local v = c.view(id)
  local f = P.load(m.data.piles)
  local st = P.new(f)
  for i = 1, COUNT do if v.st.out[i] ~= st.out[i] or not st.out[i] and not (near(v.st.x[i], st.x[i], 1e-4) and near(v.st.y[i], st.y[i], 1e-4) and near(v.st.z[i], st.z[i], 1e-4)) then return false end end
  return true
end
for _, c in ipairs({ a, b }) do
  -- St はファイルをまたいで共有されている表。カプセルの計算の中身を見るために取り出す
  c.view = function(i) return c.env.ArcadeClient.stage.get(i) end
end

-- ---- 出る・初期値 ----
ok(caps(a) == 0 and caps(b) == 0 and a.view(id).ready and heaps(a) == 0, '景品を設定していない台は、箱の中が空')
ok(a.count('ta_crane_finger') == 3 and a.count('ta_crane_hub') == 1, 'アームが出る')
ok(a.count('ta_crane_window') == 2 and a.count('ta_crane_guard') == 2, 'どの台にもガラスが付く')
ok(m.data.price == 100000 and #m.data.prizes == 0, '初期値は料金 10 万円・景品なし')
ok(m.state.kinds == ('-'):rep(COUNT) and m.state.count == 0 and inBox() == 0, '景品が無いときは、サーバーの並びもカプセル 0 個')
ok(samePile(a) and samePile(b), '並びが両方の画面でサーバーと同じ')

-- ---- 景品の設定 ----
local function set(src, p) return W.call('crane:adminPrizes', src, id, p) end
local function item(n, c, q) return { kind = 'item', name = n, count = c, qty = q } end
local function money(n, q) return { kind = 'cash', amount = n, qty = q } end
ok(not set(2, { price = 1, prizes = {} }).ok and m.data.price == 100000, '管理者でない人は変えられない')
ok(not W.call('crane:items', 2).ok and not W.call('crane:adminRestack', 2, id).ok, '一覧も積み直しも管理者だけ')
local its = W.call('crane:items', 1)
ok(its.ok and #its.items == 2 and its.items[1].label == 'パン', 'アイテムの一覧に「お金」は入らない')
for _, t in ipairs({
  { { price = -1, prizes = {} }, '負の料金' }, { { price = 10000000, prizes = {} }, '8 けたの料金' }, { { price = 1.5, prizes = {} }, '小数の料金' }, { { price = 0 / 0, prizes = {} }, 'NaN の料金' },
  { { price = 1, prizes = 'x' }, '一覧でない物' }, { { price = 1, prizes = { item('nai', 1, 1) } }, '無いアイテム' }, { { price = 1, prizes = { item('money', 1, 1) } }, 'お金のアイテム' },
  { { price = 1, prizes = { item('water', 0, 1) } }, '個数 0' }, { { price = 1, prizes = { item('water', 1, -1) } }, 'カプセル -1 個' }, { { price = 1, prizes = { item('water', 1, 55) } }, 'カプセル 55 個' }, { { price = 1, prizes = { money(0, 1) } }, '0 円' },
  { { price = 1, prizes = { money(1, 30), money(2, 25) } }, '合計 55 個' }, { { price = 1, prizes = { { kind = 'car', qty = 1 } } }, '知らない種類' },
}) do local r = set(1, t[1]); ok(not r.ok and r.reason, t[2] .. 'は断る') end
ok(m.data.price == 100000 and #m.data.prizes == 0, '断ったときは何も変わらない')
local r = set(1, { price = 5000, prizes = { item('water', 3, 20), money(70000, 20) } })
ok(r.ok and r.row.state.prizes[1].label == '水' and r.row.state.price == 5000, 'アイテムと現金を登録できる')
local n = { ['-'] = 0, g = 0, m = 0 }
for k in m.state.kinds:gmatch('.') do n[k] = n[k] + 1 end
ok(n.g == 20 and n.m == 20 and n['-'] == 14 and inBox() == 40, '設定した数だけカプセルが入り、それ以外は入らない')
ok(saves[id] and saves[id]:find('water'), '景品を DB に書く')
run(3000)
ok(a.view(id).kinds == m.state.kinds and b.view(id).kinds == m.state.kinds and caps(a) == 40 and caps(b) == 40, ('周りの画面にも、設定した数のカプセルが出る（%d・%d）'):format(caps(a), caps(b)))
-- 1 種類ずつ足す・減らす・0 にする
local function rows() return W.deep(A.games.crane.adminState(m).prizes) end
local function edit(fn) local t = rows(); for _, p in ipairs(t) do p.was = p.qty end; fn(t); local z = set(1, { price = m.data.price, prizes = t }); run(3000); return z end
edit(function(t) t[1].qty = 23 end)
ok(remain() == 43 and inBox() == 43 and caps(b) == 43, '数を増やすと、その分だけカプセルが増える')
edit(function(t) t[2].qty = 0 end)
ok(remain() == 23 and caps(b) == 23 and #m.data.prizes == 2 and #A.games.crane.publicData(m).stock.list == 1, '0 個にすると箱から無くなり、行は管理画面に残る')
local before = W.deep(m.data.piles)
edit(function(t) t[1].count = 9 end)
ok(json.encode(before) == json.encode(m.data.piles) and m.data.prizes[1].count == 9, '数が同じなら、中身だけを変えて並びは動かさない')
r = set(1, { price = 5000, prizes = { item('water', 2, 54) } })
run(3000); ok(r.ok and m.state.kinds == ('g'):rep(COUNT) and caps(b) == COUNT, '変更・削除できる（箱いっぱいは 54 個）')

-- ---- 座る・払う ----
a.pick(id, 1); run(2500)
ok(m.seat == 1 and a.AC.busy and a.last('crane:open'), '座れて、画面が開く')
ok(a.count('ta_crane_window') == 1 and a.count('ta_crane_guard') == 2 and b.count('ta_crane_window') == 2, '遊ぶ本人の画面だけ、その台の前と横のガラスが消える')
ok(not b.last('crane:open'), '見ている人の画面は開かない')
b.AC.machines[id].busy = true
ok(not b.AC.games.crane.targetOptions(id)[1].canInteract(), '使用中の台では遊べない')
ok(not W.call('crane:sit', 2, id).ok, 'サーバーも二人目を断る')
ok(b.AC.games.crane.targetOptions(id)[2].canInteract(), '使用中でも景品とデータは見られる')
local function press() a.keys.j22 = true end
W.money.CID1 = 4999; press(); run(800)
ok(m.state.phase == 'idle' and W.money.CID1 == 4999 and a.AC.notes[#a.AC.notes]:find('足りません'), '現金が足りないと始まらない')
W.money.CID1 = 1000000

-- ---- 視点 ----
-- 台の向き（30 度）を戻して、台から見た位置にする
local function face() local h = math.rad(-30.0); return vec3(a.cam.x * math.cos(h) - a.cam.y * math.sin(h), a.cam.x * math.sin(h) + a.cam.y * math.cos(h), a.cam.z) end
local front = face()
a.keys.j44 = true; run(1500); local left = face()
a.keys.j38 = true; run(2000); local right = face()
a.keys.j38 = true; run(2000)
ok(front.y < left.y and left.x < -0.3 and right.x > 0.3 and near(left.y, right.y, 0.02), ('Q・E で左右の横から覗ける（左 %.2f,%.2f 右 %.2f,%.2f）'):format(left.x, left.y, right.x, right.y))
ok(#(face() - front) < 0.01, 'もう一度押すと正面へ戻る')

-- ---- 1 プレイ ----
-- 上に何も載っていない、いちばん高いカプセル。同じ狙いなら同じ結果になるので、取れなかった相手の近くは次から避ける
local missed = {}
local function target(st)
  local best
  for i = 1, COUNT do
    local x, y = st.x[i], st.y[i]
    if not st.out[i] and x > G.minX and x < G.maxX and y > G.minY and y < G.maxY and not (x < G.chuteX + 0.05 and y < G.chuteY + 0.05) then
      local free = true
      for _, q in ipairs(missed) do if (q[1] - x) ^ 2 + (q[2] - y) ^ 2 < 0.0025 then free = false end end
      for j = 1, COUNT do
        local dx, dy = st.x[j] - x, st.y[j] - y
        if j ~= i and not st.out[j] and st.z[j] > st.z[i] + 0.02 and dx * dx + dy * dy < 0.0081 then free = false end
      end
      if free and (not best or st.z[i] > st.z[best]) then best = i end
    end
  end
  if not best and #missed > 0 then missed = {}; return target(st) end
  return best
end
-- 狙いへ動かす。遠いうちは矢印キー、近づいたらスティック（止まるまでに進む分を見込む）
local function drive(tx, ty)
  return run(20000, function()
    local cl = a.view(id).st.claw
    local function need(d, v) return d - v * math.abs(v) / (2 * P.Speed.accel) end
    local dx, dy = need(tx - cl.tx, cl.tvx), need(ty - cl.ty, cl.tvy)
    a.keys[174], a.keys[175] = dx < -0.03, dx > 0.03
    a.keys[172], a.keys[173] = dy > 0.03, dy < -0.03
    local function stick(d) return math.abs(d) < 0.002 and 0 or (d > 0 and 1 or -1) * math.max(0.21, math.min(1, math.abs(d) * 20)) end
    a.axis[30], a.axis[31] = stick(dx), -stick(dy)
    if math.abs(tx - cl.tx) < 0.004 and math.abs(ty - cl.ty) < 0.004 and math.abs(cl.tvx) + math.abs(cl.tvy) < 0.06 then
      a.keys[174], a.keys[175], a.keys[172], a.keys[173], a.axis[30], a.axis[31] = nil, nil, nil, nil, 0, 0
      return true
    end
  end)
end
local function play()
  local before = select(2, W.lastSent('ta-arcade:crane:over')) or 0
  run(900); press()
  if not run(3000, function() return m.state.phase == 'move' and a.view(id).phase == 'move' end) then return nil, 'start' end
  local st = a.view(id).st
  local t = target(st)
  local tx, ty = 0.0, 0.0 -- 届く所に無ければ、まん中へ下ろす
  if t then -- 同じ狙いで外し続けないよう、少しずらす
    tx = math.max(G.minX, math.min(G.maxX, st.x[t] + (math.random() - 0.5) * 0.016))
    ty = math.max(G.minY, math.min(G.maxY, st.y[t] + (math.random() - 0.5) * 0.016))
  end
  if not drive(tx, ty) then return nil, 'drive' end
  run(900); press()
  if not run(3000, function() return m.state.phase == 'play' end) then return nil, 'drop' end
  if not run(40000, function() return m.state.phase == 'idle' end) then return nil, 'end' end
  run(3500)
  local s, at = W.lastSent('ta-arcade:crane:over')
  if at and #s[2].wins > 0 then missed = {} else missed[#missed + 1] = { tx, ty } end
  return at and at > before and s[2] or nil, 'over'
end
W.call('crane:adminSetting', 1, 6)
ok(m.setting == 6, '遊んでいる管理者が設定を変えられる')
local cash, total, plays, agree, watch, shrink = W.money.CID1, 0, 0, 0, 0, 0
for i = 1, 12 do
  local res, why = play()
  if not res then ok(false, i .. ' 回目が終わらない: ' .. why) break end
  plays, total = plays + 1, total + #res.wins
  if samePile(a) then agree = agree + 1 end
  if samePile(b) then watch = watch + 1 end
  if remain() == COUNT - total and inBox() == remain() and caps(a) == remain() and caps(b) == remain() then shrink = shrink + 1 end
  local o = a.last('crane:over')
  if #res.wins > 0 and not (o and o.wins[1].t == '水 ×2') then ok(false, '画面に中身が出ない') end
end
ok(plays == 12 and agree == 12 and watch == 12, ('終わった後の並びが、遊ぶ人・見ている人・サーバーで同じ（%d・%d/%d）'):format(agree, watch, plays))
ok(shrink == 12, ('取れた分だけ、残りの数も箱の中も減ったままになる（%d/12）'):format(shrink))
ok(W.money.CID1 == cash - 5000 * plays, '1 回ごとに料金を払う')
ok(total > 3, ('設定 6 で真上を狙うと取れる（12 回で %d 個）'):format(total))
ok(bag[1].water == total * 2, ('取れた分だけアイテムが入る（%s 個）'):format(tostring(bag[1].water)))
ok(m.data.total == plays and m.data.won == total and #m.data.history == math.min(total, C.HistorySize), 'データに残る')
local snd = a.sounds()
ok(snd.start and snd.press and snd.win == total, '音の合図が出る（取れた音 ' .. tostring(snd.win) .. '）')
ok(next(b.sounds()) == nil, '見ている人には音を出さない')
ok(a.polys > 0, '台の数字を描く')

-- ---- 画面が先に動く: サーバーへの便りと見比べる ----
do
  run(900); press(); run(3000, function() return a.view(id).phase == 'move' end)
  a.axis[30] = 1.0; run(1500); a.axis[30] = 0; run(500)
  local x, y = a.view(id).st.claw.tx, b.view(id).st.claw.tx
  ok(x > G.homeX + 0.1 and near(x, y, 0.02), ('見ている人にも、動かしている途中のアームが同じ場所に見える（%.3f と %.3f）'):format(x, y))
  a.keys.j177 = true; run(1500)
  ok(m.seat == nil, '動かしている途中でもやめられる')
  local back = W.money.CID1
  ok(back == cash - 5000 * plays, 'まだ下ろしていない料金は返る')
  ok(near(b.view(id).st.claw.tx, G.homeX, 0.01) and near(a.view(id).st.claw.tx, G.homeX, 0.01), 'アームは元の場所へ戻る')
end

-- ---- 周りから途中で見に来た人 ----
a.keys = {}; a.pick(id, 1); run(2500); press(); run(3000, function() return a.view(id).phase == 'move' end)
do
  local st = a.view(id).st; local t = target(st); drive(st.x[t], st.y[t]); run(600); press(); run(2500)
  local c = client(3, 16); c.view = function(i) return c.env.ArcadeClient.stage.get(i) end
  c.spawn(id); run(2000)
  ok(m.state.phase == 'play' and near(c.view(id).st.claw.z, a.view(id).st.claw.z, 0.06), '途中から見た人のアームも、同じ高さにある')
  a.keys.j177 = true; run(300)
  ok(m.seat == 1 and a.AC.notes[#a.AC.notes]:find('止まってから'), 'アームが動いている間はやめられない')
  run(40000, function() return m.state.phase == 'idle' end); run(3500)
  ok(samePile(c), '途中から見た人も、終わりの並びが同じ')
  c.stop()
end

-- ---- 料金が変わった・動いている間の変更 ----
cash = W.money.CID1
m.data.price = 7000; run(900); press(); run(1500)
ok(m.state.phase == 'idle' and W.money.CID1 == cash and a.AC.notes[#a.AC.notes]:find('変わりました'), '画面と料金が違うときは払わない')
run(900); press(); run(1500)
ok(m.state.phase == 'move' and W.money.CID1 == cash - 7000, 'もう一度押すと新しい料金で始まる')
ok(not W.call('crane:adminRestack', 1, id).ok, '遊んでいる途中は積み直せない')
do
  local st = P.new(P.load(m.data.piles)); local t = target(st); drive(st.x[t], st.y[t]); run(600); press(); run(1500)
  set(1, { price = 0, prizes = {} })
  local had = bag[1].water; local won = m.data.won
  ok(caps(b) > 0 and inBox() > 0, '遊んでいる間は、箱の中を変えない')
  run(40000, function() return m.state.phase == 'idle' end); run(4000)
  ok(bag[1].water == had + 2 * (m.data.won - won), '下ろした後に景品を消しても、払ったときの中身を渡す')
  ok(a.view(id).kinds == ('-'):rep(COUNT) and caps(a) == 0 and caps(b) == 0 and a.last('crane:seat').info.price == 0, '終わった後に、新しい中身と料金になる')
end
-- ---- 空の箱・取り切り ----
cash = W.money.CID1; m.data.price = 1000; run(900); press(); run(1500)
ok(m.state.phase == 'idle' and W.money.CID1 == cash and a.AC.notes[#a.AC.notes]:find('入っていません'), '空の箱では始まらず、料金も取らない')
do
  local w0, h0, t0 = m.data.won, bag[1].water, m.data.total
  missed = {}
  set(1, { price = 0, prizes = { item('water', 1, 4) } }); run(3000)
  ok(caps(a) == 4 and caps(b) == 4, '遊んでいる人の前でも、足した数だけカプセルが入る')
  local good = true
  for _ = 1, 40 do
    W.call('crane:adminSetting', 1, 6)
    local res, why = play()
    if not res then ok(false, '取り切りの途中で止まる: ' .. why) break end
    local want = 4 - (m.data.won - w0)
    good = good and remain() == want and inBox() == want and caps(a) == want and caps(b) == want and samePile(b)
    if want == 0 then break end
  end
  ok(good and m.data.won - w0 == 4, ('取るたびに減り、補充されずに空になる（%d 回）'):format(m.data.total - t0))
  ok(bag[1].water == h0 + 4 and W.money.CID1 == cash, '取った数だけ受け取る・無料の台はお金が動かない')
  run(5000); press(); run(1500)
  ok(m.state.phase == 'idle' and caps(b) == 0 and a.last('crane:seat').info.data.stock.count == 0, '取り切った後も空のままで、遊べない')
  ok(#m.data.prizes == 1 and m.data.prizes[1].qty == 0, '取り切った景品の行は、残り 0 個で管理画面に残る')
end
-- 管理画面を開いたまま取られた分は、保存しても戻らない（was = 画面に出ていた数）
do
  set(1, { price = 0, prizes = { item('water', 1, 10), money(500, 5) } }); run(3000)
  local t = rows(); t[1].was, t[2].was = 12, 5; t[1].qty = 12
  local z = set(1, { price = 0, prizes = t })
  ok(z.ok and z.row.state.prizes[1].qty == 10 and remain() == 15, '編集している間に取られた分は、保存しても戻らない')
  t = rows(); t[1].was, t[1].qty = 12, 15; set(1, { price = 0, prizes = t })
  ok(m.data.prizes[1].qty == 13 and inBox() == 18, '足した分だけが、今の残りに足される')
  t = rows(); t[1].was, t[1].qty = 30, 0; set(1, { price = 0, prizes = t })
  ok(m.data.prizes[1].qty == 0 and inBox() == 5, '減らしすぎても 0 個で止まる')
  t = rows(); t[1].qty, t[2].qty = 50, 5
  ok(not set(1, { price = 0, prizes = t }).ok and inBox() == 5, '今の残りと合わせて 54 個を超える保存は断る')
  run(3000)
end

-- ---- 現金の景品・持ちきれない・払えない ----
local function untilWin(max)
  local note
  for i = 1, max do
    local x, why = play()
    if x and #x.wins > 0 then return x end
    note = ('%s %s/%s %s'):format(note or '', i, x and #x.wins or '-', why or '')
  end
  print('取れなかった:' .. note)
end
set(1, { price = 0, prizes = { money(70000, 54) } }); run(3000)
cash = W.money.CID1; local x = untilWin(12)
ok(x and W.money.CID1 == cash + 70000 * #x.wins, '現金の景品は現金で受け取る')
set(1, { price = 0, prizes = { item('bread', 5, 54) } }); run(3000)
full = true; x = untilWin(12)
ok(x and x.wins[1].held and #tables.ta_arcade_prizes == #x.wins and not bag[1].bread, '持ちきれない景品は預かる')
ok(a.AC.notes[#a.AC.notes]:find('預かりました'), '預かったことを知らせる')
a.keys.j177 = true; run(1500); a.keys = {}; a.pick(id, 1); run(2500)
ok(#tables.ta_arcade_prizes == #x.wins and a.AC.notes[#a.AC.notes]:find('預かっている景品が'), 'まだ持てなければ預かったまま')
full = false; a.keys.j177 = true; run(1500); a.keys = {}
ok(a.count('ta_crane_window') == 2, '席を立つと、ガラスが戻る')
a.pick(id, 1); run(2500)
ok(#tables.ta_arcade_prizes == 0 and bag[1].bread == 5 * #x.wins, '荷物を減らして台の前に立つと受け取れる')

-- ---- 下ろした後に離れる・落ちる ----
local function dropNow()
  run(900); press(); run(3000, function() return a.view(id).phase == 'move' end)
  local st = a.view(id).st; local t = target(st); drive(st.x[t], st.y[t]); run(600); press(); run(1200)
end
set(1, { price = 1000, prizes = { item('bread', 1, 54) } }); run(3000)
dropNow(); local t0, bread, won = m.data.total, bag[1].bread, m.data.won
a.dead = true; run(2500); a.dead = false
ok(m.seat == nil and m.data.total == t0 + 1 and bag[1].bread == bread + m.data.won - won, '下ろした後に倒れても、最後まで計算して景品を渡す')
run(2500); ok(samePile(b), '見ている人の並びも合う')
a.keys = {}; run(500); a.pick(id, 1); run(2500)
dropNow(); t0, won, bread = m.data.total, m.data.won, bag[1].bread
W.emit('playerDropped', 1)
ok(m.seat == nil and m.data.total == t0 + 1 and #tables.ta_arcade_prizes == m.data.won - won and bag[1].bread == bread, '落ちたときの景品は預かる')
a.stop(); run(500)
a = client(1, 16); a.view = function(i) return a.env.ArcadeClient.stage.get(i) end
a.spawn(id); run(2500)

-- ---- 時間切れ・便りの抜け・ずるい値 ----
W.money.CID3 = 5000
local function fail(name, r2) ok(r2 and not r2.ok, name) end
fail('離れた場所からは座れない', (function() W.pedPos[3] = W.FAR; local q = W.call('crane:sit', 3, id); W.pedPos[3] = W.NEAR; return q end)())
ok(W.call('crane:sit', 3, id).ok, 'ふつうの人も座れる')
ok(not W.call('crane:sync', 3, id).info.admin, 'ふつうの人には設定が届かない')
ok(not W.call('crane:adminSetting', 3, 6).ok and not W.call('crane:adminForce', 3).ok, 'ふつうの人は設定も積み直しも使えない')
fail('払う前は下ろせない', W.call('crane:drop', 3, id, { 0, 0, 0, 0, 0, 0 }))
ok(W.call('crane:start', 3, id, 1000).ok and W.money.CID3 == 4000, '払って始まる')
fail('二重には始められない', W.call('crane:start', 3, id, 1000))
W.fire(3, 'ta-arcade:crane:move', id, 0 / 0, 1e9, 'x', {}); W.fire(3, 'ta-arcade:crane:move', id, 1e9, 1e9, 1, 1)
ok(m.state.pos.x < G.homeX + 0.4 * P.Speed.move + 0.3 and m.state.pos.x == m.state.pos.x, '一瞬で端まで飛ぶ位置は通さない')
local q = W.call('crane:drop', 3, id, { 0 / 0, 1 / 0, 1e300, -1e300, 0, 0 })
local fine = q.ok; for i = 1, 6 do local v = q.play.aim[i]; fine = fine and v == v and math.abs(v) < 1e5 end
ok(fine, '壊れた値で下ろしても、台の中に収まる')
ok(W.call('crane:drop', 3, id, {}).ok, '下ろした後にもう一度呼んでも、同じプレイの続きを返す')
run(40000, function() return m.state.phase == 'idle' end); ok(m.state.phase == 'idle', '最後まで終わる')
run(1000); W.call('crane:start', 3, id, 1000)
ok(run((C.MoveTime + 8) * 1000, function() return m.state.phase == 'play' end), '制限時間を過ぎると、サーバーが下ろす')
run(40000, function() return m.state.phase == 'idle' end); run(500)
W.call('crane:start', 3, id, 1000); cash = W.money.CID3; W.pedPos[3] = W.FAR; run(2500)
ok(m.seat == nil and W.money.CID3 == cash + 1000, '離れると席が空き、下ろす前の料金は返る'); W.pedPos[3] = W.NEAR
W.call('crane:sit', 3, id); run((C.IdleLimit + 3) * 1000); ok(m.seat == nil, '遊ばないまま座り続けると席が空く')

-- 遊ぶ人の画面で、時間切れになると自動で下りる
W.money.CID1 = 100000; a.pick(id, 1); run(2500); a.keys.j22 = true
run(3000, function() return m.state.phase == 'move' end)
ok(run((C.MoveTime + 3) * 1000, function() return m.state.phase == 'play' end), '時間が来ると、その場で下りる')
run(40000, function() return m.state.phase == 'idle' end); run(3500)
ok(samePile(a) and samePile(b), '時間切れのプレイでも並びが合う')

-- ---- 計算の失敗・景品が渡せない・片付け・再起動 ----
run(900); a.keys.j22 = true; run(3000, function() return m.state.phase == 'move' end); cash = W.money.CID1
local kept = remain()
local real = P.step; P.step = function(st) if m.state.job and st == m.state.job.st then error('わざと') end return real(st) end -- サーバーの計算だけ失敗させる
ok(W.call('crane:drop', 1, id, { 0, 0, 0, 0, 0, 0 }).ok, '計算に失敗しても落ちない'); run(1500); P.step = real
ok(m.state.phase == 'idle' and W.money.CID1 == cash + 1000 and remain() == kept and inBox() == kept, '計算に失敗したら料金を返し、カプセルは減らさずに積み直す')
run(4000)
oxState = 'stopped'; ok(set(1, { price = 1, prizes = { item('water', 1, 1) } }).reason:find('ox_inventory'), 'ox_inventory が止まっていれば、アイテムは登録できないと知らせる')
ok(set(1, { price = 1000, prizes = { money(1, 1) } }).ok, '現金の景品だけなら登録できる'); oxState = 'started'
if m.seat then a.keys = {}; a.keys.j177 = true; run(1500) end
-- 計算の値が壊れて段階が進まなくなっても、必ず終わる
do
  local st = P.new(P.load(m.data.piles)); P.start(st, P.aim({ x = 0, y = 0, sx = 0, sy = 0, vx = 0, vy = 0 }), 1)
  st.claw.z = 0 / 0
  local steps = 0; while P.step(st) and steps < 100000 do steps = steps + 1 end
  ok(steps < 46 * P.HZ and not st.play, ('計算の値が壊れても、プレイは終わる（%d きざみ）'):format(steps))
end
ok(W.call('crane:adminRestack', 1, id).ok, '管理画面から積み直せる'); run(500)
ok(samePile(b), '積み直しが周りの画面にも届く')
local keep = m.data.piles
local resetTo = A.games.crane.resetData(m)
ok(resetTo.price == 1000 and resetTo.prizes == m.data.prizes and resetTo.piles == keep and resetTo.total == 0, '「データを消す」では料金と景品を残す')
A.saveMachine(m)
local again = A.newMachine({ id = 99, game = 'crane', x = 0, y = 0, z = 0, heading = 0, setting = 3, data = saves[id] })
ok(again and again.data.price == 1000 and #again.data.prizes == 1 and again.data.piles[5] == keep[5], '再起動しても、料金・景品・並びが戻る')
ok(again.state.count == 1 and again.state.kinds == m.state.kinds and again.data.prizes[1].id == m.data.prizes[1].id, '再起動しても、減った数のまま（補充しない）')
do -- 4.1.0 までのデータ（行に番号が無い・箱は 54 個・履歴に空のカプセル）
  local old = { total = 9, won = 2, since = 1, price = 300, piles = {}, prizes = { { kind = 'item', name = 'water', count = 2, qty = 6 }, { kind = 'cash', amount = 50, qty = 3 } },
    history = { { t = '空のカプセル', k = 'empty', g = 3 }, { t = '水 ×2', k = 'item', g = 5 } } }
  for i, v in ipairs(CranePiles[1]) do old.piles[i] = math.floor(v * 10000 + 0.5) end
  local z = A.newMachine({ id = 97, game = 'crane', x = 0, y = 0, z = 0, heading = 0, setting = 3, data = json.encode(old) })
  local f, k = P.load(z.data.piles), 0
  for i = 1, COUNT do if not P.gone(f, i) then k = k + 1 end end
  ok(k == 9 and z.state.count == 9 and z.data.price == 300, ('4.1.0 の台は、景品の数だけのカプセルになる（%d 個）'):format(k))
  ok(z.data.prizes[1].id and z.data.prizes[2].id and z.data.prizes[1].id ~= z.data.prizes[2].id and #z.data.history == 1, '行に番号が付き、空のカプセルの記録は消える')
end
for _, bad in ipairs({ '', '{["piles"]={1,2,3}}', '{["prizes"]=5,["price"]=-4,["history"]=1}' }) do
  local z = A.newMachine({ id = 98, game = 'crane', x = 0, y = 0, z = 0, heading = 0, setting = 1, data = bad })
  ok(z and P.load(z.data.piles) and z.data.price == C.DefaultPrice and type(z.data.prizes) == 'table', '壊れたデータでも台が使える: ' .. bad)
end
a.keys = {}; run(500); a.pick(id, 1); run(2500); a.despawn(id); run(1500)
ok(m.seat == nil and #a.all('ta_crane') == 0, '台が片付くと、席を立ち部品も残らない')
W.pedPos[2] = W.FAR; run(1500)
ok(caps(b) == 0 and b.count('ta_crane_idle') == 2 and heaps(b) == 1 and b.count('ta_crane_heap_1') == 1, '離れると、残りの数に合った山の模型になり、空の台には出ない')
b.stop(); ok(#b.all('ta_crane_cap') == 0, '停止するとカプセルが消える')
W.finish('クレーンゲーム')
