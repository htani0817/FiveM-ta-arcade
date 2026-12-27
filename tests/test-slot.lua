-- スロット（server/slot.lua・client/stage.lua・client/slot.lua）の通しテスト。1 = 遊ぶ人、2 = 見ている人
-- node tests/lua-run.js tests/test-slot.lua [seed]
math.randomseed(tonumber(ARGS[1]) or 1)
local W = load(ROOT_READ('tests/world.lua'), '@world')()
local ok, run = W.ok, W.run
W.server({ 'config.lua', 'shared/slot_engine.lua', 'server/main.lua', 'server/watch.lua', 'server/slot.lua', 'server/start.lua' })
SlotEngine.warmup = function() end
local E, C, A = SlotEngine, Config.Slot, Arcade
run(1000)
local id = W.call('admin:place', 1, 'slot', 0, 0, 10, 30, 1).id
local far = W.call('admin:place', 1, 'slot', 60, 60, 10, 30, 1).id
local m = A.machines[id]
local files = { 'client/stage.lua', 'client/slot.lua' }
local a, b = W.client(1, 16, files), W.client(2, 33, files)
for _, c in ipairs({ a, b }) do c.spawn(id); c.spawn(far) end
run(1500)
local STEP = 360 / 21

-- リールの向きから、下段に見えている位置を読む
local function shown(c, i)
  local p = c.all('ta_slot_reel_' .. ({ 'l', 'c', 'r' })[i])[1]
  return p and (p.pitch / STEP - 1) % 21
end
local function same(c, pos)
  for i = 1, 3 do
    local d = (shown(c, i) - pos[i] + 10.5) % 21 - 10.5
    if math.abs(d) > 0.02 then return false end
  end
  return true
end

