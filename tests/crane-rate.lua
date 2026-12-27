-- クレーンゲームの取れやすさを、本物の計算を何度も回して測る
-- node tests/lua-run.js tests/crane-rate.lua <設定> <狙いのずれ mm（コンマ区切り）> <回数> [chain]
-- chain を付けると、1 つの台で続けて遊ぶ（並びが片寄って取れなくならないかを見る）
-- 狙う相手は「爪が届き、上にほかのカプセルが載っていない物」から無作為に選ぶ
load(SOURCES['shared/crane_physics.lua'], 'crane_physics')()
load(SOURCES['shared/crane_piles.lua'], 'crane_piles')()
local P, G = CranePhysics, CranePhysics.Geo
local grip, n, chain = tonumber(ARGS[1]), tonumber(ARGS[3]), ARGS[4] == 'chain'
math.randomseed(77 + grip)

local function targets(st)
    local c = {}
    for i = 1, G.count do
        local x, y = st.x[i], st.y[i]
        if x > G.minX and x < G.maxX and y > G.minY and y < G.maxY and not (x < G.chuteX + 0.05 and y < G.chuteY + 0.05) then
            local ok = true
            for j = 1, G.count do
                local dx, dy = st.x[j] - x, st.y[j] - y
                if j ~= i and st.z[j] > st.z[i] + 0.02 and dx * dx + dy * dy < 0.0081 then ok = false end
            end
            if ok then c[#c + 1] = i end
        end
    end
    return c
end

local line = ('設定 %d（%.3f）'):format(grip, P.Grip[grip])
for o in ARGS[2]:gmatch('[^,]+') do
    local off = tonumber(o) / 1000
    local win, lift, wins, time, worst, open = 0, 0, 0, 0, 0, 0
    local st
    for q = 1, n do
        if not chain or not st then st = P.new(CranePiles[(q - 1) % #CranePiles + 1]) end
        local c = targets(st)
        open = open + #c
        local t = c[math.random(#c)]
        local a, ph, am = math.random() * 6.28318, math.random() * 6.28318, math.random() * 0.006
        P.start(st, P.aim({ x = st.x[t] + math.cos(a) * off, y = st.y[t] + math.sin(a) * off,
            sx = math.cos(ph) * am, sy = math.sin(ph) * am, vx = 0, vy = 0 }), grip, math.random(1, 2147483646))
        local pl, lifted, steps = st.play, false, 0
        while P.step(st) do
            steps = steps + 1
            if pl.phase == 'top' and not lifted then
                for i = 1, G.count do if st.z[i] > G.top - 0.2 then lifted = true end end
            end
        end
        assert(P.valid(P.pack(st)), 'カプセルが台の外に出た')
        time, worst = time + steps, math.max(worst, steps)
        if lifted then lift = lift + 1 end
        if #pl.wins > 0 then win, wins = win + 1, wins + #pl.wins end
    end
    line = line .. (' | ずれ%2dmm 持ち上がる%3d%% 取れる%3d%%（%.2f 個） 平均%.1f秒 最長%.1f秒 狙える数%d'):format(o + 0, lift * 100 // n, win * 100 // n, wins / n, time / n / P.HZ, worst / P.HZ, open // n)
end
print(line)
