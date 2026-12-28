// 管理画面（/arcadeadmin）でボタンを押した時に、窓が開き直さない（作り直されない・フェードし直さない・一覧のスクロールが戻らない）ことを確かめる
// html/index.html?preview&admin をヘッドレス Chromium で開いて実際にクリックする（追加の部品なし、Node 22 以降）
// node tests/admin-ui-test.js [スクリーンショットの出力フォルダ]
const { spawn } = require('child_process');
const fs = require('fs'), path = require('path');
const { pathToFileURL } = require('url');

const outDir = process.argv[2];
const page = pathToFileURL(path.resolve(__dirname, '../html/index.html')).href + '?preview&admin';
const SHELL = path.join(process.env.LOCALAPPDATA, 'ms-playwright/chromium_headless_shell-1148/chrome-win/headless_shell.exe');
const port = 9335;
const proc = spawn(SHELL, ['--headless', '--disable-gpu', `--remote-debugging-port=${port}`, '--window-size=1920,1080',
  '--allow-file-access-from-files', '--hide-scrollbars', 'about:blank'], { stdio: 'ignore' });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

let pass = 0, fail = 0;
function check(name, got, want) {
  if (JSON.stringify(got) === JSON.stringify(want)) { pass++; console.log('OK  ', name); }
  else { fail++; console.log('NG  ', name, '期待:', JSON.stringify(want), '実際:', JSON.stringify(got)); }
}

