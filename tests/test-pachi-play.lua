-- パチンコ（server/pachi.lua・client/stage.lua・client/pachi.lua）の通しテスト。1 = 遊ぶ人、2 = 見ている人、3 = 後から来る人
-- node tests/lua-run.js tests/test-pachi-play.lua [seed]
math.randomseed(tonumber(ARGS[1]) or 1)
local W = load(ROOT_READ('tests/world.lua'), '@world')()
local ok, run = W.ok, W.run
W.server({ 'config.lua', 'shared/pachi_board.lua', 'server/main.lua', 'server/watch.lua', 'server/pachi_physics.lua', 'server/pachi_engine.lua', 'server/pachi.lua', 'server/start.lua' })
local C, A, B = Config.Pachi, Arcade, PachiBoard
run(1000)
local id = W.call('admin:place', 1, 'pachi', 0, 0, 10, 30, 1).id
local far = W.call('admin:place', 1, 'pachi', 60, 60, 10, 30, 1).id
local m = A.machines[id]
local files = { 'shared/pachi_board.lua', 'client/stage.lua', 'client/pachi.lua' }
local a, b = W.client(1, 16, files), W.client(2, 33, files)
for _, c in ipairs({ a, b }) do c.spawn(id); c.spawn(far) end
run(1500)