ok(#a.all('ta_slot_reel') == 3 and a.count('ta_slot_btn') == 3 and a.count('ta_slot_lever') == 1, '近くの台だけに、リール・ボタン・レバーが出る')
ok(#a.all('ta_slot_still') == 2 and a.count('ta_slot_still') == 1, '遠くの台は動かないリールのまま')
ok(m.watchers[1] and m.watchers[2] and not A.machines[far].watchers, 'サーバーは、近くで見ている人だけを覚える')
ok(same(a, { 17, 3, 3 }), '最初の出目は動かないモデルと同じ')
ok(a.asks == 1, '状態を頼むのは 1 回だけ（' .. a.asks .. '）')

-- 座る
W.money.CID1 = 1000 * C.MedalPrice
a.pick(id, 1); run(1500)
ok(m.seat == 1 and a.AC.busy, 'ox_target から座れる')
local o = C.SitOffset
ok(a.sit and #(a.sit.pos - vec3(o.x, o.y, o.z + 10)) < 1e-6 and a.sit.h == 30.0, '椅子の座面に、台を向いて座る')
local g = Config.Games.slot
ok(g.chair == 'ta_pusher_chair' and g.chairOffset.x == o.x and g.chairOffset.y == o.y, '座る位置が椅子の真上にある')
ok(a.last('slot:open') and a.last('slot:open').info.credit == 0 and not b.last('slot:open'), '遊ぶ人にだけ画面が開く')
ok(#(a.cam - vec3(0, 0, 10)) < 2.2, 'カメラが台へ寄る')
b.AC.machines[id].busy = true
ok(not b.AC.games.slot.targetOptions(id)[1].canInteract(), '使用中の台には座れない')

local STOP = { 174, 173, 175 }
local function force(t) for i = 1, 6 do C.Lottery[i] = t end end
-- 1 ゲーム遊ぶ。order = 押す順、gap = 押す間隔。戻り値: 結果の便り
local function game(order, gap, aim)
  local before = select(2, W.lastSent('ta-arcade:slot:result')) or 0
  a.keys.j22 = true
  if not run(6000, function() return m.state.game ~= nil end) then return nil end
  run(500)
  for _, i in ipairs(order) do
    if aim then -- 目押し: 止まる位置が狙いの範囲に来るまで待つ
      run(3000, function() local x = shown(a, i); return x and math.floor((aim[i] - x) % 21) == 2 end)
    end
    a.keys['j' .. STOP[i]] = true
    run(gap or 180)
  end
  run(3500)
  local r, n = W.lastSent('ta-arcade:slot:result')
  return n and n > before and r[2] or nil
end

force({})
local cash = W.money.CID1
local orders = { { 1, 2, 3 }, { 3, 2, 1 }, { 2, 1, 3 }, { 1, 3, 2 } }
local good, watch, n = 0, 0, 0
for i = 1, 8 do
  local r = game(orders[i % 4 + 1], 60 + i * 37)
  if r then
    n = n + 1
    if same(a, r.stops) then good = good + 1 end
    if same(b, r.stops) then watch = watch + 1 end
  end
end
ok(n == 8 and good == 8, ('遊ぶ人のリールが、サーバーの答えと同じ位置で止まる（%d/%d）'):format(good, n))
ok(watch == 8, ('見ている人のリールも同じ位置で止まる（%d/%d）'):format(watch, n))
ok(W.money.CID1 == cash - 8 * 3 * C.MedalPrice, '1 ゲームに 3 枚ずつ払う')
ok(a.last('slot:seat').info.cash == W.money.CID1, '画面の所持金が合う')

-- 先に止める前の見た目: 回っている間は動き続ける
a.keys.j22 = true
run(6000, function() return m.state.game ~= nil end); run(700)
local x0, y0 = shown(a, 1), shown(b, 1); run(50)
ok(shown(a, 1) ~= x0 and shown(b, 1) ~= y0, '回っている間は両方の画面で動く')
a.keys.j174 = true; run(700)
ok(m.state.game.stopped[1] and not m.state.game.stopped[2], '1 つ目を止めたことがサーバーへ届く')
local s1 = m.state.game.stopped[1]
ok(math.abs((shown(b, 1) - s1 + 10.5) % 21 - 10.5) < 0.02 and shown(b, 2) ~= s1, '見ている人の側でも、1 つ目だけ止まる')
a.keys.j177 = true; run(400)
ok(m.seat == 1 and a.AC.notes[#a.AC.notes]:find('止まってから'), '回っている間は精算できない')
-- 途中から近づいた人
local c = W.client(3, 16, files); c.spawn(id); run(1200)
ok(math.abs((shown(c, 1) - s1 + 10.5) % 21 - 10.5) < 0.02, '途中から見た人にも、止まったリールは止まって見える')
local z = shown(c, 2); run(40); ok(shown(c, 2) ~= z, '残りのリールは回って見える')
a.keys.j173 = true; run(150); a.keys.j175 = true; run(2500)
local r = W.lastSent('ta-arcade:slot:result')[2]
ok(same(a, r.stops) and same(b, r.stops) and same(c, r.stops), '3 人とも同じ出目になる')

-- ベルとリプレイ
force({ bell = 1.0000001 })
r = game({ 1, 2, 3 })
ok(r.got == 'bell' and a.last('slot:seat').info.credit == 8, 'ベルで 8 枚')
local snd = a.sounds()
ok(snd.medal == 8 and snd.stop and snd.lever and snd.bet, '払い出しは 1 枚ずつ数える（' .. tostring(snd.medal) .. '）')
ok(next(b.sounds()) == nil, '見ている人には音の合図を出さない')
local before = a.polys; run(1000); ok(a.polys - before > 100, '台の数字と、そろった線を描く')
force({ replay = 1.0000001 }); r = game({ 3, 1, 2 }); force({})
ok(r.got == 'replay', 'リプレイがそろう')
cash = W.money.CID1; local credit = a.last('slot:seat').info.credit
r = game({ 1, 2, 3 })
ok(W.money.CID1 == cash and a.last('slot:seat').info.credit == credit, 'リプレイの次は払わない')

-- ボーナス: 告知ランプ → 目押し → 消化
force({ big = 1.0000001 }); C.LampPreChance = 0
r = game({ 1, 2, 3 })
if r.got ~= 'big' then
  run(2500)
  ok(a.AC.machines[id].lamp == true and a.count('ta_slot_lamp') == 1 and b.count('ta_slot_lamp') == 1, '当たると告知ランプが灯る（周りからも見える）')
  force({})
  -- 赤い 7 の位置を狙う
  local aim = E.findStops('big')
  for _ = 1, 4 do r = game({ 1, 2, 3 }, 200, aim); if r and r.got == 'big' then break end end
end
ok(r and r.got == 'big' and m.state.mode == 'big', '目押しで 7 がそろい、BIG が始まる')
ok(a.sounds().bonus == 1, 'ボーナスの音楽が鳴る')
run(1500); ok(a.count('ta_slot_lamp') == 0, '始まるとランプは消える')
force({})
for _ = 1, 60 do r = game({ 1, 2, 3 }, 90); if m.state.mode == 'normal' then break end end
ok(m.state.mode == 'normal' and a.sounds().bonusEnd == 1, 'BIG が終わる')

-- 管理パネル・視点・消音
a.keys.j0 = true; run(1200); ok(#(a.cam - vec3(0, 0, 10)) > 2.0, 'V で台の全体を見る'); a.keys.j0 = true; run(1200)
a.keys.j244 = true; run(100); ok(a.last('hud:mute') ~= nil, 'M で音を切り替える')
a.keys.j47 = true; run(100)
ok(a.last('slot:panel') and a.focus, 'G で管理パネル')
a.keys.j22 = true; run(500); ok(m.state.game == nil, 'パネルを開いている間はレバーを叩かない')
CreateThread(function() a.nuiCb['slotAdmin:force']({ mode = 'reg' }, function(x) a.reply = x end) end); run(600)
ok(a.reply and a.reply.info.admin.force == 'reg', '確実に当たりを入れる')
a.keys.j22 = nil
a.nuiCb['slotAdmin:close']({}, function() end); a.keys.j177 = true; run(300)
ok(m.seat == 1, 'パネルを閉じた Esc で席を立たない'); a.keys.j177 = nil; run(500)
r = game({ 2, 3, 1 })
ok(r.got == 'reg' and same(a, r.stops) and same(b, r.stops), '確実に当たりは、どこを押してもそろう')
CreateThread(function() a.nuiCb['slotAdmin:force']({}, function() end) end); run(400)

-- 便りが抜けても、次のゲームで合う
W.lost = true; game({ 1, 2, 3 }); W.lost = false
r = game({ 1, 2, 3 }); ok(same(b, r.stops), '便りが抜けた後も、次のゲームで見た目が合う')

-- 精算
cash, credit = W.money.CID1, a.last('slot:seat').info.credit
a.keys.j177 = true; run(1500)
local so = C.StandOffset
ok(m.seat == nil and not a.AC.busy and W.money.CID1 == cash + credit * C.MedalPrice, ('精算してクレジット %d 枚を受け取る'):format(credit))
ok(not a.sit and a.warp and #(a.warp - vec3(so.x, so.y, so.z + 10)) < 1e-6, '椅子の後ろに降りる')
ok(a.last('slot:close') and not a.focus, '画面が閉じる')

-- 倒れた・台が消えた・サーバーの側で席が空いた
a.pick(id, 1); run(1500); a.dead = true; run(1500)
ok(m.seat == nil and not a.AC.busy, '倒れると席を立つ'); a.dead = false
a.pick(id, 1); run(1500); a.despawn(id); run(1500)
ok(m.seat == nil and not a.AC.busy and not a.sit, '台が片付くと席を立つ')
ok(#a.all('ta_slot_reel') == 0 and #a.all('ta_slot_btn') == 0, '片付いた台の部品が残らない')
a.spawn(id); run(1500)
ok(#a.all('ta_slot_reel') == 3, 'もう一度近づくとまた出る')

-- 離れる
W.pedPos[2] = W.FAR; run(1200)
ok(#b.all('ta_slot_reel') == 0 and not m.watchers[2] and b.count('ta_slot_still') == 2, ('離れると部品を片付け、動かないリールに戻る（部品 %d・動かないリール %d）'):format(#b.all('ta_slot_reel'), b.count('ta_slot_still')))
local moves, polys = a.moves, a.polys; run(3000)
ok(a.moves == moves, '止まっている台では、部品を動かす命令を出さない（' .. (a.moves - moves) .. '）')
print(('遊んでいない台 1 台の描画: 1 コマあたり %.1f 枚の三角形'):format((a.polys - polys) / (3000 / 22)))
W.emit('playerDropped', 3); ok(not m.watchers[3], '落ちた人は見ている人から外れる')
for _, x in ipairs({ a, b, c }) do x.stop() end
ok(#a.all('ta_slot_reel') + #b.all('ta_slot_reel') + #c.all('ta_slot_btn') == 0, '停止すると部品が消える')
W.finish('スロット')
