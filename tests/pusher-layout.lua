-- 模型（blender/build_pusher.py）が使う寸法と「コインの山」の並びを blender/pusher_layout.json に書き出す
-- node tests/pusher-run.js tests/pusher-layout.lua <書き出し先>
load(ROOT_READ('shared/pusher_field.lua'))()
local F = PusherField
local st = F.fresh(150, 3000)
while F.pusherAt(st.t) < F.Geo.pushMax - 1e-9 do F.step(st, {}) end -- 押し板がいちばん出た所で止める
local g, c, gates = {}, {}, {}
for k, v in pairs(F.Geo) do g[#g + 1] = ('"%s": %s'):format(k, v) end
table.sort(g)
for i, v in ipairs(st.coins) do c[i] = ('[%.4f, %.4f, %d, %d]'):format(v.x, v.y, v.l, v.s) end
for i, v in ipairs(F.Gates) do gates[i] = ('[%s, %s]'):format(v.x, v.half) end
local P = F.Pegs
WRITE(ARGS, ('{\n"push": %.4f,\n"geo": {%s},\n"pegs": {"rows": %d, "pitch": %s, "top": %s, "rowGap": %s, "r": %s, "exit": %s},\n"gates": [%s],\n"coins": [%s]\n}\n')
    :format(F.pusherAt(st.t), table.concat(g, ', '), P.rows, P.pitch, P.top, P.rowGap, P.r, P.exit, table.concat(gates, ', '), table.concat(c, ', ')))
print('コイン', #st.coins, 'hash', F.hash(st))
