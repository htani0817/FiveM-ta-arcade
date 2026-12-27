// ta-arcade の画面の共通部分: 音・ゲームへの返事・小さな表示の拡大率
// 台はどれもゲームの中で動く。ここは持ち枚数などの小さな表示と音だけを受け持つ（window.Hud）
(() => {
  'use strict';

  const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'ta-arcade';
  const PREVIEW = new URLSearchParams(location.search).has('preview');
  const $ = (id) => document.getElementById(id);
  const fmt = (n) => Math.floor(n || 0).toLocaleString('en-US');

  function post(name, data = {}) {
    if (PREVIEW) return Promise.resolve({ ok: true });
    return fetch(`https://${RES}/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json; charset=UTF-8' }, body: JSON.stringify(data) })
      .then((r) => r.json()).catch(() => null);
  }

  // ---- 音（全部その場で合成する） ----
  const VOLUME = 0.55;
  let ac = null, master = null, noiseBuf = null;
  let muted = false;
  try { muted = localStorage.getItem('ta-arcade:mute') === '1'; } catch (e) { /* 保存が使えなくても遊べる */ }

  function audio() {
    if (!ac) {
      ac = new AudioContext();
      const comp = ac.createDynamicsCompressor(); // 音がまとまったときに割れないように
      master = ac.createGain();
      master.gain.value = muted ? 0 : VOLUME;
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

  // 鳴らし続ける低い音（モーターなど）。on() で鳴り始め、off() で消える
  function hum(freq, vol) {
    let n = null;
    return {
      on() {
        if (n) return;
        try {
          const c = audio(), t = c.currentTime, g = c.createGain(), f = c.createBiquadFilter();
          f.type = 'lowpass';
          f.frequency.value = freq * 6;
          g.gain.setValueAtTime(0.0001, t);
          g.gain.exponentialRampToValueAtTime(vol, t + 0.06);
          const os = [1, 2.02].map((k) => { const o = c.createOscillator(); o.type = 'sawtooth'; o.frequency.value = freq * k; o.connect(f); o.start(t); return o; });
          f.connect(g).connect(master);
          n = { g, os };
        } catch (e) { /* 音が出なくても遊べる */ }
      },
      off() {
        if (!n) return;
        const { g, os } = n, t = ac.currentTime;
        n = null;
        g.gain.cancelScheduledValues(t);
        g.gain.setTargetAtTime(0.0001, t, 0.03);
        os.forEach((o) => o.stop(t + 0.25));
      },
    };
  }

  // 名前で鳴らす。同じ音が一度に重なりすぎないように間を空ける
  function player(table) {
    const lastAt = {};
    return (name, v) => {
      const f = table[name];
      if (!f) return;
      const now = performance.now();
      if (now - (lastAt[name] || -1e9) < 28) return;
      lastAt[name] = now;
      try { f(v); } catch (e) { /* 音が出なくても遊べる */ }
    };
  }

  function showMute() {
    document.querySelectorAll('.hud .mute').forEach((el) => {
      el.classList.toggle('on', muted);
      el.lastChild.textContent = muted ? '消音中' : '音';
    });
  }
  function toggleMute() {
    muted = !muted;
    if (master) master.gain.value = muted ? 0 : VOLUME;
    try { localStorage.setItem('ta-arcade:mute', muted ? '1' : '0'); } catch (e) { /* 同上 */ }
    showMute();
  }

  // ---- 1 つのゲームの表示。open / info / close / data だけをゲームごとに書く ----
  // name: ゲームの名前（要素の id は nameHud・nameData）
  function game(name, o) {
    const hud = $(name + 'Hud'), data = $(name + 'Data');
    const S = { open: false, panel: false, info: null, uiScale: 1 };
    const scale = () => hud.style.setProperty('--u', (Math.min(innerWidth / 1920, innerHeight / 1080) * S.uiScale).toFixed(3));
    addEventListener('resize', scale);

    S.render = () => { const p = o.panel(); if (p) p.render(S.panel ? S.info : null); };
    S.apply = (info) => {
      const before = S.info;
      S.info = info;
      o.info(info, before);
      hud.querySelectorAll('.admin-key').forEach((el) => el.classList.toggle('hidden', !info.admin));
      S.render();
    };
    const setPanel = (on) => { S.panel = !!on; S.render(); };
    const closeData = () => { data.classList.add('hidden'); post(name + ':closeData'); };
    data.querySelector('button').addEventListener('click', closeData);

    S.on = {
      open(d) {
        S.open = true; S.panel = false; S.info = null; S.uiScale = d.scale || 1;
        o.open(d);
        scale();
        showMute();
        S.apply(d.info);
        hud.classList.remove('hidden');
      },
      close() { S.open = false; setPanel(false); hud.classList.add('hidden'); if (o.close) o.close(); },
      seat(d) { if (S.open) S.apply(d.info); },
      panel(d) { if (S.open) setPanel(d.on); },
      data(d) { o.data(d); data.classList.remove('hidden'); },
    };
    addEventListener('message', (e) => {
      const a = String((e.data || {}).action || '').split(':');
      if (a[0] !== name) return;
      if (S.on[a[1]]) S.on[a[1]](e.data);
      else if (o.on && o.on[a[1]] && S.open) o.on[a[1]](e.data);
    });
    addEventListener('keydown', (e) => {
      if (!data.classList.contains('hidden')) {
        if (e.key === 'Escape' || e.key === 'Backspace' || e.key === 'Enter') { e.preventDefault(); closeData(); }
      } else if (S.open && S.panel && !e.repeat && (e.key === 'Escape' || e.key === 'g' || e.key === 'G')) {
        e.preventDefault();
        setPanel(false);
        post(name + 'Admin:close');
      }
    });
    return S;
  }

  // 画面の上に出す大きな知らせ
  function banner(el) {
    let timer = null;
    return {
      show(html, cls, ms) {
        el.className = 'win ' + (cls || '');
        el.innerHTML = html;
        clearTimeout(timer);
        timer = setTimeout(() => el.classList.add('hidden'), ms);
      },
      hide() { clearTimeout(timer); el.classList.add('hidden'); },
    };
  }

  addEventListener('message', (e) => { if ((e.data || {}).action === 'hud:mute') toggleMute(); });

  window.Hud = { PREVIEW, $, fmt, post, partial, noise, hum, player, game, banner, showMute };
})();
