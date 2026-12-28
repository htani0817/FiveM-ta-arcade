-- FiveM の疑似環境（スロットとパチンコの通しテストで使う）。サーバーとクライアントの両方を本物のコードのまま動かす
-- 時計とスレッドは Wait の長さを守り、間の便りは送った順のまま 30〜90ms 遅れて届く
-- 使い方: local W = load(ROOT_READ('tests/world.lua'), 'world')()
local W = { sent = {}, clientNet = {}, clients = {} }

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
json = { encode = ser, decode = function(s) return load('return ' .. s)() end }

-- ---- 時計とスレッド ----
local clock, threads = 100000, {}
function GetGameTimer() return clock end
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

local mail, lastAt = {}, 0
W.lost = false
local function post(fn)
  lastAt = math.max(lastAt, clock + math.random(30, 90))
  mail[#mail + 1] = { at = lastAt, fn = fn }
end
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
W.deep = deep

local FRAME = 11
function W.run(ms, each)
  local till = clock + ms
  while clock < till do
    clock = clock + FRAME
    while mail[1] and mail[1].at <= clock do table.remove(mail, 1).fn() end
    for i = 1, #threads do
      local t = threads[i]
      if t.at <= clock and coroutine.status(t.co) ~= 'dead' then resume(t) end
    end
    for i = #threads, 1, -1 do if coroutine.status(threads[i].co) == 'dead' then table.remove(threads, i) end end
    if each and each() then return true end
  end
  return false
end

-- ---- サーバーの FiveM ----
function TriggerClientEvent(name, target, ...)
  local a, n = copyArgs(...)
  W.sent[#W.sent + 1] = { name = name, to = target, a = a }
  for src, net in pairs(W.clientNet) do
    if (target == -1 or target == src) and net[name] and not W.lost then
      post(function() net[name](table.unpack(a, 1, n)) end)
    end
  end
end
local handlers, serverNet = {}, {}
function AddEventHandler(name, fn) handlers[name] = handlers[name] or {}; table.insert(handlers[name], fn) end
function RegisterNetEvent(name, fn) serverNet[name] = fn end
function W.emit(name, src, ...) source = src; for _, f in ipairs(handlers[name] or {}) do f(...) end; source = nil end
function W.fire(src, name, ...) source = src; assert(serverNet[name], name)(...); source = nil end
function GetPlayerName(s) return 'player' .. s end
function GetCurrentResourceName() return 'ta-arcade' end
function IsPlayerAceAllowed(s) return tostring(s) == '1' and 1 or 0 end
source = nil

W.NEAR, W.FAR = vec3(0.2, -0.9, 10), vec3(80, 80, 10)
W.pedPos = { W.NEAR, W.NEAR, W.NEAR }
function GetPlayerPed(s) return tonumber(s) end
function GetEntityCoords(p) return W.pedPos[p] end
local callbacks = {}
lib = { callback = { register = function(name, fn) callbacks[name] = fn end } }
function W.call(name, src, ...) return callbacks['ta-arcade:' .. name](src, ...) end

W.money = { CID1 = 0, CID2 = 0, CID3 = 0 }
local function acct(id) return type(id) == 'string' and id or 'CID' .. id end
exports = { qbx_core = {
  GetPlayer = function(_, s) return { PlayerData = { source = s, citizenid = 'CID' .. s } } end,
  GetMoney = function(_, id) return W.money[acct(id)] end,
  RemoveMoney = function(_, id, _, n) local a = acct(id); if W.money[a] < n then return false end; W.money[a] = W.money[a] - n; return true end,
  AddMoney = function(_, id, _, n) local a = acct(id); W.money[a] = W.money[a] + n; return true end,
} }

local rows, nextId = {}, 1
local function find(id) for i, r in ipairs(rows) do if r.id == id then return i, r end end end
MySQL = {
  query = { await = function(sql) if sql:find('FROM ta_arcade_machines') then return deep(rows) end return {} end },
  scalar = { await = function() return 1 end },
  insert = setmetatable({ await = function(_, p)
    rows[#rows + 1] = { id = nextId, game = p[1], x = p[2], y = p[3], z = p[4], heading = p[5], setting = p[6], data = p[7] }
    nextId = nextId + 1
    return nextId - 1
  end }, { __call = function() end }),
  update = setmetatable({ await = function(_, p) local i = find(p[1]); if i then table.remove(rows, i) end; return 1 end },
    { __call = function(_, _, p) local _, r = find(p[3]); if r then r.setting, r.data = p[1], p[2] end end }),
}

-- ---- リソースのファイルを読む（`name` のハッシュは文字列にする） ----
function W.load(name, env)
  local f, err = load((ROOT_READ(name):gsub('`([%w_]+)`', "'%1'")), '@' .. name, 't', env or _G)
  if not f then error(err) end
  return f()
end
function W.server(list)
  for _, f in ipairs(list) do W.load(f) end
  return Arcade
end

-- ---- クライアント（知らない命令は何もしない） ----
function W.client(src, frameMs, files)
  local env, net, props, seq = {}, {}, {}, 0
  local me = { net = net, nui = {}, props = props, keys = {}, env = env, nuiCb = {}, focus = false, polys = 0, moves = 0, events = {}, duis = {}, asks = 0, msgs = {}, kvp = {} }
  local AC = { machines = {}, games = {}, busy = false, notes = {}, yen = tostring }
  function AC.registerGame(name, mod) AC.games[name] = mod end
  function AC.notify(t) AC.notes[#AC.notes + 1] = t end
  local function want(o) return assert(props[o], '消えた物を触った') end
  for k, v in pairs({
    ArcadeClient = AC, cache = { ped = src },
    CreateObjectNoOffset = function(model, x, y, z) seq = seq + 1; props[seq] = { model = model, visible = true, x = x, y = y, z = z, h = 0.0 }; return seq end,
    DeleteEntity = function(o) props[o] = nil end,
    DoesEntityExist = function(o) return props[o] ~= nil end,
    SetEntityVisible = function(o, on) want(o).visible = on end,
    SetEntityHeading = function(o, h) if o ~= src or props[o] then want(o).h = h end end,
    SetEntityRotation = function(o, p, r, y)
      assert(p == p and r == r and y == y, '向きが壊れている')
      me.moves = me.moves + 1
      local q = want(o)
      q.pitch, q.roll, q.h = p, r, y
    end,
    SetEntityCoordsNoOffset = function(o, x, y, z)
      assert(x == x and y == y and z == z, '位置が壊れている')
      me.moves = me.moves + 1
      local q = want(o)
      q.x, q.y, q.z = x, y, z
    end,
    GetOffsetFromEntityInWorldCoords = function(_, x, y, z) return vec3(x, y, z + 10) end,
    GetEntityCoords = function() return W.pedPos[src] end,
    TaskStartScenarioAtPosition = function(_, name, x, y, z, h) me.sit = { name = name, pos = vec3(x, y, z), h = h } end,
    ClearPedTasks = function() me.sit = nil end,
    SetEntityCoords = function(_, x, y, z) me.warp = vec3(x, y, z) end,
    IsDisabledControlPressed = function(_, k) return me.keys[k] == true end,
    IsDisabledControlJustPressed = function(_, k) if me.keys['j' .. k] then me.keys['j' .. k] = nil; return true end return false end,
    IsUsingKeyboard = function() return true end, IsNuiFocused = function() return me.focus end, IsPauseMenuActive = function() return false end,
    SetNuiFocus = function(on) me.focus = on end,
    IsEntityOnScreen = function() return true end,
    GetFinalRenderedCamCoord = function() return me.cam or W.pedPos[src] end,
    CreateCam = function() return 1 end,
    SetCamCoord = function(_, x, y, z) me.cam = vec3(x, y, z) end,
    DestroyCam = function() me.cam = nil end,
    IsEntityDead = function() return me.dead == true end, IsPedRagdoll = function() return false end, IsPedInAnyVehicle = function() return false end,
    CreateRuntimeTxd = function(n) return n end, CreateDui = function(url) local d = { url = url, log = {} }; me.duis[#me.duis + 1] = d; return d end,
    GetDuiHandle = function(d) return d end, DestroyDui = function(d) assert(not d.gone, 'DUI を 2 回消した'); d.gone = true end,
    IsDuiAvailable = function() return true end,
    SendDuiMessage = function(d, s) assert(not d.gone, '消えた DUI へ送った'); d.log[#d.log + 1] = json.decode(s) end,
    DrawTexturedPoly = function(...) me.polys = me.polys + 1; for i = 1, 9 do local x = select(i, ...); assert(x == x and math.abs(x) < 100, '面が壊れている') end end,
    SetTimeout = function(ms, fn) CreateThread(function() Wait(ms); fn() end) end,
    GetResourceKvpInt = function(k) return me.kvp[k] or 0 end, SetResourceKvpInt = function(k, v) me.kvp[k] = v end,
    DrawSpritePoly = function() me.polys = me.polys + 1 end,
    SendNUIMessage = function(m) me.nui[#me.nui + 1] = m end,
    RegisterNUICallback = function(n, f) me.nuiCb[n] = f end,
    RegisterNetEvent = function(n, f) net[n] = f end,
    AddEventHandler = function(n, f) me.events[n] = me.events[n] or {}; table.insert(me.events[n], f) end,
    TriggerServerEvent = function(n, ...)
      local a, c = copyArgs(...)
      if n == 'ta-arcade:watch' and a[2] then me.asks = me.asks + 1 end
      post(function() W.fire(src, n, table.unpack(a, 1, c)) end)
    end,
    Wait = function(ms) Wait(math.max(ms or 0, (ms or 0) == 0 and frameMs or ms)) end,
    lib = { requestModel = function() return true end, callback = { await = function(n, _, ...)
      local a, c = copyArgs(...)
      local res, got = nil, false
      me.msgs[n] = (me.msgs[n] or 0) + 1
      post(function() CreateThread(function() res = deep(callbacks[n](src, table.unpack(a, 1, c))); post(function() got = true end) end) end)
      while not got do Wait(5) end
      return res
    end } },
  }) do env[k] = v end
  setmetatable(env, { __index = function(_, k) local v = _G[k]; if v ~= nil then return v end return function() end end })
  for _, f in ipairs(files) do W.load(f, env) end
  -- 台の一覧と状態は client/main.lua の代わりにここで受ける
  net['ta-arcade:machineState'] = function(id, busy, lamp) local m = AC.machines[id]; if m then m.busy, m.lamp = busy, lamp end end
  W.clientNet[src] = net
  me.AC = AC
  function me.spawn(id, heading)
    local s = Arcade.machines[id]
    local look = Arcade.games[s.game].look -- 本物は client/main.lua が台の一覧から入れる
    local m = { id = id, game = s.game, look = look and look(s) or nil, coords = s.coords, heading = heading or 30.0, obj = env.CreateObjectNoOffset('machine') }
    AC.machines[id] = m
    CreateThread(function() if AC.games[m.game].onSpawn then AC.games[m.game].onSpawn(m) end end)
    return m
  end
  function me.despawn(id)
    local m = AC.machines[id]
    if AC.games[m.game].onDespawn then AC.games[m.game].onDespawn(m) end
    props[m.obj], m.obj, AC.machines[id] = nil, nil, nil
  end
  function me.pick(id, n) CreateThread(function() AC.games[AC.machines[id].game].targetOptions(id)[n].onSelect() end) end
  function me.all(model) local out = {}; for _, p in pairs(props) do if tostring(p.model):find(model) then out[#out + 1] = p end end return out end
  function me.count(model) local n = 0; for _, p in ipairs(me.all(model)) do if p.visible then n = n + 1 end end return n end
  function me.last(action) for i = #me.nui, 1, -1 do if me.nui[i].action == action then return me.nui[i] end end end
  function me.sounds() local t = {}; for _, m in ipairs(me.nui) do if m.name then t[m.name] = (t[m.name] or 0) + 1 end end return t end
  function me.stop() for _, f in ipairs(me.events.onResourceStop or {}) do f('ta-arcade') end; W.clientNet[src] = nil end
  return me
end

function W.lastSent(name, to) for i = #W.sent, 1, -1 do local s = W.sent[i]; if s.name == name and (not to or s.to == to) then return s.a, i end end end

local pass, fail = 0, 0
function W.ok(cond, msg) if cond then pass = pass + 1 else fail = fail + 1; print('NG: ' .. msg) end end
function W.finish(name) print(('%s: %d 件成功 / %d 件失敗'):format(name, pass, fail)); if fail > 0 then error('テスト失敗') end end
return W