local function dui(c) return c.duis[#c.duis] end
local function lcdLast(c, kind) local l = dui(c).log; for i = #l, 1, -1 do if not kind or l[i].type == kind then return l[i] end end end
local function info() return a.last('pachi:tick') and a.last('pachi:tick').info or a.last('pachi:open').info end
local function near(x, y, e) return math.abs(x - y) < (e or 0.01) end
-- 台に見えている数字・持ち玉の計算が合うか（クライアントの表 v を直接見る）
local function view(c) return c.AC.stage.get(id) end

ok(#a.all('ta_pachi_ball') == 20 and a.count('ta_pachi_ball') == 0, '玉は 20 個を隠して用意する')
ok(a.count('ta_pachi_windmill') == 2 and a.count('ta_pachi_wing') == 2 and a.count('ta_pachi_door') == 1 and a.count('ta_pachi_handle') == 1, '近くの台だけに動く部品が出る')
ok(#a.all('ta_pachi_still') == 2 and a.count('ta_pachi_still') == 1, '遠くの台は動かない部品のまま')
ok(#a.duis == 1 and #b.duis == 1 and a.duis[1].url:find('pachi_lcd.html'), '液晶は 1 人に 1 枚')
ok(lcdLast(a, 'state').info.seated == false, '空いている台の液晶は待機の画面')
ok(m.watchers[1] and m.watchers[2] and not A.machines[far].watchers, 'サーバーは、近くで見ている人だけを覚える')
local moves = a.moves; run(2000)
ok(a.count('ta_pachi_ball') == 0, '空いている台に玉は飛ばない')

-- 座る
W.money.CID1 = 200 * C.BallPrice
local cash0 = W.money.CID1
a.pick(id, 1); run(1500)
ok(m.seat == 1 and a.AC.busy, 'ox_target から座れる')
local o, g = C.SitOffset, Config.Games.pachi
ok(a.sit and #(a.sit.pos - vec3(o.x, o.y, o.z + 10)) < 1e-6 and a.sit.h == 30.0, '椅子の座面に、台を向いて座る')
ok(g.chair == 'ta_pusher_chair' and g.chairOffset.x == o.x and g.chairOffset.y == o.y, '座る位置が椅子の真上にある')
ok(a.last('pachi:open') and not b.last('pachi:open'), '遊ぶ人にだけ画面が開く')
ok(#(a.cam - vec3(0, 0, 10)) < 2.2, 'カメラが台へ寄る')
ok(lcdLast(a, 'state').info.seated and lcdLast(b, 'state').info.seated, '座ると、2 人の液晶が遊技中になる')
b.AC.machines[id].busy = true
ok(not b.AC.games.pachi.targetOptions(id)[1].canInteract(), '使用中の台には座れない')
ok(W.money.CID1 == cash0 and not a.last('pachi:tick'), '座っただけでは打たない・払わない')

-- 打つ
a.keys.j22 = true
local most, sawB, mill, bad, minB = 0, 0, false, 0, 1e9
local lo, hi = 1e9, -1e9
run(30000, function()
  most = math.max(most, a.count('ta_pachi_ball')); sawB = math.max(sawB, b.count('ta_pachi_ball'))
  for _, p in ipairs(a.all('ta_pachi_ball')) do if p.visible then
    local k, z = math.rad(30), p.z - 10 -- 台の向き（30 度）を戻して、台から見た位置にする
    local x, y = p.x * math.cos(k) + p.y * math.sin(k), p.y * math.cos(k) - p.x * math.sin(k)
    lo, hi = math.min(lo, z), math.max(hi, z)
    if math.abs(x) > 0.215 or z < 1.02 or z > 1.47 or not near(y, -0.2345, 1e-6) then bad = bad + 1 end
  end end
  if view(a) and view(a).mill[1].v > 5 or view(a).mill[2].v < -5 or view(a).mill[1].v < -5 then mill = true end
  local n = view(a).total or 0
  local f = 0
  for _, s in ipairs(view(a).fly) do f = f + s.pay end
  if n - f < 0 then minB = -1 end
end)
ok(most >= 3 and most <= 20, ('玉が同時に何個も飛ぶ（最大 %d）'):format(most))
ok(sawB >= 3, ('見ている人にも玉が見える（最大 %d）'):format(sawB))
ok(bad == 0, ('玉が盤面の外へ出ない（%d 回はみ出し。高さ %.3f〜%.3f）'):format(bad, lo, hi))
ok(mill, '玉が当たると風車が回る')
ok(minB ~= -1, '持ち玉の表示が負にならない')
ok(W.money.CID1 < cash0 and (cash0 - W.money.CID1) % (C.LendUnit * C.BallPrice) == 0, '玉は 25 個ずつ現金から借りる')
ok(a.last('pachi:power') == nil and view(a).handleA > 30 and view(b).handleA > 30, 'ハンドルが回って見える')
local shots = a.msgs['ta-arcade:pachi:shoot'] or 0
ok(shots >= 45 and shots <= 51, ('打ち出しは 0.6 秒に 1 回（30 秒で %d 回）'):format(shots))
-- 見ている人へ配る中身
local tick = W.lastSent('ta-arcade:pachi:tick', 2)[2]
ok(tick.shot and tick.info.balls and tick.info.cash == nil and tick.info.admin == nil and tick.info.data == nil and tick.info.setting == nil and tick.info.owner == nil, '見ている人へ、現金や管理者の設定を配らない')
ok(W.lastSent('ta-arcade:pachi:tick', 1) == nil, '遊んでいる本人には二重に送らない')
for _, d in ipairs({ dui(a), dui(b) }) do for _, x in ipairs(d.log) do
  if x.info then ok(x.info.cash == nil and x.info.admin == nil and x.info.balls == nil, '液晶へは要る分だけ渡す'); break end
end end

-- 強さ
a.keys[175] = true; run(400); a.keys[175] = nil; run(900)
local p = a.last('pachi:power').power
ok(p > 38 and p < 52 and a.kvp.pachi_power == p, ('→ で強くなり、強さを覚える（%d）'):format(p))
a.keys.j172 = true; run(100); ok(a.last('pachi:power').power == 92 and a.kvp.pachi_power == p, '↑ で右打ち。左の強さは消えない')
a.keys.j173 = true; run(100); ok(a.last('pachi:power').power == p, '↓ で元の強さに戻る')

-- 止める。届いた玉まで数が合う
a.keys.j22 = true; run(200)
ok(a.last('pachi:fire').on == false, 'Space でもう一度押すと止まる')
run(12000)
ok(#view(a).fly == 0 and a.count('ta_pachi_ball') == 0 and b.count('ta_pachi_ball') == 0, '玉がすべて落ちると消える')
ok(near(view(a).handleA, 0) and near(view(b).handleA, 0), 'ハンドルが戻る')
local w1 = W.call('admin:place', 1, 'pachi', 90, 90, 10, 0, 1) -- 台を足しても影響しない
ok(w1 and view(a).total == info().balls + info().inflight, '台の持ち玉の数字がサーバーと合う')
ok(view(b).total == view(a).total, ('見ている人の台の数字も同じ（%s / %s）'):format(view(b).total, view(a).total))
local nshot = a.msgs['ta-arcade:pachi:shoot']; run(2000)
ok(a.msgs['ta-arcade:pachi:shoot'] == nshot, '止めている間は打たない')

-- 大当たり（確実に当たり）。変動 → 大当たり → アタッカー → 確変
W.money.CID1 = 3000 * C.BallPrice
W.call('pachi:adminForce', 1, 'kakuhen')
a.keys.j22 = true
local hit = run(240000, function() return m.state.jackpot ~= nil end)
ok(hit, 'ヘソに入って大当たりになる')
W.call('pachi:adminForce', 1, nil)
local spinEv = 0
for _, x in ipairs(dui(b).log) do for _, e in ipairs(x.events or {}) do if e.t == 'spin' then spinEv = spinEv + 1 end end end
ok(spinEv > 0, '見ている人の液晶にも変動が届く')
run(1500)
ok(lcdLast(a).info.jackpot and lcdLast(b).info.jackpot, '2 人の液晶が大当たりになる')
a.keys.j172 = true
local door, doorB, balls0 = 0, 0, info().balls
local fin = run(300000, function()
  door = math.max(door, view(a).doorK); doorB = math.max(doorB, view(b).doorK)
  return m.state.jackpot == nil
end)
ok(fin and door == 1 and doorB == 1, 'アタッカーが開き、2 人とも見える')
ok(info().balls > balls0 + 300, ('出玉が増える（%d → %d）'):format(balls0, info().balls))
run(1500)
ok(m.state.mode == 'kakuhen' and view(a).wingK == 1 and view(b).wingK == 1 and view(a).doorK == 0, '確変になり、電チューが開き、アタッカーは閉じる')
ok(view(a).hits == 1 and view(b).hits == 1, '大当たりの回数が台に出る')
ok(next(b.sounds()) == nil and #b.nui == 0, '見ている人の画面には何も送らない')

-- 途中から見た人
local c = W.client(3, 16, files); c.spawn(id); run(2500)
ok(view(c) and view(c).wingK == 1 and lcdLast(c, 'state').info.mode == 'kakuhen', '途中から見た人にも、確変中の台が見える')
ok(c.count('ta_pachi_ball') > 0, '途中から見た人にも玉が見える')

-- 便りが抜けても続く
W.lost = true; run(3000); W.lost = false; run(3000)
ok(math.abs(view(b).total - view(a).total) <= 15, '便りが抜けた後も、次の便りで数字が合う')

-- 台から離れて戻る・自分の台を出し直す
a.despawn(id); run(1500)
ok(m.seat == nil and not a.AC.busy and not a.sit and #a.all('ta_pachi_ball') == 0, '台が片付くと精算して席を立ち、部品が残らない')
ok(not dui(a).gone and dui(a).log[#dui(a).log].type == 'off', '液晶は少しの間とっておき、描くのは止める')
ok(view(b).power == 0 and lcdLast(b).info.seated == false, '立ったことが見ている人にも伝わる')
a.spawn(id); run(1500)
ok(#a.duis == 1 and #a.all('ta_pachi_ball') == 20, 'すぐ戻れば液晶を使い回す')

-- 精算
W.money.CID1 = 100 * C.BallPrice
a.pick(id, 1); run(1500); a.keys.j22 = true; run(8000); a.keys.j22 = true; run(12000)
local mid, bal = W.money.CID1, info().balls + info().inflight
a.keys.j177 = true; run(1500)
local so = C.StandOffset
ok(m.seat == nil and W.money.CID1 == mid + bal * C.BallPrice, ('精算して持ち玉 %d 個を受け取る'):format(bal))
ok(not a.sit and a.warp and #(a.warp - vec3(so.x, so.y, so.z + 10)) < 1e-6, '椅子の後ろに降りる')
ok(a.last('pachi:close') and not a.focus, '画面が閉じる')

-- 打ちながら席を立つ・現金が無い・倒れた・切断
a.pick(id, 1); run(1500); a.keys.j22 = true; run(5000)
a.keys.j177 = true; run(1500)
local n1 = a.msgs['ta-arcade:pachi:shoot']; run(3000)
ok(m.seat == nil and a.msgs['ta-arcade:pachi:shoot'] == n1, '打ちながら立つと、打ち出しも止まる')
run(8000); ok(a.count('ta_pachi_ball') == 0, '残った玉も落ちて消える')
W.money.CID1 = 0
a.pick(id, 1); run(1500); a.keys.j22 = true; run(1500)
ok(a.last('pachi:deny') and a.last('pachi:fire').on == false and W.money.CID1 == 0, '現金が無ければ打たずに知らせる')
a.dead = true; run(1500); ok(m.seat == nil and not a.AC.busy, '倒れると席を立つ'); a.dead = false
W.money.CID1 = 100 * C.BallPrice
a.pick(id, 1); run(1500); a.keys.j22 = true; run(6000)
local pocket = m.data.owner.balls
mid = W.money.CID1
W.emit('playerDropped', 1); run(1500)
ok(m.seat == nil and m.data.owner == nil and W.money.CID1 >= mid + (pocket - 1) * C.BallPrice, '切断しても持ち玉の分を返す')
run(3000); ok(not a.AC.busy, 'サーバーの側で席が無ければ、画面も閉じる')

-- 離れる・止める
W.pedPos[2] = W.FAR; run(1200)
ok(#b.all('ta_pachi_ball') == 0 and not m.watchers[2] and b.count('ta_pachi_still') == 2, '離れると部品を片付け、動かない部品に戻る')
ok(not dui(b).gone, '離れてすぐは液晶を消さない'); run(21000); ok(dui(b).gone, '20 秒たつと液晶を消す')
W.pedPos[2] = W.NEAR; run(2500)
ok(#b.duis == 2 and not dui(b).gone and lcdLast(b, 'state'), '戻ると液晶を作り直す')
local log = #dui(a).log; run(6000)
ok(#dui(a).log - log <= 8, ('空いた台の液晶へは送り続けない（6 秒で %d 回）'):format(#dui(a).log - log))
local polys = a.polys; run(3000)
print(('遊んでいない台 1 台の描画: 1 コマあたり %.1f 枚の三角形'):format((a.polys - polys) / (3000 / 22)))
for _, x in ipairs({ a, b, c }) do x.stop() end
run(100)
ok(#a.all('ta_pachi_[bwdh]') + #b.all('ta_pachi_[bwdh]') + #c.all('ta_pachi_[bwdh]') == 0, '停止すると部品が消える')
ok(dui(a).gone and dui(b).gone and dui(c).gone, '停止すると液晶も消える')

-- 2 台の間を歩く: 近い方だけが動き、液晶は 1 枚を使い回す
W.pedPos[3] = W.NEAR
local near2 = W.call('admin:place', 1, 'pachi', 6, 0, 10, 0, 1).id
local d = W.client(3, 16, files); d.spawn(id); d.spawn(near2); run(2500)
local st = d.AC.stage
ok(st.get(id) and not st.get(near2), '近い方の台だけが動く')
W.pedPos[3] = vec3(6, -0.9, 10); run(2500)
ok(st.get(near2) and not st.get(id) and #d.duis == 1 and lcdLast(d).type ~= 'off', '隣の台へ移ると、液晶もそちらに映る')
run(25000); ok(not dui(d).gone and #d.all('ta_pachi_ball') == 20, '使っている間は液晶を消さない')
d.stop()
W.finish('パチンコ')
