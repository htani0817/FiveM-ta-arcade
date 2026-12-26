// コインプッシャーの計算を本物の Lua 5.4（wasmoon）で動かす。NODE_MODULES に wasmoon を入れたフォルダを渡す
// node pusher-run.js <lua ファイル> [引数...]
const fs = require('fs'), path = require('path');
const { LuaFactory } = require(path.join(process.env.NODE_MODULES || 'node_modules', 'wasmoon'));
(async () => {
  const lua = await new LuaFactory(undefined, { _: 'lua' }) /* 既定ではこのファイルのパスが入り、日本語のフォルダ名だと落ちる */.createEngine();
  const root = path.join(__dirname, '..');
  lua.global.set('ROOT_READ', (p) => fs.readFileSync(path.join(root, p), 'utf8'));
  lua.global.set('WRITE', (p, s) => fs.writeFileSync(p, s));
  lua.global.set('now', () => performance.now());
  lua.global.set('ARGS', process.argv.slice(3).join(' '));
  try { await lua.doString(fs.readFileSync(process.argv[2], 'utf8')); } catch (e) { console.error(e); process.exit(1); }
})();
