-- 模型（blender/build_pusher.py）が使う寸法と「コインの山」の並びを blender/pusher_layout.json に書き出す
-- node tests/pusher-run.js tests/pusher-layout.lua <書き出し先>
load(ROOT_READ('shared/pusher_field.lua'))()
load(ROOT_READ('server/pusher_lottery.lua'))()
local F = PusherField
local st = F.fresh(150, 3000, PusherLottery.Balls)
while F.pusherAt(st.t) < F.Geo.pushMax - 1e-9 do F.step(st, {}) end -- 押し板がいちばん出た所で止める
local g, c, b = {}, {}, {}
for k, v in pairs(F.Geo) do g[#g + 1] = ('"%s": %s'):format(k, v) end
table.sort(g)
for i, v in ipairs(st.coins) do c[i] = ('[%.4f, %.4f, %d, %d]'):format(v.x, v.y, v.l, v.s) end
for i, v in ipairs(st.balls) do b[i] = ('[%.4f, %.4f, %d, %d]'):format(v.x, v.y, v.c, v.s) end
WRITE(ARGS, ('{\n"push": %.4f,\n"geo": {%s},\n"balls": [%s],\n"coins": [%s]\n}\n')
    :format(F.pusherAt(st.t), table.concat(g, ', '), table.concat(b, ', '), table.concat(c, ', ')))
print('コイン', #st.coins, '玉', #st.balls, 'hash', F.hash(st))
