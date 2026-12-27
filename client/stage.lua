-- ta-arcade クライアントの共通部分: ゲームの世界の中の台そのもので遊ぶための道具（スロット・パチンコ・クレーンゲームが使う）
--   近くの台だけ、動く部品（自分の画面だけの置物）を出して動かす。周りの人が遊んでいる台も、サーバーから届く便りで同じように動く
--   席に着く・カメラを寄せる・立つ
local AC = ArcadeClient
AC.stage = {}
local St = AC.stage

local games = {}   -- [ゲームの名前] = St.game で登録した処理
local active = {}  -- [台の id] = 動く部品を出している台
local loading = {} -- [台の id] = 部品を読み込んでいる途中
local seated = nil -- 自分が座っている席
local sitting = nil -- 席に着こうとしている台の id（部品を片付けさせない）
local stopped = false

---------------------------------------------------------------------------
-- 部品
---------------------------------------------------------------------------

-- 自分の画面だけの置物。当たり判定は無く、置いた場所から動かない
function St.prop(model)
    local obj = CreateObjectNoOffset(model, 0.0, 0.0, -50.0, false, false, false)
    SetEntityCollision(obj, false, false)
    FreezeEntityPosition(obj, true)
    return obj
end

function St.remove(obj)
    if obj and DoesEntityExist(obj) then DeleteEntity(obj) end
end

-- 台の位置と向き。台から見た位置 → 世界の位置
function St.frame(m)
    local h = math.rad(m.heading)
    return { x = m.coords.x, y = m.coords.y, z = m.coords.z, c = math.cos(h), s = math.sin(h), h = m.heading }
end

function St.world(fr, x, y, z)
    return fr.x + x * fr.c - y * fr.s, fr.y + x * fr.s + y * fr.c, fr.z + z
end

function St.put(fr, obj, x, y, z)
    SetEntityCoordsNoOffset(obj, fr.x + x * fr.c - y * fr.s, fr.y + x * fr.s + y * fr.c, fr.z + z, false, false, false)
end

-- 台の向きのまま、横の軸（X）で pitch 度、手前の軸（Y）で roll 度回す
function St.turn(fr, obj, pitch, roll)
    SetEntityRotation(obj, (pitch + 180.0) % 360.0 - 180.0, roll or 0.0, fr.h, 2, true)
end

---------------------------------------------------------------------------
-- 台の面に描く（光・数字）
---------------------------------------------------------------------------

-- DrawTexturedPoly は新しい名前で、古いクライアントでは DrawSpritePoly
local drawPoly = DrawTexturedPoly or DrawSpritePoly or function(...) Citizen.InvokeNative(0x29280002282F1928, ...) end

local TXD = 'ta_arcade_stage'
St.TXD = TXD
do
    local txd = CreateRuntimeTxd(TXD)
    St.txd = txd -- パチンコの液晶（DUI）を足すのに使う
    CreateRuntimeTextureFromImage(txd, 'led', 'html/img/pusher_led.png') -- 7 セグの 0〜9
    CreateRuntimeTextureFromImage(txd, 'fx', 'html/img/arcade_fx.png')   -- 丸い光・線・枠
end

-- 面の四隅。o = 左下の角、ex = 右向き、ey = 上向き（どれも台から見た向き）
function St.cell(fr, ox, oy, oz, exx, exy, exz, eyx, eyy, eyz)
    local lx, ly, lz = St.world(fr, ox, oy, oz)
    local rx, ry, rz = St.world(fr, ox + exx, oy + exy, oz + exz)
    local tx, ty, tz = St.world(fr, ox + eyx, oy + eyy, oz + eyz)
    local qx, qy, qz = St.world(fr, ox + exx + eyx, oy + exy + eyy, oz + exz + eyz)
    return { lx, ly, lz, rx, ry, rz, tx, ty, tz, qx, qy, qz }
end

