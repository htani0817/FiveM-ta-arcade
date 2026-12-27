-- ta-arcade サーバー: 近くで見ている人を台ごとに覚え、その人たちにだけ台の動きを知らせる
-- ゲームの処理に watch = { range = メートル, state = function(m) 今の状態 end } があるゲームだけが使う
local A = Arcade

local MAX_PER_PLAYER = 10 -- 1 人が同時に見られる台の数（クライアントはスロット 6・パチンコ 1・クレーンゲーム 2 まで）
local AGAIN_MS = 400      -- 同じ台を頼み直せる間隔

local watching = {} -- [src] = { [台の id] = 頼んだ時刻 }
local asked = {}    -- [src] = { [台の id] = 最後に頼んだ時刻 }

local function drop(src, id)
    local list = watching[src]
    if not list or not list[id] then return end
    list[id] = nil
    if not next(list) then watching[src] = nil end
    local m = A.machines[id]
    if m and m.watchers then m.watchers[src] = nil end
end

function A.watchDrop(src)
    for id in pairs(watching[src] or {}) do drop(src, id) end
    asked[src] = nil
end

RegisterNetEvent('ta-arcade:watch', function(id, on)
    local src = source
    id = tonumber(id)
    local m = id and A.machines[id]
    if not m then return end
    if on ~= true then return drop(src, id) end
    local w = A.games[m.game].watch
    if not w then return end
    local now = A.now()
    local last = asked[src]
    if last and last[id] and now - last[id] < AGAIN_MS then return end
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 or #(GetEntityCoords(ped) - m.coords) > w.range then return drop(src, id) end
    local list = watching[src] or {}
    if not list[id] then
        local n = 0
        for other in pairs(list) do
            if A.machines[other] then n = n + 1 else list[other] = nil end -- 撤去された台は数えない
        end
        if n >= MAX_PER_PLAYER then return end
    end
    asked[src] = last or {}
    asked[src][id] = now
    list[id] = now
    watching[src] = list
    m.watchers = m.watchers or {}
    m.watchers[src] = true
    TriggerClientEvent('ta-arcade:watchState', src, id, w.state(m))
end)

-- 見ている人へ知らせる（遊んでいる本人は、自分の操作の答えで分かるので除く）
function A.tell(m, event, ...)
    for src in pairs(m.watchers or {}) do
        if src ~= m.seat then TriggerClientEvent(event, src, m.id, ...) end
    end
end

function A.watched(m)
    for src in pairs(m.watchers or {}) do
        if src ~= m.seat then return true end
    end
    return false
end

AddEventHandler('playerDropped', function() A.watchDrop(source) end)
AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    src = tonumber(src)
    if src then A.watchDrop(src) end
end)
