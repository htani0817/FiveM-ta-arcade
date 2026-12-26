// ta-arcade のコインプッシャーの画面: 持ち枚数・操作の案内・音・データ表示
// 台・コイン・数字の表示はゲームの中（client/pusher.lua）で動く。ここは小さな表示だけで、操作もゲーム側で受ける
(() => {
  'use strict';

  const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'ta-arcade';
  const Q = new URLSearchParams(location.search);
  const PREVIEW = Q.has('preview') && Q.has('pusher');
  const $ = (id) => document.getElementById(id);
  const fmt = (n) => Math.floor(n || 0).toLocaleString('en-US');
  const HOLD_MAX = 5;

  const S = { open: false, info: null, view: null, price: 50000, panel: false, plus: 0, uiScale: 1 };
  const hud = $('pusherHud');
  const pips = Array.from({ length: HOLD_MAX }, () => $('puHold').appendChild(document.createElement('i')));

  function post(name, data = {}) {
    if (PREVIEW) return Promise.resolve({ ok: true });
    return fetch(`https://${RES}/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json; charset=UTF-8' }, body: JSON.stringify(data) })
      .then((r) => r.json()).catch(() => null);
  }

  // =====================================================================
  // 音（全部その場で合成する）
  // =====================================================================
  let ac = null, master = null, noiseBuf = null;
  function audio() {
    if (!ac) {
      ac = new AudioContext();
      const comp = ac.createDynamicsCompressor(); // コインがまとめて落ちたときに割れないように
      master = ac.createGain();
      master.gain.value = 0.55;
      master.connect(comp).connect(ac.destination);
      noiseBuf = ac.createBuffer(1, ac.sampleRate * 0.4, ac.sampleRate);
      const d = noiseBuf.getChannelData(0);
      for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
    }
    if (ac.state === 'suspended') ac.resume();
    return ac;
  }

  function partial(freq, dur, vol, when = 0, type = 'sine') {
    const c = audio(), t = c.currentTime + when;
    const o = c.createOscillator(), g = c.createGain();
    o.type = type;
    o.frequency.value = freq;
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(vol, t + 0.002);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    o.connect(g).connect(master);
    o.start(t);
    o.stop(t + dur + 0.02);
  }

  function noise(freq, q, dur, vol, when = 0) {
    const c = audio(), t = c.currentTime + when;
    const s = c.createBufferSource(), f = c.createBiquadFilter(), g = c.createGain();
    s.buffer = noiseBuf;
    f.type = 'bandpass';
    f.frequency.value = freq;
    f.Q.value = q;
    g.gain.setValueAtTime(vol, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    s.connect(f).connect(g).connect(master);
    s.start(t, Math.random() * 0.2);
    s.stop(t + dur + 0.02);
  }

  // 金属の円板の響き。倍音は整数倍にならない。1 枚ごとに少し高さを変える
  function coin(base, dur, vol, when = 0) {
    const k = base * (0.94 + Math.random() * 0.12);
    partial(k, dur, vol, when);
    partial(k * 1.52, dur * 0.8, vol * 0.7, when);
    partial(k * 2.31, dur * 0.55, vol * 0.5, when);
    partial(k * 3.18, dur * 0.35, vol * 0.3, when);
    noise(k * 1.6, 1.2, 0.018, vol * 1.4, when);
  }

  const lastAt = {};
  const SFX = {
    throw: () => { coin(3300, 0.10, 0.030); noise(1500, 0.7, 0.11, 0.045, 0.02); },
    wall: () => { coin(3500, 0.10, 0.035); noise(700, 1, 0.04, 0.05); },
    // 玉が手前に落ちた: 重い玉が転がり込む音と、数えた知らせ
    ball: () => { noise(210, 1.1, 0.16, 0.20, 0.2); partial(150, 0.14, 0.14, 0.22, 'triangle'); partial(1318, 0.18, 0.08, 0.34); partial(1976, 0.26, 0.07, 0.42); },
    land: () => { coin(2300, 0.20, 0.05); noise(420, 1, 0.05, 0.06); },
    front: () => { coin(2050, 0.30, 0.10, 0.22); coin(2400, 0.18, 0.05, 0.31); noise(300, 0.8, 0.07, 0.10, 0.22); },
    side: () => { noise(240, 0.9, 0.10, 0.10, 0.2); coin(1500, 0.10, 0.025, 0.2); },
    reel: () => { noise(900, 2, 0.04, 0.16); partial(196, 0.07, 0.09, 0, 'triangle'); },
    reach: () => { for (let i = 0; i < 5; i++) partial(880 + i * 60, 0.10, 0.05, i * 0.11, 'triangle'); },
    win: (kind) => {
      const n = kind === 'jackpot' ? 28 : kind === 'mid' ? 10 : 5;
      const chord = [784, 988, 1175, 1568];
      for (let i = 0; i < n; i++) {
        const w = i * 0.095;
        partial(chord[i % 4] * (kind === 'jackpot' && i > 13 ? 1.122 : 1), 0.22, 0.09, w, 'triangle');
        partial(chord[i % 4] * 2, 0.12, 0.03, w);
      }
      if (kind === 'jackpot') for (let i = 0; i < 9; i++) { partial(1046, 0.26, 0.07, i * 0.3, 'square'); }
    },
  };

  function sfx(name, v) {
    const f = SFX[name];
    if (!f) return;
    const now = performance.now();
    // 同じ音が一度に重なりすぎないように間を空ける
    if (now - (lastAt[name] || -1e9) < 28) return;
    lastAt[name] = now;
    try { f(v); } catch (e) { /* 音が出なくても遊べる */ }
    if (name === 'win') showWin(v);
  }

  // =====================================================================
  // 表示
  // =====================================================================
  function scale() {
    hud.style.setProperty('--u', (Math.min(innerWidth / 1920, innerHeight / 1080) * S.uiScale).toFixed(3));
  }
  window.addEventListener('resize', scale);

  let plusTimer = null;
  function addPlus(n) {
    S.plus += n;
    $('puPlus').textContent = '+' + fmt(S.plus);
    $('puPlus').classList.add('on');
    clearTimeout(plusTimer);
    plusTimer = setTimeout(() => { $('puPlus').classList.remove('on'); S.plus = 0; }, 1400);
  }

  let winTimer = null;
  function showWin(kind) {
    const el = $('puWin');
    el.className = 'win ' + kind;
    el.textContent = kind === 'jackpot' ? 'ジャックポット' : kind === 'mid' ? '中当たり' : '小当たり';
    clearTimeout(winTimer);
    winTimer = setTimeout(() => el.classList.add('hidden'), kind === 'jackpot' ? 6000 : 2200);
  }

  function renderPanel() {
    if (window.PusherAdminPanel) window.PusherAdminPanel.render(S.panel ? Object.assign({}, S.info, S.view) : null);
  }

  function applyInfo(info) {
    const before = S.info;
    S.info = Object.assign({}, before, info);
    $('puCoins').textContent = fmt(info.balls);
    $('puCoinsCell').classList.toggle('low', info.balls < 1);
    $('puCash').textContent = '¥' + fmt(info.cash);
    if (before && !info.lent && !info.inserted && info.balls > before.balls) addPlus(info.balls - before.balls);
    $('puAdminKey').classList.toggle('hidden', !S.info.admin);
    renderPanel();
  }

  function applyView(v) {
    if (!v) return;
    S.view = v;
    $('puPool').textContent = fmt(v.pool);
    $('puNeed').textContent = v.need ? `あと ${v.need} 個` : '—';
    pips.forEach((el, i) => el.classList.toggle('on', i < v.hold));
    renderPanel();
  }

  function setAuto(on) { $('puAuto').classList.toggle('on', !!on); }

  function open(d) {
    S.open = true;
    S.info = null;
    S.panel = false;
    S.price = d.price || S.price;
    S.uiScale = d.scale || 1;
    S.plus = 0;
    $('puPlus').classList.remove('on');
    $('puWin').classList.add('hidden');
    $('puPrice').textContent = `持ちコイン（1枚 ¥${fmt(S.price)}）`;
    setAuto(false);
    scale();
    applyView(d.view || { hold: 0, need: 0, pool: 0 });
    applyInfo(d.info);
    hud.classList.remove('hidden');
  }

  function close() {
    S.open = false;
    S.panel = false;
    renderPanel();
    hud.classList.add('hidden');
  }

  function setPanel(on) {
    S.panel = on;
    renderPanel();
  }
  function closePanel() {
    setPanel(false);
    post('pusherAdmin:close');
  }

  // ---- データ（台の前で見る） ----
  const KIND = { jackpot: 'ジャックポット', mid: '中当たり' };
  function openData(d) {
    const x = d.data || {};
    $('pudId').textContent = '#' + d.id;
    $('pudPool').textContent = fmt(x.pool);
    $('pudTotal').textContent = fmt(x.total);
    $('pudPaid').textContent = fmt(x.paid);
    $('pudJackpot').textContent = fmt(x.jackpot);
    $('pudMid').textContent = fmt(x.mid);
    $('pudSince').textContent = fmt(x.since);
    const list = Array.isArray(x.history) ? x.history : [];
    $('pudHist').innerHTML = list.length
      ? list.map((h) => `<li class="${h.t === 'jackpot' ? 'jackpot' : ''}"><span>${KIND[h.t] || ''}</span><span>${fmt(h.g)} 枚</span></li>`).join('')
      : '<li><span>まだありません</span></li>';
    $('pusherData').classList.remove('hidden');
  }
  function closeData() {
    $('pusherData').classList.add('hidden');
    post('pusher:closeData');
  }
  $('pudClose').addEventListener('click', closeData);

  window.addEventListener('keydown', (e) => {
    if (!$('pusherData').classList.contains('hidden')) {
      if (e.key === 'Escape' || e.key === 'Backspace' || e.key === 'Enter') { e.preventDefault(); closeData(); }
      return;
    }
    if (S.open && S.panel && !e.repeat && (e.key === 'Escape' || e.key === 'g' || e.key === 'G')) { e.preventDefault(); closePanel(); }
  });

  window.addEventListener('message', (e) => {
    const d = e.data || {};
    switch (d.action) {
      case 'pusher:open': open(d); break;
      case 'pusher:close': close(); break;
      case 'pusher:seat': if (S.open) applyInfo(d.info); break;
      case 'pusher:view': applyView(d.view); break;
      case 'pusher:auto': setAuto(d.on); break;
      case 'pusher:panel': setPanel(d.on); break;
      case 'pusher:sfx': if (S.open) sfx(d.name, d.v); break;
      case 'pusher:data': openData(d); break;
    }
  });

  window.PusherApp = { applyInfo };

  // ブラウザで見るための見本（?preview&pusher）。&pusheradmin で管理パネル、&pusherdata でデータ表示、&win=jackpot で当たりの表示
  if (PREVIEW) {
    window.addEventListener('load', () => {
      if (Q.has('pusherdata')) {
        openData({ id: 12, data: { total: 4210, paid: 4066, jackpot: 1, mid: 6, small: 31, since: 318, pool: 214, history: [{ t: 'mid', g: 402 }, { t: 'jackpot', g: 1180 }, { t: 'mid', g: 96 }, { t: 'mid', g: 733 }] } });
        return;
      }
      if (!Q.has('nobg')) document.body.style.background = '#4a4e55';
      open({ info: { id: 12, balls: 48, cash: 15230000, admin: Q.has('pusheradmin') ? { setting: 3, force: Q.get('pusheradmin') || null } : null }, price: 50000, scale: 1, view: { hold: 3, need: 2, queue: 0, pool: 214, last: [7, 7, 7] } });
      applyInfo({ id: 12, balls: 51, cash: 15230000 });
      setAuto(true);
      if (Q.has('pusheradmin')) setPanel(true);
      if (Q.has('win')) showWin(Q.get('win') || 'small');
    });
  }
})();
