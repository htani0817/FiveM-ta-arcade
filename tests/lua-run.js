// 本物の Lua 5.4（wasmoon）で Lua を動かす。NODE_MODULES に wasmoon を入れたフォルダを渡す
// node lua-run.js <テスト.lua> [引数...]
// リソースのファイルは SOURCES[ファイル名] で読める。ARGS に引数が入る
const fs = require('fs'), path = require('path');
const { LuaFactory } = require(path.join(process.env.NODE_MODULES || 'node_modules', 'wasmoon'));
const [test, ...args] = process.argv.slice(2);
(async () => {
  const lua = await new LuaFactory(undefined, { _: 'lua' }) /* 既定ではこのファイルのパスが入り、日本語のフォルダ名だと落ちる */.createEngine();
  const root = path.join(__dirname, '..');
  lua.global.set('ROOT_READ', (p) => fs.readFileSync(path.join(root, p), 'utf8'));
  lua.global.set('ARG_LINE', args.join('\n'));
  await lua.doString(`
    SOURCES = setmetatable({}, { __index = function(t, k) local s = ROOT_READ(k); rawset(t, k, s); return s end })
    ARGS = {}
    for a in ARG_LINE:gmatch('[^\\n]+') do ARGS[#ARGS + 1] = a end`);
  try { await lua.doString(fs.readFileSync(test, 'utf8')); } catch (e) { console.error('エラー:', e.message || e); process.exit(1); }
})();