(async () => {
  let ws;
  for (let i = 0; i < 50; i++) {
    try { const list = await (await fetch(`http://127.0.0.1:${port}/json`)).json(); const pg = list.find((t) => t.type === 'page'); if (pg) { ws = new WebSocket(pg.webSocketDebuggerUrl); break; } } catch (e) {}
    await sleep(200);
  }
  await new Promise((r) => ws.addEventListener('open', r));
  let id = 0; const pending = new Map();
  ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); } });
  const send = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
  const evalJs = async (expression) => {
    const r = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
    if (r.result.exceptionDetails) throw new Error(r.result.exceptionDetails.exception.description);
    return r.result.result.value;
  };

  await send('Page.enable'); await send('Runtime.enable');
  await send('Emulation.setDeviceMetricsOverride', { width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false });
  await send('Page.navigate', { url: page });
  await sleep(1200);

  // 一覧がスクロールするよう、台を 24 台にして開き直す（ゲームから開いた時と同じ action: 'admin'）
  await evalJs(`(() => {
    const machines = [];
    for (let i = 1; i <= 24; i++) machines.push({ id: i, game: 'slot', label: 'スロット NEON SEVENS', x: i, y: 0, z: 0, h: 0, dist: i * 3, setting: (i % 6) + 1, busy: false, lamp: i % 5 === 0,
      data: { total: 100 * i, big: i % 4, reg: i % 3, since: 10 * i, history: [{ t: 'big', g: 80 + i }, { t: 'reg', g: 200 - i }] },
      state: { mode: 'normal', carried: null, bonusPay: 0, lamp: false } });
    window.postMessage({ action: 'admin', machines, games: [{ name: 'slot', label: 'スロット NEON SEVENS', settings: true }], defaultSetting: 1 }, '*');
    return true;
  })()`);
  await sleep(600);

  // 開いた時のアニメーションが終わった後の状態を覚える
  await evalJs(`(() => { window.__win = document.querySelector('#admin .a-win'); const l = document.querySelector('#admin .a-list'); l.scrollTop = 300; return true })()`);
  const scroll0 = await evalJs(`document.querySelector('#admin .a-list').scrollTop`);
  check('一覧がスクロールできる（下準備）', scroll0 > 0, true);

  // ボタンを押してすぐ（50ms 後）の様子を見る
  async function clickAndSee(label, selector) {
    await evalJs(`document.querySelector(${JSON.stringify(selector)}).click(); true`);
    await sleep(50);
    const s = await evalJs(`(() => {
      const w = document.querySelector('#admin .a-win');
      return {
        same: w === window.__win,
        running: w.getAnimations().filter((a) => a.playState === 'running').length,
        opacity: +getComputedStyle(w).opacity,
        scroll: document.querySelector('#admin .a-list').scrollTop,
      };
    })()`);
    check(`${label}: 窓を作り直さない`, s.same, true);
    check(`${label}: フェードし直さない`, s.running === 0 && s.opacity === 1, true);
    check(`${label}: 一覧のスクロールが戻らない`, s.scroll, scroll0);
    await sleep(200);
  }

  await clickAndSee('設定を変える', '#admin [data-act=setting][data-v="5"]');
  check('設定が変わった', await evalJs(`document.querySelector('#admin [data-act=setting].on').dataset.v`), '5');
  await clickAndSee('別の台を選ぶ', '#admin .a-list [data-act=select][data-id="12"]');
  check('選んだ台に変わった', await evalJs(`document.querySelector('#admin .a-list .a-row.sel').dataset.id`), '12');
  await clickAndSee('データを消す（1回目）', '#admin [data-act=reset]');
  await clickAndSee('データを消す（2回目）', '#admin [data-act=reset]');
  await clickAndSee('台を置く', '#admin [data-act=place]');
  await clickAndSee('やめる', '#admin [data-act=cancelPlace]');
  await clickAndSee('読み込み直す', '#admin [data-act=refresh]');
  await sleep(100);
  check('読み込み直した後もトーストが出る', await evalJs(`!document.getElementById('aToast').classList.contains('hide')`), true);

  // 閉じて開き直した時は、アニメーションが出る
  await evalJs(`window.postMessage({ action: 'adminClose' }, '*'); true`);
  await sleep(100);
  await evalJs(`window.postMessage({ action: 'admin', machines: [{ id: 1, game: 'slot', label: 'x', x: 0, y: 0, z: 0, h: 0, dist: 1, setting: 1, data: { total: 0, big: 0, reg: 0, since: 0, history: [] }, state: { mode: 'normal' } }], games: [], defaultSetting: 1 }, '*'); true`);
  await sleep(50);
  check('開き直した時はアニメーションが出る', await evalJs(`document.querySelector('#admin .a-win').getAnimations().length > 0`), true);
  check('開き直した時は前のお知らせを消す', await evalJs(`document.getElementById('aToast').classList.contains('hide')`), true);
  check('開き直した時は一覧の先頭から', await evalJs(`document.querySelector('#admin .a-list').scrollTop`), 0);
  await sleep(500);

  if (outDir) {
    fs.mkdirSync(outDir, { recursive: true });
    const r = await send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(path.join(outDir, 'admin.png'), Buffer.from(r.result.data, 'base64'));
    console.log('shot', path.join(outDir, 'admin.png'));
  }

  // クレーンゲームの料金と景品の編集（見本の台 #21 と #22 を使う。送った中身は Mock の手前で控える）
  await send('Page.navigate', { url: page + '&crane' });
  await sleep(1200);
  const sel = (s) => JSON.stringify('#admin ' + s);
  const has = (s) => evalJs(`!!document.querySelector(${sel(s)})`);
  const text = (s) => evalJs(`(document.querySelector(${sel(s)}) || {}).textContent`);
  const click = async (s) => { await evalJs(`document.querySelector(${sel(s)}).click(); true`); await sleep(60); };
  const type = async (s, v) => { await evalJs(`(() => { const e = document.querySelector(${sel(s)}); e.focus(); e.value = ${JSON.stringify(v)}; e.dispatchEvent(new Event('input', { bubbles: true })); return true })()`); await sleep(30); };
  const key = async (k) => { await evalJs(`(document.activeElement || document.body).dispatchEvent(new KeyboardEvent('keydown', { key: ${JSON.stringify(k)}, bubbles: true, cancelable: true })); true`); await sleep(60); };
  const rows = () => evalJs(`[...document.querySelectorAll('#admin .a-prize:not(.head)')].map((r) => [r.querySelector('.nm').firstElementChild ? r.querySelector('.nm span').textContent : '現金', (r.querySelector('[data-f=count],[data-f=amount]')).value, r.querySelector('[data-f=qty]').value].join('|'))`);
  const canSave = () => evalJs(`!document.querySelector('#admin [data-act=savePrizes]').disabled`);
  const toastText = () => evalJs(`document.getElementById('aToast').textContent`);
  const first = ['現金|1,000,000|2', '修理キット|3|6', 'ハンバーガー|5|8'];

  check('クレーン: 登録してある景品が並ぶ', await rows(), first);
  check('クレーン: 変えていなければ保存できない', await canSave(), false);

  await click('[data-act=pickItem]:not([data-i])');
  await sleep(100);
  check('追加: 探す欄にカーソルが入る', await evalJs(`document.activeElement.dataset.f`), 'q');
  await type('[data-f=q]', 'ロック');
  check('追加: 名前で絞り込める', await evalJs(`[...document.querySelectorAll('#admin [data-act=useItem]')].map((b) => b.dataset.v)`), ['lockpick']);
  await type('[data-f=q]', 'ありません');
  check('追加: 無ければそう出る', (await text('[data-part=found]')).includes('見つかりません'), true);
  await type('[data-f=q]', 'LOCK');
  await key('Enter');
  check('追加: Enter で先頭が入る', await rows(), first.concat('ロックピック|1|3'));
  check('追加: 続けて個数を打てる', await evalJs(`document.activeElement.dataset.f + document.activeElement.dataset.i`), 'count3');
  check('追加: 一覧に「未保存」が出る', await evalJs(`document.querySelector('#admin .a-row.sel').textContent.includes('未保存')`), true);

  await click('[data-act=addCash]');
  await type('[data-f=amount][data-i="4"]', '２５０，０００');
  check('変更: 全角の金額を読める', await canSave(), true);
  await evalJs(`window.__in = document.activeElement; true`);
  await type('[data-f=qty][data-i="4"]', '50');
  check('変更: 入れすぎは止める', [await canSave(), (await text('[data-part=foot]')).includes('多すぎます')], [false, true]);
  await type('[data-f=qty][data-i="4"]', '');
  check('変更: 空欄は止める', await canSave(), false);
  check('変更: 打っている欄を作り直さない', await evalJs(`document.contains(window.__in)`), true);
  await type('[data-f=qty][data-i="4"]', '1');
  await click('[data-act=qty][data-i="4"][data-v="1"]');
  for (let i = 0; i < 3; i++) await click('[data-act=qty][data-i="0"][data-v="-1"]');
  check('変更: ＋と−。0 より下がらない', (await rows()).map((r) => r.split('|')[2]), ['0', '6', '8', '3', '2']);
  check('変更: 箱に入る数が出る', (await text('[data-part=foot]')).includes('箱に入るカプセル 19 / 54 個'), true);

  await click('[data-act=pickItem][data-i="2"]');
  await sleep(60);
  await click('[data-act=useItem][data-v=water]');
  check('変更: 別のアイテムに替えても個数は残る', (await rows())[2], '水|5|8');
  await click('[data-act=delPrize][data-i="1"]');
  check('削除: その行だけ消える', (await rows()).map((r) => r.split('|')[0]), ['現金', '水', 'ロックピック', '現金']);

  await type('[data-f=price]', '99999999');
  check('料金: 上限より大きいと止める', await canSave(), false);
  await type('[data-f=price]', '0');
  check('料金: 0 円（無料）にできる', await canSave(), true);
  const before = await rows();
  await click('.a-list [data-act=select][data-id="22"]');
  check('別の台: 景品なしと出る', [(await rows()).length, (await text('.a-prizes')).includes('箱は空です')], [0, true]);
  await click('.a-list [data-act=select][data-id="21"]');
  check('別の台: 戻っても書きかけが残る', await rows(), before);
  await click('[data-act=refresh]');
  await sleep(100);
  check('読み込み直しても書きかけが残る', await rows(), before);

  await click('[data-act=pickItem]:not([data-i])');
  await key('Escape');
  check('Esc: まず探す欄だけ閉じる', [await has('[data-f=q]'), await evalJs(`document.getElementById('admin').classList.contains('hidden')`)], [false, false]);
  await key('Escape');
  check('Esc: 未保存なら 1 回目は閉じない', [await evalJs(`document.getElementById('admin').classList.contains('hidden')`), (await toastText()).includes('保存していない')], [false, true]);

  await click('[data-act=savePrizes]');
  await sleep(100);
  check('保存: 台の情報の残りの数も変わる', (await text('.a-list .a-row.sel')).includes('残り 13 個'), true);
  check('保存: 保存済みになる', [await canSave(), await rows(), await evalJs(`document.querySelector('#admin [data-f=price]').value`)], [false, before, '0']);

  await click('.a-list [data-act=select][data-id="22"]');
  await click('[data-act=copyOpen]');
  await click('[data-act=copyFrom][data-v="21"]');
  check('コピー: 景品だけ写り、料金はそのまま', [await rows(), await evalJs(`document.querySelector('#admin [data-f=price]').value`)], [before, '50,000']);
  await type('[data-f=qty][data-i="0"]', '9');
  await click('.a-list [data-act=select][data-id="21"]');
  check('コピー: 元の台は変わらない', await rows(), before);
  await click('.a-list [data-act=select][data-id="22"]');
  await click('[data-act=undoPrizes]');
  check('元に戻す: 変更を捨てる', (await rows()).length, 0);

  await click('.a-list [data-act=select][data-id="21"]');
  await click('[data-act=clearPrizes]');
  check('すべて外す: 空のまま保存できる', [(await rows()).length, await canSave(), (await text('[data-part=foot]')).includes('箱は空になります')], [0, true, true]);
  if (outDir) {
    fs.mkdirSync(outDir, { recursive: true });
    await click('[data-act=undoPrizes]');
    const r = await send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(path.join(outDir, 'admin-crane.png'), Buffer.from(r.result.data, 'base64'));
    await click('[data-act=clearPrizes]');
  }
  await click('[data-act=remove]'); await click('[data-act=remove]');
  await sleep(100);
  await key('Escape');
  check('撤去した台の書きかけでは引き止めない', await evalJs(`document.getElementById('admin').classList.contains('hidden')`), true);

  console.log(`\n${pass} OK / ${fail} NG`);
  ws.close(); proc.kill();
  process.exit(fail ? 1 : 0);
})().catch((e) => { console.error(e); proc.kill(); process.exit(1); });
