// ta-arcade のパチンコ「NOVA DROP」の画面: 持ち玉・状態・ハンドル・操作の案内・音・データ表示
// 玉・釘・役物はゲームの中（client/pachi.lua）、液晶の絵は pachi_lcd.js で動く
(() => {
  'use strict';
  const { $, fmt, partial, noise } = window.Hud;
  const win = window.Hud.banner($('paWin'));
  const SAMPLE = 20; // 軌道の 1 点の間隔（ミリ秒）
  let price = 20000, right = 78, jitan = 100;
  let firing = false, power = 0, flying = 0, warnAt = 0;
  let timers = new Set();

  const seq = (list, step, dur, vol, type = 'triangle') => list.forEach((f, i) => { if (f) partial(f, dur, vol, i * step, type); });
  const play = window.Hud.player({
    shot: () => { partial(160, 0.05, 0.10, 0, 'triangle'); partial(90, 0.06, 0.10); noise(900, 1.2, 0.03, 0.06); },
    nail: () => partial(2600 + Math.random() * 1600, 0.012, 0.028, 0, 'triangle'),
    heso: () => { partial(880, 0.10, 0.09, 0, 'square'); partial(1320, 0.16, 0.08, 0.07, 'square'); },
    general: () => { partial(660, 0.09, 0.08, 0, 'triangle'); partial(990, 0.12, 0.08, 0.06, 'triangle'); },
    denchu: () => partial(1175, 0.12, 0.08, 0, 'square'),
    attacker: () => { partial(740, 0.06, 0.08, 0, 'square'); partial(1480, 0.08, 0.05, 0.03); },
    payout: (n) => { for (let i = 0; i < Math.min(15, n); i++) partial(1700 + Math.random() * 600, 0.025, 0.035, 0.06 + i * 0.035, 'triangle'); },
    start: () => { partial(330, 0.08, 0.06, 0, 'sawtooth'); partial(495, 0.10, 0.05, 0.05, 'sawtooth'); },
    stop: () => { partial(220, 0.07, 0.09, 0, 'square'); partial(110, 0.10, 0.12, 0, 'triangle'); },
    yokoku: (n) => seq([740, 932, 1109, 1397].slice(0, 1 + n), 0.08, 0.16, 0.08, 'square'),
    reach: () => seq([659, 784, 988, 1319], 0.11, 0.22, 0.10, 'square'),
    sp: () => { noise(300, 0.7, 0.7, 0.14); seq([392, 494, 587, 784, 988, 1175], 0.09, 0.22, 0.10, 'sawtooth'); },
    hit: () => seq([523, 659, 784, 1047, 784, 1047, 1319, 1568], 0.12, 0.26, 0.11, 'square'),
    round: () => { partial(784, 0.12, 0.09, 0, 'square'); partial(1047, 0.20, 0.09, 0.10, 'square'); },
    end: () => seq([1047, 784, 659, 523], 0.13, 0.26, 0.09),
    warn: () => { partial(988, 0.10, 0.08, 0, 'square'); partial(988, 0.10, 0.08, 0.16, 'square'); },
    deny: () => partial(140, 0.16, 0.09, 0, 'sawtooth'),
  });

  // ---- 曲（リーチ・大当たり・確変の間だけ、小さく流す） ----
  const TUNES = {
    reach: { step: 210, notes: [440, 0, 523, 0, 587, 0, 523, 0] },
    sp: { step: 150, notes: [330, 392, 494, 392, 523, 494, 392, 494, 349, 440, 523, 440, 587, 523, 440, 523] },
    jackpot: { step: 160, notes: [523, 659, 784, 659, 880, 784, 659, 784, 587, 698, 880, 698, 988, 880, 698, 880] },
    kakuhen: { step: 240, notes: [392, 0, 494, 587, 0, 494, 392, 0] },
  };
  let tune = null, tuneTimer = null;
  function setTune(name) {
    if (tune === name) return;
    tune = name;
    clearInterval(tuneTimer);
    if (!name) return;
    const t = TUNES[name];
    let i = 0;
    tuneTimer = setInterval(() => {
      const f = t.notes[i % t.notes.length];
      if (f) partial(f, t.step / 900, 0.030, 0, 'square');
      if (i % 4 === 0) partial((f || t.notes[0]) / 4, t.step / 450, 0.060, 0, 'triangle');
      i++;
    }, t.step);
  }

  // ---- 時刻どおりに動かす（席を立ったらまとめて取り消す） ----
  function later(ms, fn) {
    if (ms < 0) return;
    const id = setTimeout(() => { timers.delete(id); fn(); }, ms);
    timers.add(id);
  }
  function cancel() { timers.forEach(clearTimeout); timers = new Set(); }

  let spinUntil = 0;
  function startSpin(sp) {
    const T = window.PachiTimes(sp), e = sp.elapsed || 0;
    spinUntil = performance.now() + sp.duration - e;
    if (e < 200) play('start');
    if (T.yokoku) later(T.yokoku - e, () => play('yokoku', sp.yokoku));
    later(T.t1 - e, () => play('stop'));
    if (T.t2 > T.t1) later(T.t2 - e, () => play('stop'));
    if (T.reach) later(T.call - e, () => { play('reach'); setTune('reach'); });
    if (T.sp) later(T.sp - e, () => { play('sp'); setTune('sp'); });
    later(T.t3 - e, () => { play('stop'); if (T.reach) baseTune(); });
    if (T.win) later(T.win - e, () => { setTune(null); play('hit'); });
  }

  // ---- 表示 ----
  const MODE = { kakuhen: '確変中' };
  function mode(info) {
    if (info.jackpot) return [`大当たり ${info.jackpot.round} / ${info.jackpot.rounds} R`, 'hot'];
    if (info.mode === 'jitan') return [`時短 あと ${info.jitanLeft} 回`, 'hot'];
    return [MODE[info.mode] || '通常', info.mode === 'normal' ? '' : 'hot'];
  }
  function baseTune() {
    const i = S.info;
    if (!i) return setTune(null);
    if (i.jackpot) return setTune('jackpot');
    setTune(i.mode === 'normal' ? null : 'kakuhen');
  }
  function showBalls() {
    const n = Math.max(0, S.info.balls + S.info.inflight - flying); // まだ届いていない玉の賞球は数えない
    $('paBalls').textContent = fmt(n);
    $('paBallsCell').classList.toggle('low', firing && n < 1);
  }
  let plusTimer = null;
  function plus(n) {
    const el = $('paPlus');
    el.textContent = '+' + n;
    el.classList.add('on');
    clearTimeout(plusTimer);
    plusTimer = setTimeout(() => el.classList.remove('on'), 700);
  }
  function showPower() {
    $('paPower').textContent = power;
    $('paGauge').style.width = power + '%';
    $('paGauge').parentElement.classList.toggle('on', firing);
    $('paRight').classList.toggle('on', power >= right);
  }
  function setFire(on) {
    firing = !!on;
    $('paFire').classList.toggle('on', firing);
    showPower();
  }

  // 右へ打つ場面・左へ打つ場面を取り違えていたら知らせる
  function checkSide(info) {
    const now = performance.now();
    if (!firing || now - warnAt < 2600 || now < spinUntil) return;
    const want = !!info.jackpot || info.mode !== 'normal';
    if (want === (power >= right)) return;
    warnAt = now;
    win.show(want ? '右打ちしてください（<kbd>↑</kbd>）' : '左打ちに戻してください（<kbd>↓</kbd>）', '', 1800);
    play('warn');
  }

  function shoot(shot) {
    play('shot');
    let last = -100;
    for (const h of shot.hits || []) {
      const at = (h + 1) * SAMPLE;
      if (at - last < 28) continue;
      last = at;
      later(at, () => play('nail'));
    }
    const pay = shot.pay || 0;
    flying += pay;
    later(shot.t, () => {
      flying = Math.max(0, flying - pay);
      if (shot.to !== 'out') play(shot.to);
      if (pay > 0) { play('payout', pay); plus(pay); }
      if (S.open) showBalls();
    });
  }

  const S = window.Hud.game('pachi', {
    panel: () => window.PachiAdminPanel,
    open(d) {
      price = d.price || price;
      right = d.right || right;
      jitan = d.jitan || jitan;
      cancel();
      flying = 0; warnAt = 0; spinUntil = 0;
      power = d.power || 0;
      $('paPrice').textContent = `持ち玉（1個 ¥${fmt(price)}）`;
      $('paGauge').parentElement.querySelector('u').style.left = right + '%';
      setFire(false);
      win.hide();
      if (d.info.spin && d.info.spin.elapsed < d.info.spin.duration) startSpin(d.info.spin);
    },
    info(info) {
      showBalls();
      $('paCash').textContent = '¥' + fmt(info.cash);
      const [text, cls] = mode(info);
      $('paMode').textContent = text;
      $('paMode').parentElement.classList.toggle('hot', cls === 'hot');
      let pips = '';
      for (let i = 0; i < 4; i++) pips += `<i class="${i < info.hold ? 'on ' + (info.holds[i] || 'white') : ''}"></i>`;
      $('paHold').innerHTML = pips;
      if (performance.now() > spinUntil) baseTune();
    },
    close() { cancel(); setTune(null); setFire(false); win.hide(); },
    on: {
      fire(d) { setFire(d.on); showBalls(); },
      power(d) { power = d.power; showPower(); },
      deny() { play('deny'); },
      tick(d) {
        if (d.shot) shoot(d.shot);
        const before = S.info && S.info.jackpot;
        S.apply(d.info);
        for (const ev of d.events || []) {
          if (ev.t === 'spin') startSpin(ev);
          else if (ev.t === 'jackpot') win.show(`大当たり <b>${ev.kind === 'kakuhen' ? '確変' : '通常'}</b>`, 'hot', 3200);
          else if (ev.t === 'jackpotEnd') {
            play('end');
            win.show(ev.mode === 'kakuhen' ? '確変突入' : `時短 <b>${jitan}</b> 回`, 'hot', 3200);
          } else if (ev.t === 'jitanEnd') win.show('時短終了', '', 2400);
        }
        const now = d.info.jackpot;
        if (now && (!before || before.round !== now.round)) play('round');
        checkSide(d.info);
      },
    },
    data(d) {
      const x = d.data || {};
      $('padId').textContent = '#' + d.id;
      $('padSince').textContent = fmt(x.since);
      const n = (x.kakuhen || 0) + (x.normal || 0);
      const row = (k, v) => `<dt>${k}</dt><dd>${v}</dd>`;
      $('padList').innerHTML = row('総回転数', fmt(x.total)) + row('大当たり（確変）', fmt(x.kakuhen)) + row('大当たり（通常）', fmt(x.normal))
        + row('大当たりの割合', n ? '1/' + fmt(Math.round((x.total || 0) / n)) : '—');
      const list = Array.isArray(x.history) ? x.history : [];
      $('padHist').innerHTML = list.length
        ? list.map((h) => `<li class="${h.t === 'kakuhen' ? 'top' : ''}"><span>${h.t === 'kakuhen' ? '確変' : '通常'}${h.r ? `（${h.r}R）` : ''}</span><span>${fmt(h.g)} 回転</span></li>`).join('')
        : '<li><span>まだありません</span></li>';
    },
  });

  window.PachiApp = { applyInfo: (info) => { if (S.open) S.apply(info); } };

  // 見本（?preview&pachi）。&pachiadmin=kakuhen で管理パネル、&pachidata でデータ表示、&hit で大当たり中
  const Q = new URLSearchParams(location.search);
  if (window.Hud.PREVIEW && (Q.has('pachi') || Q.has('pachidata'))) {
    addEventListener('load', () => {
      const data = { total: 1520, kakuhen: 6, normal: 3, since: 87, history: [{ t: 'kakuhen', g: 141, r: 10 }, { t: 'normal', g: 302, r: 5 }, { t: 'kakuhen', g: 12, r: 10 }, { t: 'kakuhen', g: 96, r: 10 }] };
      if (Q.has('pachidata')) { S.on.data({ id: 4, data }); return; }
      if (!Q.has('nobg')) document.body.style.background = '#4a4e55';
      const hit = Q.has('hit');
      S.on.open({ price: 20000, power: hit ? 92 : 32, right: 78, jitan: 100, scale: 1, info: { id: 4, balls: 412, inflight: 0, cash: 15230000, mode: hit ? 'kakuhen' : 'normal', jitanLeft: 0, hold: 3, holds: ['white', 'green', 'red'], flying: 0, data, jackpot: hit ? { kind: 'kakuhen', round: 3, rounds: 10, count: 4, open: true } : null, admin: Q.has('pachiadmin') ? { setting: 3, force: Q.get('pachiadmin') || null } : null } });
      setFire(true);
      if (Q.has('pachiadmin')) S.on.panel({ on: true });
      if (hit) { plus(15); win.show('大当たり <b>確変</b>', 'hot', 1e6); }
    });
  }
})();
