// ta-arcade のクレーンゲームの画面: 料金・残り時間・景品の一覧・取れたときの知らせ・音・データ表示
// 台・アーム・カプセルはゲームの中（client/crane.lua）で動く。ここは小さな表示だけで、操作もゲーム側で受ける
(() => {
  'use strict';

  const Q = new URLSearchParams(location.search);
  const { $, fmt, partial, noise, hum } = window.Hud;
  const LIST_MAX = 8; // 遊んでいる間に出す景品の数。残りはデータの画面で見る
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const arr = (v) => (Array.isArray(v) ? v : []); // Lua の空の表は {} で届くことがある
  const yen = (n) => (n > 0 ? '¥' + fmt(n) : '無料');

  // ---- 音 ----
  const motor = hum(118, 0.05);  // 横へ動くモーター
  const winch = hum(74, 0.06);   // 巻き上げ
  const clack = (vol, when = 0) => { noise(1900, 1.4, 0.03, vol, when); partial(240, 0.05, vol * 0.7, when, 'triangle'); };
  const SFX = {
    start: () => { partial(784, 0.12, 0.09, 0, 'triangle'); partial(1175, 0.2, 0.09, 0.09, 'triangle'); },
    press: () => { noise(1200, 1.2, 0.035, 0.22); partial(180, 0.07, 0.12, 0, 'triangle'); },
    deny: () => { partial(196, 0.14, 0.09, 0, 'square'); partial(165, 0.2, 0.09, 0.13, 'square'); },
    open: () => clack(0.12),
    down: () => winch.on(),
    grab: () => { winch.off(); clack(0.2); clack(0.12, 0.09); },
    up: () => winch.on(),
    top: () => { winch.off(); noise(300, 0.9, 0.08, 0.2); clack(0.1); },
    back: () => motor.on(),
    wait: () => { motor.off(); noise(420, 1, 0.05, 0.08); },
    release: () => clack(0.18),
    win: () => { [784, 988, 1175, 1568, 1976].forEach((f, i) => { partial(f, 0.3, 0.1, i * 0.085, 'triangle'); partial(f * 2, 0.16, 0.03, i * 0.085); }); },
    refill: () => { for (let i = 0; i < 4; i++) noise(700 + Math.random() * 500, 1.3, 0.05, 0.08, i * 0.07); },
    prize: () => { [1047, 1319, 1568, 2093].forEach((f, i) => partial(f, 0.5, 0.07, i * 0.06)); },
    empty: () => { partial(392, 0.18, 0.08, 0, 'triangle'); partial(330, 0.34, 0.08, 0.16, 'triangle'); },
  };
  const play = window.Hud.player(SFX);
  const quiet = () => { motor.off(); winch.off(); };

  // ---- 表示 ----
  const banner = window.Hud.banner($('crWin'));
  let phase = 'idle', till = 0, moveTime = 30, got = 0, price = 0;

  const STATE = { idle: '待機中', paying: '支払い中', move: '狙いを決める', play: 'アームが動いています' };
  function showPhase() {
    const hud = $('craneHud');
    hud.classList.toggle('moving', phase === 'move');
    hud.classList.toggle('waiting', phase === 'play' || phase === 'paying');
    $('crState').textContent = STATE[phase] || STATE.idle;
    $('crAct').textContent = phase === 'move' ? 'アームを下ろす' : `遊ぶ（${yen(price)}）`;
    showTime();
  }
  function showTime() {
    const left = phase === 'move' ? Math.max(0, till - performance.now()) / 1000 : 0;
    $('crTime').textContent = phase === 'move' ? `${Math.ceil(left)} 秒` : '—';
    $('crTimeCell').classList.toggle('low', phase === 'move' && left <= 5);
    $('crGauge').style.width = `${Math.min(100, left / moveTime * 100)}%`;
  }
  setInterval(() => { if (S.open && phase === 'move') showTime(); }, 100);

  // 品物の絵は ox_inventory のものを使う。無ければ絵なしで文字だけ出す
  const img = (p) => (p.k === 'item' && p.name ? `<img src="nui://ox_inventory/web/images/${encodeURIComponent(p.name)}.png" alt="">` : `<i class="${p.k === 'cash' ? 'yen' : 'cap'}">${p.k === 'cash' ? '¥' : ''}</i>`);
  addEventListener('error', (e) => {
    const el = e.target;
    if (el && el.tagName === 'IMG' && el.closest('#craneHud, #craneData')) {
      const i = document.createElement('i');
      i.className = 'box'; // 空のカプセルの印とは分ける
      el.replaceWith(i);
    }
  }, true);

  function stockHtml(stock, limit) {
    const s = stock || {}, list = arr(s.list);
    if (!list.length) return '<li class="none">景品は入っていません</li>';
    const rows = list.slice(0, limit).map((p) => `<li>${img(p)}<span>${esc(p.t)}</span><em>${fmt(p.qty)} 個</em></li>`);
    if (list.length > limit) rows.push(`<li class="none">ほか ${list.length - limit} 種類</li>`);
    if (s.empty > 0) rows.push(`<li class="blank"><i class="cap"></i><span>空のカプセル</span><em>${fmt(s.empty)} 個</em></li>`);
    return rows.join('');
  }

  const S = window.Hud.game('crane', {
    panel: () => window.CraneAdminPanel,
    open(d) {
      phase = 'idle'; got = 0; moveTime = d.moveTime || 30;
      banner.hide();
      setView('front');
    },
    info(info) {
      const d = info.data || {};
      price = info.price;
      $('crPrice').textContent = yen(info.price);
      $('crCash').textContent = '¥' + fmt(info.cash);
      $('crCashCell').classList.toggle('low', info.cash < info.price);
      $('crGot').textContent = fmt(got);
      $('crStock').innerHTML = stockHtml(d.stock, LIST_MAX);
      showPhase();
    },
    data(d) {
      const x = d.data || {};
      $('crdId').textContent = '#' + d.id;
      $('crdPrice').textContent = yen(x.price);
      $('crdList').innerHTML = [['遊んだ回数', x.total], ['取れたカプセル', x.won], ['前に取れてからの回数', x.since]].map(([k, v]) => `<dt>${k}</dt><dd>${fmt(v)}</dd>`).join('');
      $('crdStock').innerHTML = stockHtml(x.stock, 99);
      const h = arr(x.history);
      $('crdHist').innerHTML = h.length
        ? h.map((w) => `<li class="${w.k === 'empty' ? '' : 'top'}"><span>${esc(w.t)}</span><span>${fmt(w.g)} 回目</span></li>`).join('')
        : '<li><span>まだありません</span></li>';
    },
    close() { quiet(); banner.hide(); phase = 'idle'; },
    on: {
      phase(d) {
        phase = d.phase;
        if (phase === 'move') { till = performance.now() + (d.left || 0); banner.hide(); }
        if (phase !== 'play') quiet();
        showPhase();
      },
      motor(d) { if (d.on) motor.on(); else motor.off(); },
      view(d) { setView(d.view); },
      sfx(d) {
        play(d.name);
        if (d.name === 'win') banner.show('カプセルを取った', 'hot', 9000); // 中身は、動きが止まってから over で見せる
      },
      over(d) { showOver(arr(d.wins), d.failed); },
    },
  });

  function setView(v) {
    $('crLeft').classList.toggle('on', v === 'left');
    $('crRight').classList.toggle('on', v === 'right');
  }

  function showOver(wins, failed) {
    if (failed) { banner.show('台の調子が悪いので、料金を返しました', '', 5000); return; }
    if (!wins.length) return; // 取れなかったときは何も出さない（見れば分かる）
    got += wins.length;
    $('crGot').textContent = fmt(got);
    const prizes = wins.filter((w) => w.k !== 'empty');
    if (!prizes.length) {
      play('empty');
      banner.show('カプセルは空でした', '', 4000);
      return;
    }
    play('prize');
    const held = wins.some((w) => w.held);
    banner.show(`<small>カプセルの中身</small>${prizes.map((w) => `<div class="got">${img(w)}<b>${esc(w.t)}</b></div>`).join('')}${held ? '<small>持ちきれない分は預かりました</small>' : ''}`, 'prize', 6000);
  }

  window.CraneApp = { applyInfo: S.apply };

  // ブラウザで見るための見本（?preview&crane）。&craneadmin で管理パネル、&data でデータ、&phase=move、&win・&got=1（中身）・&got=0（空）、&none で景品なし
  if (window.Hud.PREVIEW && Q.has('crane')) {
    addEventListener('load', () => {
      const none = Q.has('none');
      const stock = none ? { list: [], empty: 54, count: 54 } : { count: 54, empty: 38, list: [
        { k: 'cash', t: '現金 1,000,000円', qty: 2 }, { k: 'item', t: '修理キット ×3', name: 'repairkit', qty: 6 }, { k: 'item', t: 'ハンバーガー ×5', name: 'burger', qty: 8 }] };
      const history = [{ t: 'ハンバーガー ×5', k: 'item', g: 4 }, { t: '空のカプセル', k: 'empty', g: 7 }, { t: '現金 1,000,000円', k: 'cash', g: 2 }];
      const data = { total: 128, won: 41, since: 3, price: 100000, history, stock };
      if (Q.has('data')) { S.on.data({ id: 21, data }); return; }
      if (!Q.has('nobg')) document.body.style.background = '#4a4e55';
      S.on.open({ info: { id: 21, phase: 'idle', price: 100000, moveTime: 30, left: 0, data, cash: 15230000, admin: Q.has('craneadmin') ? { setting: 3 } : null }, scale: 1, moveTime: 30 });
      if (Q.get('phase')) { phase = Q.get('phase'); till = performance.now() + 18400; showPhase(); }
      if (Q.has('craneadmin')) S.on.panel({ on: true });
      if (Q.has('win')) banner.show('カプセルを取った', 'hot', 60000);
      if (Q.has('got')) showOver(Q.get('got') === '0' ? [{ n: 1, k: 'empty', t: '空のカプセル' }] : [{ n: 1, k: 'item', t: '修理キット ×3', name: 'repairkit', held: true }]);
    });
  }
})();