function St.draw(q, tex, r, g, b, a, u0, v0, u1, v1)
    drawPoly(q[7], q[8], q[9], q[1], q[2], q[3], q[10], q[11], q[12], r, g, b, a, TXD, tex, u0, v0, 1.0, u0, v1, 1.0, u1, v0, 1.0)
    drawPoly(q[10], q[11], q[12], q[1], q[2], q[3], q[4], q[5], q[6], r, g, b, a, TXD, tex, u1, v0, 1.0, u0, v1, 1.0, u1, v1, 1.0)
end

-- 絵の中の区画（arcade_fx.png は 64px の区画が 4 つ）: 1 = 丸い光、2 = 横の線、3 = 枠、4 = べた塗り
function St.fx(q, cell, r, g, b, a)
    St.draw(q, 'fx', r, g, b, a, (cell - 1) * 0.25 + 0.002, 0.0, cell * 0.25 - 0.002, 1.0)
end

-- 7 セグの窓。x = 窓の中心、digits = けた数
function St.led(fr, x, y, z, digits, h)
    local w = h * 2.0 / 3.0
    local cells = {}
    for i = 1, digits do cells[i] = St.cell(fr, x + (i - 1 - digits / 2.0) * w, y, z - h / 2.0, w, 0.0, 0.0, 0.0, 0.0, h) end
    return cells
end

