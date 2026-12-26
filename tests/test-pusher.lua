-- コインプッシャー（server/pusher.lua・client/pusher.lua）を FiveM の疑似環境で動かすテスト（wasmoon / Lua 5.4）
-- node tests/pusher-run.js tests/test-pusher.lua [part=server|client] [seed=1]（part を分ければ並べて回せる。無ければ両方）
-- サーバーとクライアントの両方を本物のコードのまま動かし、間の便りには遅れを付ける
local pass, fail = 0, 0
local function ok(cond, msg)
  if cond then pass = pass + 1 else fail = fail + 1; print('NG: ' .. msg) end
end
math.randomseed(tonumber(ARGS:match('seed=(%d+)')) or 1)

-- ---- ベクトル ----
local V = {}
V.__index = V
V.__add = function(a, b) return vec3(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return vec3(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__mul = function(a, k) return vec3(a.x * k, a.y * k, a.z * k) end
V.__len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end
function vec3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end

-- ---- json（Lua の表の書き方で往復させるだけ） ----
local function ser(v)
  if type(v) == 'table' then
    local p = {}
    for k, x in pairs(v) do p[#p + 1] = (type(k) == 'number' and ('[' .. k .. ']') or ('["' .. k .. '"]')) .. '=' .. ser(x) end
    return '{' .. table.concat(p, ',') .. '}'
  elseif type(v) == 'string' then return ('%q'):format(v) end
  return tostring(v)
end
local function deser(s) return load('return ' .. s)() end
json = { encode = ser, decode = deser }

-- ---- 時計とスレッド（Wait の長さを守る） ----
local clock = 100000
function GetGameTimer() return clock end
local threads = {}
local function resume(t)
  local good, w = coroutine.resume(t.co)
  if not good then error(debug.traceback(t.co, w)) end
  t.at = clock + math.max(1, tonumber(w) or 0)
end
function CreateThread(fn)
  local t = { co = coroutine.create(fn), at = 0 }
  threads[#threads + 1] = t
  resume(t)
end
function Wait(ms) coroutine.yield(ms or 0) end

-- ---- 便り（送った順は守り、30〜90ms 遅れて届く） ----
local mail, lost = {}, false
local lastAt = 0
local function post(fn)
  lastAt = math.max(lastAt, clock + math.random(30, 90))
  mail[#mail + 1] = { at = lastAt, fn = fn }
end
-- pack の中身はバイト列なので、表の写しは再帰で作る（文字列はそのまま）
local function deep(v)
  if type(v) ~= 'table' then return v end
  local c = {}
  for k, x in pairs(v) do c[k] = deep(x) end
  return c
end
local function copyArgs(...)
  local n, a = select('#', ...), { ... }
  for i = 1, n do a[i] = deep(a[i]) end
  return a, n
end

local FRAME = 11
local function run(ms)
  local till = clock + ms
  while clock < till do
    clock = clock + FRAME
    while mail[1] and mail[1].at <= clock do table.remove(mail, 1).fn() end
    for i = 1, #threads do
      local t = threads[i]
      if t.at <= clock and coroutine.status(t.co) ~= 'dead' then resume(t) end
    end
    for i = #threads, 1, -1 do if coroutine.status(threads[i].co) == 'dead' then table.remove(threads, i) end end
  end
end

-- ---- サーバーの FiveM ----
local sent = {}      -- サーバーからの便りの記録
local clientNet = {} -- [src] = { [名前] = 処理 }
function TriggerClientEvent(name, target, ...)
  local a, n = copyArgs(...)
  sent[#sent + 1] = { name = name, to = target, a = a }
  if clientNet[target] and clientNet[target][name] and not lost then
    post(function() clientNet[target][name](table.unpack(a, 1, n)) end)
  end
end
local handlers, serverNet = {}, {}
function AddEventHandler(name, fn) handlers[name] = fn end
function RegisterNetEvent(name, fn) serverNet[name] = fn end
function GetPlayerName(s) return 'player' .. s end
function GetCurrentResourceName() return 'ta-arcade' end
function IsPlayerAceAllowed(s) return tostring(s) == '1' and 1 or 0 end
source = nil
local function fire(src, name, ...) source = src; serverNet[name](...); source = nil end

local NEAR, FAR = vec3(0.2, -0.9, 10), vec3(80, 80, 10)
local pedPos = { [1] = NEAR, [2] = NEAR, [3] = NEAR }
function GetPlayerPed(s) return tonumber(s) end
function GetEntityCoords(p) return pedPos[p] end
local callbacks = {}
lib = { callback = { register = function(name, fn) callbacks[name] = fn end } }
local function call(name, src, ...) return callbacks['ta-arcade:' .. name](src, ...) end

local money = { CID1 = 0, CID2 = 0, CID3 = 0 }
local addFail = false
local reasons = {}
local function acct(id) return type(id) == 'string' and id or 'CID' .. id end
exports = { qbx_core = {
  GetPlayer = function(_, s) return { PlayerData = { source = s, citizenid = 'CID' .. s } } end,
  GetMoney = function(_, id) return money[acct(id)] end,
  RemoveMoney = function(_, id, _, n) local a = acct(id); if money[a] < n then return false end; money[a] = money[a] - n; return true end,
  AddMoney = function(_, id, _, n, why) if addFail then return false end; local a = acct(id); money[a] = money[a] + n; reasons[#reasons + 1] = why; return true end,
} }

local rows, nextId, unpaid, saves = {}, 1, {}, 0
local function find(id) for i, r in ipairs(rows) do if r.id == id then return i, r end end end
MySQL = {
  query = { await = function(sql, p)
    if sql:find('FROM ta_arcade_unpaid') then
      local out = {}
      for _, u in ipairs(unpaid) do if not p or u.citizenid == p[1] then out[#out + 1] = u end end
      return out
    end
    if sql:find('FROM ta_arcade_machines') then local o = {}; for i, r in ipairs(rows) do o[i] = deep(r) end; return o end
    return {}
  end },
  scalar = { await = function() return 1 end },
  insert = setmetatable({ await = function(_, p)
    rows[#rows + 1] = { id = nextId, game = p[1], x = p[2], y = p[3], z = p[4], heading = p[5], setting = p[6], data = p[7] }
    nextId = nextId + 1
    return nextId - 1
  end }, { __call = function(_, _, p) unpaid[#unpaid + 1] = { id = #unpaid + 1, citizenid = p[1], amount = p[2], reason = p[3] } end }),
  update = setmetatable({ await = function(sql, p)
    if sql:find('unpaid') then for i, u in ipairs(unpaid) do if u.id == p[1] then table.remove(unpaid, i) return 1 end end return 0 end
    local i = find(p[1]); if i then table.remove(rows, i) end; return 1
  end }, { __call = function(_, _, p) saves = saves + 1; local _, r = find(p[3]); if r then r.setting, r.data = p[1], p[2] end end }),
}

local function loadFile(name, env)
  return assert(load((ROOT_READ(name):gsub('`([%w_]+)`', function(s) return ("'%s'"):format(s) end)), '@' .. name, 't', env or _G))()
end
loadFile('config.lua')
loadFile('shared/pusher_field.lua')
local function bootServer()
  loadFile('server/main.lua')
  loadFile('server/pusher_lottery.lua')
  loadFile('server/pusher_start.lua')
  loadFile('server/pusher.lua')
  loadFile('server/start.lua')
end
bootServer()
local F, L, C = PusherField, PusherLottery, Config.Pusher
local PRICE = C.CoinPrice
local function M(id) return Arcade.machines[id] end
local function rowData(id) local _, r = find(id); return json.decode(r.data) end
local function lastSent(name, to)
  for i = #sent, 1, -1 do if sent[i].name == name and (not to or sent[i].to == to) then return sent[i].a end end
end
local function countSent(name) local n = 0; for _, e in ipairs(sent) do if e.name == name then n = n + 1 end end return n end
local function drop(s, aim) fire(s, 'ta-arcade:pusher:drop', aim or 1000) end
-- 席が空いてから盤面が止まるまで
local function untilRest(id)
  for _ = 1, 400 do
    run(500)
    if M(id).seat == nil and not M(id).state.tail then return true end
  end
  return false
end

local function serverPart()
-- ===== 1. 盤面の計算 =====
do
  local a, b = F.thaw(PusherStart), F.thaw(PusherStart)
  ok(#a.coins > 180, '初めの並びが読める')
  local same = true
  for i = 1, 3000 do
    if i % 30 == 0 then
      local nums = { math.random(-2200, 2200) }
      for k = 1, F.Pegs.rows + 1 do nums[k + 1] = math.random(0, 9999) end
      for _, st in ipairs({ a, b }) do local x, y = F.place(nums); F.drop(st, st.t + F.pegSteps(), x, y, nums) end
    end
    F.step(a); F.step(b, {})
    if i % 211 == 0 then b = F.unpack(deep(F.pack(b))) end -- 途中で渡しても続きが同じ
    if F.hash(a) ~= F.hash(b) then same = false; print('ずれたきざみ', i) break end
  end
  ok(same, '途中で盤面を渡しても（pack → unpack）、3000 きざみ後まで同じ計算になる')
  ok(F.thaw(nil) == nil and F.thaw({ p = 1, c = { 'x', 1, 2 } }) == nil, '壊れた控えは読まない')
  local bad = 0
  for _, c in ipairs(a.coins) do if c.x ~= c.x or c.y ~= c.y or math.abs(c.x) > 0.29 or c.y < 0 or c.y > F.Geo.edge then bad = bad + 1 end end
  ok(bad == 0, '盤面の外へ出たコインや壊れた位置が無い')
end

-- ===== 2. 設置と着席 =====
ok(call('admin:place', 2, 'pusher', 0, 0, 10, 0, 1).ok == false, '管理者でない人は置けない')
local r = call('admin:place', 1, 'pusher', 0, 0, 10, 0, 1)
local ID = r.id
ok(r.ok, '管理者はコインプッシャーを置ける')
pedPos[2] = FAR
r = call('pusher:sit', 2, ID)
ok(not r.ok and r.reason:find('離れ'), '遠いと遊べない')
pedPos[2] = NEAR
r = call('pusher:sit', 2, ID)
ok(r.ok and r.info.balls == 0 and r.info.admin == nil, '近ければ遊べる（管理の情報は無い）')
ok(not call('pusher:sit', 1, ID).ok and not call('pusher:sit', 2, ID).ok, '使用中の台・二つ目の席は断る')
ok(lastSent('ta-arcade:pusher:full', 2) ~= nil, '席に着くと盤面が届く')
ok(not call('admin:remove', 1, ID).ok, '遊んでいる人がいる台は撤去できない')

-- ===== 3. 投入と貸し出し =====
drop(2)
ok(lastSent('ta-arcade:pusher:seat', 2)[1].stop and M(ID).data.total == 0, '現金が足りないと投入できない')
money.CID2 = 100 * PRICE
run(1000)
drop(2)
local info = lastSent('ta-arcade:pusher:seat', 2)[1]
ok(info.lent == C.LendUnit and info.balls == C.LendUnit - 1 and money.CID2 == (100 - C.LendUnit) * PRICE, '10 枚借りて 1 枚入れる')
ok(M(ID).data.total == 1 and #M(ID).state.st.air == 1, 'コインが 1 枚落ちてくる')
drop(2); drop(2)
ok(M(ID).data.total == 1, '間隔を空けない投入は無視する')
run(860); drop(2)
ok(M(ID).data.total == 2, '少し早いだけなら通す')
run(860); drop(2)
ok(M(ID).data.total == 2, '早打ちを続けても平均では速くならない')
drop(1); drop(3)
ok(M(ID).data.total == 2, '座っていない人は投入できない')
run(2000)
for _, v in ipairs({ 'abc', 0 / 0, {} }) do drop(2, v) end
ok(M(ID).data.total == 2, 'おかしな位置は無視する')
drop(2, 1e9)
ok(M(ID).state.st.air[1].view[1] == math.floor(F.AimMax * 10000), '投入口の位置は端で止める')
run(1100); drop(2, -math.huge)
ok(M(ID).data.total == 4, '無限大でも壊れない')

-- ===== 4. お金の辻褄（遊んで立つまで） =====
do
  local before = money.CID2
  local s0 = lastSent('ta-arcade:pusher:seat', 2)[1].balls
  local total0, paid0 = M(ID).data.total, M(ID).data.paid
  run(1100)
  local lentYen = 0
  for _ = 1, 120 do
    local m0 = money.CID2
    drop(2, math.random(-2000, 2000)); lentYen = lentYen + m0 - money.CID2
    run(1100)
  end
  local d = M(ID).data
  ok(d.total - total0 == 120, '1.1 秒おきの投入は全部通る（' .. d.total - total0 .. '）')
  local balls = lastSent('ta-arcade:pusher:seat', 2)[1].balls
  -- ひとつ前の区間で落ちていた分があるので、持ち枚数は「前の値 ＋ 借りた ＋ 払い出し − 投入」になる
  ok(balls == s0 + lentYen // PRICE + (d.paid - paid0) - 120, '持ち枚数 = 前の値 ＋ 借りた ＋ 前へ落ちた − 投入')
  ok(d.paid > 0, '前へ落ちたコインが数えられる（' .. d.paid .. '）')
  ok(before - money.CID2 == lentYen, 'ほかに現金は動かない')
  run(1200)
  local m0 = money.CID2
  balls = lastSent('ta-arcade:pusher:seat', 2)[1].balls
  drop(2); r = call('pusher:leave', 2)
  if lastSent('ta-arcade:pusher:seat', 2)[1].lent then balls = balls + C.LendUnit; m0 = m0 - C.LendUnit * PRICE end
  ok(r.ok and r.yen == (balls - 1) * PRICE and money.CID2 == m0 + r.yen, '立つと、残りを現金で受け取る')
  ok(M(ID).seat == nil and M(ID).state.tail ~= nil, '落ちている途中のコインが片付くまで盤面は動く')
  ok(rowData(ID).owner == nil or rowData(ID).owner.balls == 0, '控えに、払い終えた分は残らない')
  local p1, m1 = M(ID).data.paid, money.CID2
  ok(untilRest(ID), '片付くと盤面が止まる')
  ok(money.CID2 - m1 == (M(ID).data.paid - p1) * PRICE, '立った後に前へ落ちた分も、その人に払う')
  local t = M(ID).state.st.t
  run(3000)
  ok(M(ID).state.st.t == t and t % F.Geo.period == F.Geo.period // 2, '止まった盤面は動かない（押し板は出きった所）')
  ok(M(ID).data.owner == nil and rowData(ID).owner == nil, '止まると控えも消える')
end

-- ===== 5. 抽選と当たり =====
local function sit(s) local x = call('pusher:sit', s, ID); ok(x.ok, '着席 ' .. s .. ' ' .. tostring(x.reason)); return x end
do
  local x = sit(1)
  ok(x.info.admin and x.info.admin.setting == 1, '管理者には設定が見える')
  ok(call('pusher:adminForce', 2, 'jackpot').ok == false, '管理者でない人は当たりを決められない')
  money.CID1 = 1000 * PRICE
  local d, g = M(ID).data, M(ID).state
  for _, k in ipairs({ 'small', 'mid', 'jackpot' }) do
    ok(call('pusher:adminForce', 1, k).info.admin.force == k, k .. ' を決められる')
    local n0, pool = d[k], d.pool
    local air, lamp = 0, false
    g.hold = g.hold + 1
    local q = 0
    for _ = 1, 100 do
      run(100)
      if g.queue > q then q = g.queue end
      if d[k] > n0 then break end
    end
    ok(d[k] == n0 + 1, k .. ' が 1 回数えられる')
    local want = k == 'jackpot' and pool or L.Coins[k]
    ok(g.queue <= want and g.queue >= want - 2, k .. ' の枚数が降る列に入る ' .. g.queue .. '/' .. want)
    if k == 'jackpot' then
      ok(d.pool == L.Pool.base, 'ジャックポットの積み立てが初めに戻る')
      ok(lastSent('ta-arcade:machineState')[3] == true, 'ジャックポットの間は台が光る')
    end
    for _ = 1, 600 do run(100); if g.queue == 0 then break end end
    ok(g.queue == 0, k .. ' のコインを降らせ終わる')
  end
  ok(lastSent('ta-arcade:machineState')[3] == false, '降らせ終わると明かりが消える')
  local small, last = false, d.history[1]
  for _, h in ipairs(d.history) do if h.t == 'small' then small = true end if h.t == 'jackpot' then last = h end end
  ok(#d.history >= 2 and #d.history == math.min(C.HistorySize, d.jackpot + d.mid) and not small and last.t == 'jackpot', '履歴は中当たりとジャックポットだけ')
  ok(#g.st.coins + #g.st.air <= F.MAX_COINS, '盤面の枚数は上限を超えない')
  -- 積み立て
  d.credit, d.pool = 0, 100
  for _ = 1, L.Pool.per do run(1100); drop(1, 0) end
  ok(d.pool == 101, ('%d 枚入れるごとに積み立てが 1 枚増える'):format(L.Pool.per))
end

-- ===== 6. 持ち枚数の上限 =====
do
  money.CID1 = 0
  local b = lastSent('ta-arcade:pusher:seat', 1)[1].balls
  ok(b > 0, '当たりで持ち枚数が増えている（' .. b .. '）')
  C.MaxCoins, C.CashOutUnit = 20, 5
  local g = M(ID).state
  g.queue = 60
  run(15000)
  local after = lastSent('ta-arcade:pusher:seat', 1)[1].balls
  ok(after <= 20 and money.CID1 > 0, '上限を超えた分は現金になる（' .. after .. ' 枚・' .. money.CID1 // PRICE .. ' 枚分）')
  C.MaxCoins, C.CashOutUnit = 1000, 100
end

-- ===== 7. 切断・払い出しの途中の交代 =====
do
  local g = M(ID).state
  g.queue = 40
  run(200)
  source = 1; handlers.playerDropped(); source = nil
  ok(M(ID).seat == nil and reasons[#reasons]:find('切断'), '切断すると精算される')
  local x = call('pusher:sit', 2, ID)
  ok(not x.ok and x.reason:find('払い出し中'), '前の人の払い出しが残っている間は座れない')
  ok(rowData(ID).owner and rowData(ID).owner.cid == 'CID1' and rowData(ID).owner.balls >= 30, '降る前の分が控えに残る（' .. rowData(ID).owner.balls .. '）')
  local m0, p0 = money.CID1, M(ID).data.paid
  ok(untilRest(ID), '片付いて止まる')
  ok(money.CID1 - m0 == (M(ID).data.paid - p0) * PRICE and money.CID1 > m0, '切断した人にも、後から落ちた分を払う')
  -- 同じ人がすぐ戻ると、続きから
  sit(1); money.CID1 = 50 * PRICE; g.queue = 30; run(300)
  call('pusher:leave', 1)
  run(4000)
  local tail = g.tail and g.tail.coins
  local y = sit(1)
  ok(tail and y.info.balls == tail and g.tail == nil, '同じ人がすぐ戻ると、残りを持って続きから遊べる（' .. tostring(tail) .. '）')
  run(20000)
end

-- ===== 8. 離れた・放置 =====
do
  pedPos[1] = FAR
  run(1500)
  ok(M(ID).seat == nil and lastSent('ta-arcade:pusher:left', 1)[1]:find('離れた'), '離れると精算される')
  pedPos[1] = NEAR
  untilRest(ID)
  sit(1)
  run(C.IdleLimit * 1000 - 3000)
  ok(M(ID).seat == 1, '投入が無くても、時間までは座っていられる')
  run(6000)
  ok(M(ID).seat == nil and lastSent('ta-arcade:pusher:left', 1)[1]:find('投入が無かった'), '長い間投入が無いと席が空く')
  untilRest(ID)
end

-- ===== 9. 払えないとき =====
do
  sit(2); money.CID2 = 10 * PRICE; drop(2)
  run(200)
  addFail = true
  call('pusher:leave', 2)
  ok(#unpaid == 1 and unpaid[1].amount == 9 * PRICE and money.CID2 == 0, '渡せなかった分は未払いに残る')
  addFail = false
  untilRest(ID)
  local m0 = money.CID2
  sit(2); run(100)
  ok(#unpaid == 0 and money.CID2 == m0 + 9 * PRICE, '次に座ると払い直される')
  call('pusher:leave', 2); untilRest(ID)
end

-- ===== 10. 撤去・停止・サーバー停止からの返金 =====
do
  sit(2); money.CID2 = 10 * PRICE; drop(2); run(500)
  M(ID).state.queue = 12
  run(1100)
  local g, s = M(ID).state, lastSent('ta-arcade:pusher:seat', 2)[1].balls
  local due = s + g.queue
  -- 落ちた: DB に残った控えのまま読み直す
  local saved = deep(rows)
  local kept = rowData(ID)
  ok(M(ID).data.owner.balls >= due and M(ID).data.owner.balls <= due + 8, '控えの枚数が合う')
  -- 正しく止めた: その場で精算する
  local m0 = money.CID2
  handlers.onResourceStop('ta-arcade')
  ok(money.CID2 == m0 + due * PRICE, '停止すると、降る前の分も含めて精算する')
  ok(rowData(ID).owner == nil, '停止の後は控えが無い（次の起動で二重に払わない）')
  -- 落ちた場合（控えがあるまま）
  threads, mail = {}, {}
  local field = #rowData(ID).field.c
  kept = rowData(ID); kept.owner = { cid = 'CID2', balls = 7 }
  rows[1].data = json.encode(kept)
  m0 = money.CID2
  bootServer(); run(100)
  ok(money.CID2 == m0 + 7 * PRICE and rowData(ID).owner == nil, '前に落ちたときの分を、起動で返す')
  ok(#M(ID).state.st.coins * 3 == field, '盤面は前の並びのまま')
  threads, mail = {}, {}
  m0 = money.CID2
  bootServer(); run(100)
  ok(money.CID2 == m0, 'もう一度起動しても二重に返さない')
  F, L = PusherField, PusherLottery
  -- 払い出しの途中での撤去
  sit(2); money.CID2 = 10 * PRICE; drop(2); run(500); M(ID).state.queue = 20; call('pusher:leave', 2)
  m0 = money.CID2
  local st = M(ID).state
  local coins = st.tail.coins + st.queue
  ok(call('admin:remove', 1, ID).ok, '席が空いていれば撤去できる')
  run(300)
  ok(money.CID2 == m0 + coins * PRICE and coins == 20, '撤去しても、降る前の分は払われる')
  -- 壊れたデータ
  rows[1] = { id = 50, game = 'pusher', x = 0, y = 0, z = 10, heading = 0, setting = 1, data = json.encode({ total = 'x', field = { p = 1, c = 'zz' } }) }
  threads, mail = {}, {}
  bootServer(); run(100)
  ok(M(50) and M(50).data.total == 0 and #M(50).state.st.coins > 180, '壊れたデータでも台は動く')
  call('admin:remove', 1, 50)
end

end

-- ===== 11. クライアントと一緒に動かす =====
local function clientPart()
  -- 2 人のクライアント（1 = 遊ぶ人、2 = 見ている人）。知らない命令は何もしない
  local function client(src, frameMs)
    local env, net, nui, props, seq, reg, ce = {}, {}, {}, {}, 0, nil, {}
    local keys = {}
    local full, me = 0, { net = net, nui = nui, props = props, keys = keys, env = env, nuiCb = {} }
    local AC = { machines = {}, busy = false, notes = {}, yen = tostring }
    function AC.registerGame(_, mod) reg = mod end
    function AC.notify(t) AC.notes[#AC.notes + 1] = t end
    for k, v in pairs({
      ArcadeClient = AC, cache = { ped = src }, source = 0,
      CreateObjectNoOffset = function(model) seq = seq + 1; props[seq] = { model = model, visible = true }; return seq end,
      DeleteEntity = function(o) props[o] = nil end,
      DoesEntityExist = function(o) return props[o] ~= nil end,
      SetEntityVisible = function(o, v) assert(props[o], '消えた物を触った').visible = v end,
      SetEntityCoordsNoOffset = function(o, x, y, z)
        assert(props[o], '消えた物を動かした')
        assert(x == x and y == y and z == z, '位置が壊れている')
        props[o].x, props[o].y, props[o].z = x, y, z
      end,
      GetOffsetFromEntityInWorldCoords = function(_, x, y, z) return vec3(x, y, z + 10) end,
      GetEntityCoords = function() return pedPos[src] end,
      IsDisabledControlPressed = function(_, k) return keys[k] == true end,
      IsDisabledControlJustPressed = function(_, k) if keys['j' .. k] then keys['j' .. k] = nil; return true end return false end,
      IsEntityDead = function() return false end, IsPedRagdoll = function() return false end, IsPedInAnyVehicle = function() return false end,
      SendNUIMessage = function(m) nui[#nui + 1] = m end,
      RegisterNUICallback = function(n, f) me.nuiCb[n] = f end,
      RegisterNetEvent = function(n, f) net[n] = f end,
      AddEventHandler = function(n, f) ce[n] = f end,
      TriggerServerEvent = function(n, ...) local a, c = copyArgs(...); if n:find('watch') and a[1] then me.asks = (me.asks or 0) + 1 end; post(function() fire(src, n, table.unpack(a, 1, c)) end) end,
      Wait = function(ms) Wait(math.max(ms, ms == 0 and frameMs or ms)) end,
      lib = { requestModel = function() return true end, callback = { await = function(n, _, ...)
        local a, res, got = { ... }, nil, false
        post(function() CreateThread(function() res = deep(callbacks[n](src, table.unpack(a))); post(function() got = true end) end) end)
        while not got do Wait(5) end
        return res
      end } },
    }) do env[k] = v end
    env.DrawTexturedPoly = function(...) me.polys = (me.polys or 0) + 1; for i = 1, 9 do assert(select(i, ...) == select(i, ...)) end end
    setmetatable(env, { __index = function(_, k) local v = _G[k]; if v ~= nil then return v end return function() end end })
    loadFile('client/pusher.lua', env)
    clientNet[src] = net
    me.AC, me.reg, me.events = AC, reg, ce
    function me.spawn(id)
      local m = { id = id, game = 'pusher', coords = vec3(0, 0, 10), heading = 30.0, obj = env.CreateObjectNoOffset('ta_pusher_machine') }
      AC.machines[id] = m
      reg.onSpawn(m)
    end
    function me.count(model) local n = 0; for _, p in pairs(props) do if p.model == model and p.visible then n = n + 1 end end return n end
    return me
  end
  local id = call('admin:place', 1, 'pusher', 0, 0, 10, 0, 6).id
  local a, b = client(1, 16), client(2, 33)
  a.spawn(id); b.spawn(id)
  run(3000)
  ok(a.count('ta_pusher_coin') == #M(id).state.st.coins, '近づくと、コインが 1 枚ずつ出る（' .. a.count('ta_pusher_coin') .. '）')
  ok(a.count('ta_pusher_pile') == 0 and a.count('ta_pusher_plate') == 1, '模型の山は隠れる')
  money.CID1 = 5000 * PRICE
  local opts = a.reg.targetOptions(id)
  ok(opts[1].canInteract(), 'ox_target の選択肢が出る')
  CreateThread(function() opts[1].onSelect() end)
  run(1500)
  ok(M(id).seat == 1 and a.AC.busy, 'ox_target から遊び始められる')
  local opened
  for _, m in ipairs(a.nui) do if m.action == 'pusher:open' then opened = m end end
  ok(opened and opened.info.balls == 0 and opened.price == PRICE, '画面が開く')
  a.asks, b.asks = 0, 0
  a.keys['j45'] = true -- 自動
  for i = 1, 40 do
    a.keys[34], a.keys[35] = i % 4 == 0, i % 4 == 2
    if i == 10 then M(id).state.force = 'mid'; M(id).state.hold = M(id).state.hold + 1 end
    if i == 20 then M(id).state.force = 'jackpot'; M(id).state.hold = M(id).state.hold + 1 end
    run(5000)
  end
  local d = M(id).data
  ok(d.total > 180, '自動で入れ続けられる（200 秒で ' .. d.total .. ' 枚）')
  ok(a.asks == 0 and b.asks == 0, '200 秒の間、盤面の取り直しは無い（計算が最後までサーバーと同じ。遊ぶ人 ' .. a.asks .. '・見る人 ' .. b.asks .. '）')
  ok(d.jackpot >= 1 and d.mid >= 1, 'ジャックポットと中当たりが出た（' .. d.jackpot .. '・' .. d.mid .. '・残り ' .. tostring(M(id).state.force) .. '）')
  -- 自動を止めて落ち着かせ、画面の持ち枚数とサーバーを比べる
  a.keys['j45'] = true; a.keys[34], a.keys[35] = nil, nil
  run(20000)
  local shown, sound
  for _, m in ipairs(a.nui) do if m.action == 'pusher:seat' then shown = m.info.balls end if m.action == 'pusher:sfx' then sound = sound or {}; sound[m.name] = true end end
  ok(shown == lastSent('ta-arcade:pusher:seat', 1)[1].balls, '画面の持ち枚数がサーバーと同じ（' .. tostring(shown) .. '）')
  for _, n in ipairs({ 'insert', 'peg', 'gate', 'land', 'front', 'reel', 'win' }) do ok(sound[n], '音 ' .. n .. ' が鳴る') end
  for _, m in ipairs(b.nui) do ok(m.action ~= 'pusher:sfx', '見ている人には音の合図を出さない') break end
  -- 便りが抜けたら取り直して戻る
  a.keys['j45'] = true; run(3000); lost = true; run(3000); lost = false; run(9000)
  ok(a.asks > 0, '便りが抜けると盤面を取り直す（' .. a.asks .. ' 回）')
  a.asks, b.asks = 0, 0; run(30000)
  ok(a.asks == 0 and b.asks == 0, '取り直した後は、また合う')
  -- 立つ
  a.keys['j45'] = true; run(200); a.keys['j177'] = true; run(1500)
  ok(M(id).seat == nil and not a.AC.busy and a.nui[#a.nui].action ~= nil, 'Backspace で精算して立つ')
  untilRest(id); run(3000)
  ok(a.count('ta_pusher_coin') == #M(id).state.st.coins, '止まった後のコインの数が合う（' .. a.count('ta_pusher_coin') .. '/' .. #M(id).state.st.coins .. '）')
  ok(b.count('ta_pusher_coin') == #M(id).state.st.coins, '見ている人の側も合う')
  -- 離れる・片付ける
  pedPos[2] = FAR; run(1500)
  ok(b.count('ta_pusher_coin') == 0 and b.count('ta_pusher_pile') == 1, '離れると、模型の山に戻る')
  ok(next(M(id).state.watchers) == 1 and next(M(id).state.watchers, 1) == nil, '離れた人には配らない')
  a.reg.onDespawn(a.AC.machines[id])
  local left = 0
  for _, p in pairs(a.props) do if p.model ~= 'ta_pusher_machine' then left = left + 1 end end
  ok(left == 0, '台を片付けると、押し板もコインも残らない（' .. left .. '）')
  a.AC.machines[id] = nil
  pedPos[2] = NEAR; run(2000)
  b.events.onResourceStop('ta-arcade'); clientNet = {}
  ok(b.count('ta_pusher_coin') == 0, '停止するとコインが消える')

  -- ===== 12. サーバーの負荷と通信の量 =====
  threads, mail = {}, {}
  local m = M(id)
  local st = F.unpack(deep(F.pack(m.state.st)))
  while #st.coins < 280 do F.drop(st, st.t + 1, (math.random() * 2 - 1) * 0.2, 0.05 + math.random() * 0.05); F.step(st) end
  local t0 = now()
  for _ = 1, 600 do F.step(st) end
  print(('負荷: 1 きざみ %.3f ms（%d 枚・wasm の Lua）→ 遊んでいる台 1 台で 1 秒あたり %.1f ms'):format((now() - t0) / 600, #st.coins, (now() - t0) / 600 * F.HZ))
  print(('盤面 1 回分の大きさ %d バイト、控えの JSON 約 %d バイト'):format(#F.pack(st).c, #table.concat(F.freeze(st).c, ',')))
end

local part = ARGS:match('part=(%a+)')
if part ~= 'client' then serverPart() end
if part ~= 'server' then clientPart() end
print(('コインプッシャー: %d 件成功 / %d 件失敗'):format(pass, fail))
if fail > 0 then error('失敗があります') end
