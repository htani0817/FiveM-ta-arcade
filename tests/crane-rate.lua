-- クレーンゲームの取れやすさを、本物の計算を何度も回して測る
-- node tests/lua-run.js tests/crane-rate.lua <設定> <狙いのずれ mm（コンマ区切り）> <回数> [箱に入れる数（省くと 54）]
-- node tests/lua-run.js tests/crane-rate.lua <設定> <狙いのずれ mm> <台の数> drain [何番目の並びから始めるか]
-- drain を付けると、54 個から 1 つの台で続けて遊び、全部取りきれるかを見る（補充が無いので、隅に残って取れない物が出ないか）
-- 狙う相手は「爪が届き、上にほかのカプセルが載っていない物」から無作為に選ぶ
load(SOURCES['shared/crane_physics.lua'], 'crane_physics')()
load(SOURCES['shared/crane_piles.lua'], 'crane_piles')()
local P, G = CranePhysics, CranePhysics.Geo
local grip, n, drain, fill = tonumber(ARGS[1]), tonumber(ARGS[3]), ARGS[4] == 'drain', tonumber(ARGS[4]) or G.count
math.randomseed(77 + grip)

local function targets(st)
    local c = {}
    for i = 1, G.count do
        local x, y = st.x[i], st.y[i]
        if not st.out[i] and x > G.minX and x < G.maxX and y > G.minY and y < G.maxY and not (x < G.chuteX + 0.05 and y < G.chuteY + 0.05) then
            local ok = true
            for j = 1, G.count do
                local dx, dy = st.x[j] - x, st.y[j] - y
                if j ~= i and not st.out[j] and st.z[j] > st.z[i] + 0.02 and dx * dx + dy * dy < 0.0081 then ok = false end
            end
            if ok then c[#c + 1] = i end
        end
    end
    return c
end

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- t 番目のカプセルを狙って 1 回遊ぶ。戻り値: 持ち上がったか、取れた数、かかったきざみ
local function play(st, t, off)
    local a, ph, am = math.random() * 6.28318, math.random() * 6.28318, math.random() * 0.006
    P.start(st, P.aim({ x = clamp(st.x[t] + math.cos(a) * off, G.minX, G.maxX), y = clamp(st.y[t] + math.sin(a) * off, G.minY, G.maxY),
        sx = math.cos(ph) * am, sy = math.sin(ph) * am, vx = 0, vy = 0 }), grip)
    local pl, lifted, steps = st.play, false, 0
    while P.step(st) do
        steps = steps + 1
        if pl.phase == 'top' and not lifted then
            for i = 1, G.count do if not st.out[i] and st.z[i] > G.top - 0.2 then lifted = true end end
        end
    end
    assert(P.valid(P.pack(st)), 'カプセルが台の外に出た')
    return lifted, #pl.wins, steps
end

local function left(st)
    local c = 0
    for i = 1, G.count do if not st.out[i] then c = c + 1 end end
    return c
end

if drain then
    local off = tonumber(ARGS[2]) / 1000
    local first = tonumber(ARGS[5]) or 1
    math.randomseed(77 * first + grip)
    for q = first, first + n - 1 do
        local st, plays, at, log, dry = P.new(CranePiles[(q - 1) % #CranePiles + 1]), 0, {}, {}, 0
        -- 150 回続けて 1 つも取れなければ「もう取れない」とみなす
        while left(st) > 0 and dry < 150 do
            local c = targets(st)
            if #c == 0 then -- 爪の真下に無ければ、届くいちばん近い所へ下ろす
                for i = 1, G.count do if not st.out[i] then c[#c + 1] = i end end
            end
            local _, got = play(st, c[math.random(#c)], off)
            plays = plays + 1
            dry = got > 0 and 0 or dry + 1
            for _, k in ipairs({ 40, 27, 13, 5, 0 }) do
                if left(st) <= k and not at[k] then at[k] = plays log[#log + 1] = ('残り%d:%d回' ):format(k, plays) end
            end
        end
        local rest = {}
        for i = 1, G.count do if not st.out[i] then rest[#rest + 1] = ('(%.3f, %.3f, %.3f)'):format(st.x[i], st.y[i], st.z[i]) end end
        print(('設定 %d 台 %d: %d 回で残り %d 個 %s %s'):format(grip, q, plays, left(st), table.concat(log, ' '), table.concat(rest, ' ')))
    end
    return
end

local line = ('設定 %d（%.3f）%d 個'):format(grip, P.Grip[grip], fill)
for o in ARGS[2]:gmatch('[^,]+') do
    local off = tonumber(o) / 1000
    local win, lift, wins, time, worst, open = 0, 0, 0, 0, 0, 0
    for q = 1, n do
        local st = P.new(P.stack(CranePiles[(q - 1) % #CranePiles + 1], fill))
        local c = targets(st)
        open = open + #c
        local lifted, got, steps = play(st, c[math.random(#c)], off)
        time, worst = time + steps, math.max(worst, steps)
        if lifted then lift = lift + 1 end
        if got > 0 then win, wins = win + 1, wins + got end
    end
    line = line .. (' | ずれ%2dmm 持ち上がる%3d%% 取れる%3d%%（%.2f 個） 平均%.1f秒 最長%.1f秒 狙える数%d'):format(o + 0, lift * 100 // n, win * 100 // n, wins / n, time / n / P.HZ, worst / P.HZ, open // n)
end
print(line)