-- 数字を右づめで出す。消えている区画もうっすら見せる。n が nil なら全部消えている
function St.number(cells, n, r, g, b)
    local left = n and math.max(0, math.floor(n))
    for i = #cells, 1, -1 do
        St.draw(cells[i], 'led', r, g, b, 26, 0.8, 0.0, 0.9, 1.0)
        if left and (left > 0 or i == #cells) then
            local d = left % 10
            St.draw(cells[i], 'led', r, g, b, 255, d * 0.1, 0.0, d * 0.1 + 0.1, 1.0)
            left = left // 10
        end
    end
end

---------------------------------------------------------------------------
-- 近くの台を動かす
---------------------------------------------------------------------------

-- ゲームの処理に要るもの:
--   models        部品のモデルの一覧
--   range / max   部品を出す距離（メートル）と、同時に出す台の数
--   on(v)         部品を作る（v = { id, m, fr, mod }。v に好きに足してよい）
--   off(v)        部品を消す
--   state(v, p)   サーバーから届いた今の状態を写す
--   tick(v, dt, seen)  動かす（dt は秒。seen = 画面に見えている）
--   around        true なら、横や後ろから見えているときも動かす（四方がガラスの台）
function St.game(name, mod) games[name] = mod end

function St.get(id) return active[id] end
function St.isSeated(id) return seated ~= nil and seated.id == id end

local function ask(id, on)
    if not stopped then TriggerServerEvent('ta-arcade:watch', id, on) end
end

local function deactivate(id)
    local v = active[id]
    if not v then return end
    active[id] = nil
    v.mod.off(v)
    ask(id, false)
end
St.drop = deactivate -- 台を消す前に呼ぶ（onDespawn）

local function activate(m, mod)
    local id = m.id
    if active[id] or loading[id] then return end
    loading[id] = true
    local ok = true
    for _, model in ipairs(mod.models) do
        -- 読み込めないと ox_lib は error を投げるので、ここで受ける
        local done, got = pcall(lib.requestModel, model, 10000)
        if not done or not got then
            ok = false
            break
        end
    end
    loading[id] = nil
    -- 読み込む間に台が消えていたら出さない
    if ok and m.obj and AC.machines[id] == m and not stopped then
        local v = { id = id, m = m, mod = mod, fr = St.frame(m), askedAt = GetGameTimer() }
        mod.on(v)
        active[id] = v
        ask(id, true)
    end
    for _, model in ipairs(mod.models) do SetModelAsNoLongerNeeded(model) end
end

RegisterNetEvent('ta-arcade:watchState', function(id, p)
    local v = active[id]
    if not v or not p then return end
    v.synced = true
    v.mod.state(v, p)
end)

-- どの台に部品を出すか（近い順に max 台まで。出している台は少し優先して、境目で入れ替わり続けないように）
CreateThread(function()
    while true do
        Wait(500)
        local pos = GetEntityCoords(cache.ped)
        local now = GetGameTimer()
        for name, mod in pairs(games) do
            local list = {}
            for id, m in pairs(AC.machines) do
                if m.game == name and m.obj then
                    local d = #(pos - m.coords)
                    if active[id] then d = d - 1.0 end
                    if sitting == id or St.isSeated(id) then d = -10.0 end
                    if d < mod.range then list[#list + 1] = { m = m, d = d } end
                end
            end
            table.sort(list, function(a, b) return a.d < b.d end)
            local pick = {}
            for i = 1, math.min(mod.max, #list) do pick[list[i].m.id] = list[i].m end
            for id, v in pairs(active) do
                if v.mod == mod and not pick[id] then deactivate(id) end
            end
            for id, m in pairs(pick) do
                local v = active[id]
                if not v then
                    activate(m, mod)
                elseif not v.synced and now - v.askedAt > 3000 then -- 便りが抜けた
                    v.askedAt = now
                    ask(id, true)
                end
            end
        end
    end
end)

-- 台が画面に入っていて、正面の側から見ているか
local function seen(v, cam)
    if not IsEntityOnScreen(v.m.obj) then return false end
    if v.mod.around then return true end
    local fr = v.fr
    return (cam.x - fr.x) * fr.s - (cam.y - fr.y) * fr.c > 0.0
end

CreateThread(function()
    local last = GetGameTimer()
    while true do
        local now = GetGameTimer()
        local dt = math.min(0.25, (now - last) / 1000.0)
        last = now
        local wait = 200
        if next(active) then
            wait = 60 -- 見えていない間は、計算だけゆっくり続ける
            local cam = GetFinalRenderedCamCoord()
            for id, v in pairs(active) do
                local look = St.isSeated(id) or seen(v, cam)
                if look then
                    wait = 0
                    v.dist = St.isSeated(id) and 0.0 or #(cam - v.m.coords)
                end
                v.mod.tick(v, dt, look)
            end
        end
        Wait(wait)
    end
end)

---------------------------------------------------------------------------
-- 席に着く・立つ
---------------------------------------------------------------------------

local function aimCam(s, dt)
    if s.o.cam then return s.o.cam(s, dt) end
    -- 寄りと引きの間をなめらかに動かす。止まっている間は何もしない
    local want = s.wide and 1.0 or 0.0
    if s.zoom == want then return end
    s.zoom = s.zoom + (want - s.zoom) * math.min(1.0, dt * 6.0)
    if math.abs(want - s.zoom) < 0.002 then s.zoom = want end
    local n, w = s.o.conf.Camera.near, s.o.conf.Camera.wide
    local p, l = n.pos + (w.pos - n.pos) * s.zoom, n.look + (w.look - n.look) * s.zoom
    SetCamCoord(s.cam, St.world(s.v.fr, p.x, p.y, p.z))
    PointCamAtCoord(s.cam, St.world(s.v.fr, l.x, l.y, l.z))
    SetCamFov(s.cam, n.fov + (w.fov - n.fov) * s.zoom)
end

-- 画面とカメラを戻す。どの経路（精算・失敗・死亡・切り替え・停止）でもここを通る
local function standUp()
    local s = seated
    seated = nil
    SetNuiFocus(false, false)
    if s then
        SendNUIMessage({ action = s.o.game .. ':close' })
        RenderScriptCams(false, true, 400, true, true)
        DestroyCam(s.cam, false)
        local ped = cache.ped
        ClearPedTasks(ped)
        local m = AC.machines[s.id]
        if m and m.obj then
            -- 椅子の後ろ（立って遊ぶ台は正面）に降ろす
            local o = s.o.conf.StandOffset
            local p = GetOffsetFromEntityInWorldCoords(m.obj, o.x, o.y, o.z)
            SetEntityCoords(ped, p.x, p.y, p.z, false, false, false, false)
            SetEntityHeading(ped, m.heading)
        end
        -- 精算に使った Esc で、続けてポーズ画面が開かないようにする
        CreateThread(function()
            local till = GetGameTimer() + 400
            while GetGameTimer() < till do
                DisableControlAction(0, 199, true)
                DisableControlAction(0, 200, true)
                Wait(0)
            end
        end)
    end
    AC.busy = false
end

local function leaveSeat()
    local s = seated
    if not s or s.leaving then return end
    s.leaving = true
    local res = lib.callback.await(('ta-arcade:%s:leave'):format(s.o.game), false)
    if seated == s then standUp() end
    if not res then
        AC.notify(('サーバーから返事がありません。%sはサーバーに残っていて、あとで精算されます'):format(s.o.unit), 'error')
    elseif res.yen and res.yen > 0 then
        AC.notify((s.o.paid or '精算しました（%s を受け取りました）'):format(AC.yen(res.yen)), 'success')
    end
end

-- キャラクターの切り替え・サーバーの側で席を空けたとき: 精算は済んでいるので、画面を閉じて立つだけ
function St.forceClose(game)
    if seated and seated.o.game == game then standUp() end
end

local function control(s, dt)
    DisableAllControlActions(0)
    EnableControlAction(0, 245, true) -- チャット
    EnableControlAction(0, 249, true) -- 声
    -- 管理パネル・チャットなど、ほかの画面に入力している間は触らない
    if s.panel or IsNuiFocused() or IsPauseMenuActive() then
        s.held = true
        return
    end
    local now = GetGameTimer()
    if now < s.ready then return end -- カメラが台に着くまで
    if not s.o.cam and IsDisabledControlJustPressed(0, 0) then s.wide = not s.wide end
    if IsDisabledControlJustPressed(0, 244) then SendNUIMessage({ action = 'hud:mute' }) end
    if s.admin and IsDisabledControlJustPressed(0, 47) then
        s.panel = true
        SetNuiFocus(true, true)
        SendNUIMessage({ action = s.o.game .. ':panel', on = true })
        return
    end
    if now > s.guard and (IsDisabledControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 200)) then
        local why = s.o.stay and s.o.stay(s)
        if why then
            AC.notify(why, 'info', 2000)
        else
            CreateThread(leaveSeat)
        end
        return
    end
    s.o.control(s, dt, now)
end

-- o: game = ゲームの名前、conf = Config のその台の節、unit = 台に残る物の呼び名（知らせに使う）
--    open(s, info) 画面に渡す値、control(s, dt, now) 操作、stay(s) いま立てない理由（任意）
--    cam(s, dt) カメラを自分で動かす台だけ（任意。無ければ conf.Camera の near / wide を V で切り替える）、paid = お金が戻ったときの知らせ（任意）
--    conf.Stand があれば座らず、その動きで台の前に立つ
function St.play(id, o)
    local m = AC.machines[id]
    if not m or not m.obj or AC.busy then return end
    AC.busy, sitting = true, id
    local function fail(msg)
        AC.busy, sitting = false, nil
        AC.notify(msg, 'error')
    end
    if not active[id] then
        -- 裏で読み込んでいる途中なら、それを待つ
        local till = GetGameTimer() + 10000
        while loading[id] and GetGameTimer() < till do Wait(50) end
        activate(m, games[o.game])
    end
    if not active[id] then return fail('台のモデルを読み込めません') end
    local res = lib.callback.await(('ta-arcade:%s:sit'):format(o.game), false, id)
    if not res or not res.ok then return fail(res and res.reason or '始められませんでした') end
    local v = active[id]
    if not v or not m.obj then
        -- 待つ間に台が片付けられた
        lib.callback.await(('ta-arcade:%s:leave'):format(o.game), false)
        return fail('この台はもうありません')
    end
    local s = {
        id = id, v = v, o = o, info = res.info, held = true, wide = false, zoom = 0.001,
        ready = GetGameTimer() + 550, guard = 0, admin = res.info.admin ~= nil, panel = false,
    }
    local c = o.conf.SitOffset
    local p = GetOffsetFromEntityInWorldCoords(m.obj, c.x, c.y, c.z)
    if o.conf.Stand then
        SetEntityCoords(cache.ped, p.x, p.y, p.z, false, false, false, false)
        SetEntityHeading(cache.ped, m.heading)
        TaskStartScenarioInPlace(cache.ped, o.conf.Stand, 0, true)
    else
        TaskStartScenarioAtPosition(cache.ped, o.conf.SitScenario, p.x, p.y, p.z, m.heading, 0, true, true)
    end
    s.cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    SetCamNearClip(s.cam, 0.03)
    seated, sitting = s, nil
    aimCam(s, 0.0)
    RenderScriptCams(true, true, 500, true, true)
    local d = o.open(s, res.info)
    d.action, d.info, d.scale = o.game .. ':open', res.info, Config.UiScale
    SendNUIMessage(d)

    CreateThread(function()
        local last = GetGameTimer()
        while seated == s do
            local now = GetGameTimer()
            local dt = math.min(0.1, (now - last) / 1000.0)
            last = now
            control(s, dt)
            aimCam(s, dt)
            SetEntityLocallyInvisible(cache.ped) -- 自分の体がカメラをふさがないように（自分の画面だけ）
            Wait(0)
        end
    end)

    -- 倒れたり車に乗せられたりしたら席を立つ
    CreateThread(function()
        while seated == s do
            if IsEntityDead(cache.ped) or IsPedRagdoll(cache.ped) or IsPedInAnyVehicle(cache.ped, false) or not AC.machines[id] then
                leaveSeat()
                break
            end
            Wait(500)
        end
    end)
end

-- 席の情報が新しくなった
function St.seat(s, info)
    s.info = info
    SendNUIMessage({ action = s.o.game .. ':seat', info = info })
end

function St.current(game)
    return seated and seated.o.game == game and seated or nil
end

---------------------------------------------------------------------------
-- データ画面と、遊んでいる管理者のパネル
---------------------------------------------------------------------------

function St.showData(game, id)
    local res = lib.callback.await('ta-arcade:data', false, id)
    if not res then return end
    SetNuiFocus(true, true)
    SendNUIMessage({ action = game .. ':data', id = id, data = res.data })
end

function St.registerNui(game)
    RegisterNUICallback(game .. ':closeData', function(_, cb)
        cb({ ok = true })
        if not seated then SetNuiFocus(false, false) end
    end)
    RegisterNUICallback(game .. 'Admin:close', function(_, cb)
        cb({ ok = true })
        local s = St.current(game)
        if s then
            s.panel = false
            s.guard = GetGameTimer() + 400 -- 閉じるのに使った Esc で、続けて席を立たないように
            SetNuiFocus(false, false)
        end
    end)
    RegisterNUICallback(game .. 'Admin:force', function(data, cb)
        cb(lib.callback.await(('ta-arcade:%s:adminForce'):format(game), false, data.mode) or { ok = false })
    end)
    RegisterNUICallback(game .. 'Admin:setting', function(data, cb)
        cb(lib.callback.await(('ta-arcade:%s:adminSetting'):format(game), false, data.setting) or { ok = false })
    end)
end

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    stopped = true
    if seated then
        SetNuiFocus(false, false)
        RenderScriptCams(false, false, 0, true, true)
        ClearPedTasks(cache.ped)
    end
    for id in pairs(active) do deactivate(id) end
end)
