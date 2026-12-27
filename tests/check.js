// Lua の構文と、未定義のグローバル参照を調べる。node check.js
const fs = require('fs'), path = require('path');
module.paths.push(process.env.NODE_MODULES || '');
const luaparse = require('luaparse');
const dir = path.join(__dirname, '..');
const files = ['config.lua', 'shared/slot_engine.lua', 'server/main.lua', 'server/watch.lua', 'server/slot.lua', 'server/start.lua', 'client/main.lua', 'client/stage.lua', 'client/slot.lua',
  'shared/pachi_board.lua', 'server/pachi_physics.lua', 'server/pachi_engine.lua', 'server/pachi.lua', 'client/pachi.lua',
  'shared/pusher_field.lua', 'server/pusher_lottery.lua', 'server/pusher_start.lua', 'server/pusher.lua', 'client/pusher.lua',
  'shared/crane_physics.lua', 'shared/crane_piles.lua', 'server/crane.lua', 'client/crane.lua', 'fxmanifest.lua'];
const known = new Set(('Config SlotEngine PachiEngine PachiBoard PachiPhysics PusherField PusherLottery PusherStart CranePhysics CranePiles GetResourceState TaskStartScenarioInPlace Arcade ArcadeClient lib cache exports json MySQL GlobalState LocalPlayer source vec2 vec3 vec4 vector3 ' +
  'print pairs ipairs type tostring tonumber math table string os next select error pcall setmetatable ' +
  'CreateThread Wait GetGameTimer TriggerClientEvent AddEventHandler RegisterNetEvent RegisterCommand RegisterNUICallback ' +
  'GetPlayerPed GetEntityCoords GetPlayerName GetCurrentResourceName IsPlayerAceAllowed ' +
  'CreateObjectNoOffset SetEntityHeading FreezeEntityPosition DoesEntityExist DeleteEntity GetOffsetFromEntityInWorldCoords ' +
  'DrawLightWithRange SetNuiFocus SendNUIMessage ClearPedTasks SetEntityCoords SetEntityCoordsNoOffset TaskStartScenarioAtPosition ' +
  'IsEntityDead IsPedRagdoll IsPedInAnyVehicle SetEntityAlpha SetEntityCollision GetEntityHeading DisableControlAction ' +
  'IsDisabledControlPressed IsDisabledControlJustPressed SetModelAsNoLongerNeeded ' +
  'SetEntityRotation SetEntityVisible SetEntityLocallyInvisible DisableAllControlActions EnableControlAction CreateCam SetCamCoord PointCamAtCoord SetCamFov SetCamNearClip RenderScriptCams DestroyCam CreateRuntimeTxd CreateRuntimeTextureFromImage IsEntityOnScreen GetFinalRenderedCamCoord GetWorldCoordFromScreenCoord GetScreenCoordFromWorldCoord GetDisabledControlNormal IsUsingKeyboard GetAspectRatio DrawRect IsNuiFocused IsPauseMenuActive DrawTexturedPoly DrawSpritePoly CreateDui DestroyDui GetDuiHandle IsDuiAvailable SendDuiMessage CreateRuntimeTextureFromDuiHandle SetTimeout GetResourceKvpInt SetResourceKvpInt Citizen TriggerServerEvent ' +
  'fx_version game lua54 name description author version ui_page files data_file shared_scripts client_scripts server_scripts dependencies').split(/\s+/));
let bad = 0;
for (const f of files) {
  let src = fs.readFileSync(path.join(dir, f), 'utf8');
  if (src.charCodeAt(0) === 0xfeff) { console.log(f, 'BOM あり'); bad++; }
  if (src.includes('\r')) { console.log(f, 'CR あり'); bad++; }
  src = src.replace(/`[A-Za-z0-9_]+`/g, '0'); // FiveM のハッシュ文字列
  let ast;
  try { ast = luaparse.parse(src, { scope: true, luaVersion: '5.3' }); } catch (e) { console.log(f, '構文エラー', e.message); bad++; continue; }
  const globals = new Set();
  (function walk(n) {
    if (!n || typeof n !== 'object') return;
    if (Array.isArray(n)) return n.forEach(walk);
    if (n.type === 'Identifier' && n.isLocal === false && !known.has(n.name)) globals.add(n.name);
    for (const k in n) if (k !== 'type') walk(n[k]);
  })(ast.body);
  if (globals.size) bad++;
  console.log(f, 'OK', globals.size ? '未知のグローバル: ' + [...globals].join(', ') : '');
}

// パチンコの部品の位置は、模型（blender/pachi_stats.json の layout）とクライアントで同じでなければならない
{
  const L = JSON.parse(fs.readFileSync(path.join(dir, 'blender/pachi_stats.json'), 'utf8')).layout;
  const src = fs.readFileSync(path.join(dir, 'client/pachi.lua'), 'utf8');
  const nums = (name) => { const m = src.match(new RegExp('^local ' + name + ' = (.*)$', 'm')); return m ? (m[1].split('--')[0].replace(/x0|x1|z0|z1/g, '').match(/-?\d+\.?\d*/g) || []).map(Number) : []; };
  const pairs = { MILL: L.windmill.flat(), WING: L.wing.flat(), DOOR: L.door, HANDLE: L.handle };
  for (const k in pairs) {
    const a = nums(k), b = pairs[k];
    const ok = a.length === b.length && a.every((x, i) => Math.abs(x - b[i]) < 6e-4);
    if (!ok) { bad++; console.log('位置が違う', k, a, b); }
  }
  console.log('パチンコの部品の位置 OK');
}
// クレーンゲームの部品の位置も、模型（blender/crane_stats.json の layout）と同じでなければならない
{
  const L = JSON.parse(fs.readFileSync(path.join(dir, 'blender/crane_stats.json'), 'utf8')).layout;
  const src = fs.readFileSync(path.join(dir, 'client/crane.lua'), 'utf8');
  const pairs = { STICK: L.stick, BUTTON: L.button, NORMAL: L.normal, PRICE: L.price, TIME: L.time, OUTLET: L.outlet };
  for (const k in pairs) {
    const m = src.match(new RegExp('\\b' + k + '\\s*=\\s*(?:vec3\\(|\\{)([^)}]*)[)}]'));
    const a = m ? (m[1].match(/-?\d+\.?\d*/g) || []).map(Number) : [];
    const ok = a.length === pairs[k].length && a.every((x, i) => Math.abs(x - pairs[k][i]) < 6e-4);
    if (!ok) { bad++; console.log('位置が違う', k, a, pairs[k]); }
  }
  console.log('クレーンの部品の位置の照合 済み');
}
// fxmanifest に書いたファイルがそろっているか
{
  const src = fs.readFileSync(path.join(dir, 'fxmanifest.lua'), 'utf8').replace(/--.*$/gm, '');
  for (const [, f] of src.matchAll(/'([\w/.-]+\.(?:lua|js|css|html|ytyp|png|sql))'/g)) if (!fs.existsSync(path.join(dir, f))) { bad++; console.log('fxmanifest のファイルが無い', f); }
  for (const f of fs.readdirSync(path.join(dir, 'html'))) if (/\.(js|css|html)$/.test(f) && !src.includes('html/' + f) && !src.includes('html/*')) { bad++; console.log('fxmanifest に載っていない', f); }
}
process.exit(bad ? 1 : 0);
