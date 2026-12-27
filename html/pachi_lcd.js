// ta-arcade のパチンコ「NOVA DROP」の台の液晶。ゲームの中の液晶の面に貼られる（client/pachi.lua の DUI）
// 届くもの: { type: 'state' | 'tick' | 'off', info, events }。音は出さない（音は座っている人の画面 pachi.js が鳴らす）
(() => {
  'use strict';
  const W = 480, H = 275;           // 描くときの大きさ（canvas は 2 倍）
  const cv = document.getElementById('lcd');
  const g = cv.getContext('2d', { alpha: false });
  const FRAME = 1000 / 30;          // 台の液晶は小さいので 30 コマ / 秒で足りる
  const FONT = '"Yu Gothic UI", "Yu Gothic", Meiryo, sans-serif';
  const NUM = '"Arial Black", Impact, sans-serif';
  const TAU = Math.PI * 2;
  const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x));
  const ease = (x) => 1 - (1 - clamp(x)) ** 3;

  // ---- 状態 ----
  const L = {
    on: false,            // 見ている人がいる
    info: null,
    spin: null,           // { start, duration, stage, yokoku, hit, digits, T, from }
    digits: [7, 2, 5],    // 止まっている図柄（左・中・右）
    card: null,           // { text, sub, col, at, ms }
    idleAt: 0,
  };

  // ---- 絵の部品（はじめに 1 回だけ作る） ----
  const make = (w, h) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };

  // 図柄。奇数は赤〜橙、偶数は青〜水色、7 は金。kind: 0 = ふつう、1 = 回っているときの流れた絵
  const SW = 240, SH = 260;
  function symbol(n, blur) {
    const c = make(SW, SH), x = c.getContext('2d');
    const col = n === 7 ? ['#fffbd6', '#ffd23c', '#ff8a00', '#ffd23c'] : n % 2 ? ['#ffe9dc', '#ff7a4a', '#e2123c', '#ff6a5a'] : ['#e8fbff', '#59d0ff', '#1d52e8', '#58c4ff'];
    const glow = n === 7 ? '#ffb000' : n % 2 ? '#ff2a5a' : '#2a8cff';
    x.font = `italic 900 200px ${NUM}`;
    x.textAlign = 'center';
    x.textBaseline = 'middle';
    x.lineJoin = 'round';
    const px = SW / 2 - 8, py = SH / 2 + 8;
    x.shadowColor = glow; x.shadowBlur = 26;
    x.lineWidth = 26; x.strokeStyle = '#12061e'; x.strokeText(n, px, py);
    x.shadowBlur = 0;
    x.lineWidth = 14; x.strokeStyle = '#ffffff'; x.strokeText(n, px, py);
    x.lineWidth = 6; x.strokeStyle = glow; x.strokeText(n, px, py);
    const f = x.createLinearGradient(0, 45, 0, SH - 40);
    f.addColorStop(0, col[0]); f.addColorStop(0.48, col[1]); f.addColorStop(0.52, col[2]); f.addColorStop(1, col[3]);
    x.fillStyle = f; x.fillText(n, px, py);
    if (!blur) return c;
    const b = make(SW, SH), y = b.getContext('2d');
    y.globalAlpha = 0.055;
    for (let i = -24; i <= 24; i++) y.drawImage(c, 0, i * 2);
    return b;
  }
  const SYM = [], BLUR = [];
  for (let n = 1; n <= 9; n++) { SYM[n] = symbol(n, false); BLUR[n] = symbol(n, true); }

  // 放射の光（回して使う）
  function rays(color, count) {
    const c = make(640, 640), x = c.getContext('2d');
    x.translate(320, 320);
    const f = x.createRadialGradient(0, 0, 10, 0, 0, 320);
    f.addColorStop(0, color); f.addColorStop(1, 'rgba(0,0,0,0)');
    x.fillStyle = f;
    for (let i = 0; i < count; i++) {
      const a = (i / count) * TAU, w = TAU / count * (i % 2 ? 0.22 : 0.36);
      x.beginPath(); x.moveTo(0, 0); x.arc(0, 0, 320, a - w / 2, a + w / 2); x.fill();
    }
    return c;
  }
  const RAY = { blue: rays('rgba(70,130,255,.55)', 18), pink: rays('rgba(255,50,170,.60)', 18), red: rays('rgba(255,50,40,.75)', 26), gold: rays('rgba(255,200,60,.85)', 22), green: rays('rgba(40,230,190,.50)', 18) };

  function orb(color) {
    const c = make(128, 128), x = c.getContext('2d');
    const f = x.createRadialGradient(64, 64, 2, 64, 64, 64);
    f.addColorStop(0, '#fff'); f.addColorStop(0.22, color); f.addColorStop(1, 'rgba(0,0,0,0)');
    x.fillStyle = f; x.fillRect(0, 0, 128, 128);
    return c;
  }
  const ORB = { white: orb('rgba(190,215,255,.75)'), green: orb('rgba(40,240,120,.8)'), red: orb('rgba(255,50,50,.85)'), blue: orb('rgba(80,130,255,.7)'), pink: orb('rgba(255,70,190,.7)'), gold: orb('rgba(255,190,50,.8)') };

  const STAR = Array.from({ length: 90 }, (_, i) => ({ a: (i * 2.39996) % TAU, r: (i * 0.618034) % 1, s: 0.5 + ((i * 0.7548) % 1) }));

  // ---- 図柄の動き。時刻から位置がひとつに決まるので、途中から見ても同じ絵になる ----
  const mod9 = (n) => ((n % 9) + 9) % 9;
  const digitAt = (i) => mod9(Math.round(i)) + 1;

  // from の図柄から始めて、end で digit に止まる。slow = { at, n }: at から先は n コマをゆっくり送る
  function column(from, digit, t, end, slow) {
    const fastEnd = slow ? slow.at : end;
    const n = slow ? slow.n : 0;
    const before = mod9(digit - 1 - n) + 1;                       // ゆっくりになる瞬間の図柄
    let d = Math.max(1, Math.round(13 * fastEnd / 1000));          // 13 図柄 / 秒を目安に、つじつまの合う数へ
    d += mod9(before - from - d);
    const p0 = from - 1;
    if (t < fastEnd) return { pos: p0 + d * clamp(t / fastEnd), fast: true };
    if (!slow || t >= end) return { pos: p0 + d + n, fast: false };
    const k = clamp((t - fastEnd) / (end - fastEnd));
    return { pos: p0 + d + n * (1 - (1 - k) ** 1.35), fast: false };
  }

  function columns(s, t) {
    const T = s.T, d = s.digits, f = s.from;
    if (s.stage === 'full') {
      const slow = { at: T.t1, n: Math.max(3, Math.round((T.t3 - T.t1) / 1000 * 1.6)) };
      return [0, 1, 2].map((i) => column(f[i], d[i], t, T.t3, slow));
    }
    const at = T.t2 + 500;
    const mid = T.reach ? { at, n: Math.max(2, Math.round((T.t3 - at) / 1000 * (s.stage === 'sp' ? 1.3 : 2.2))) } : null;
    return [column(f[0], d[0], t, T.t1), column(f[1], d[1], t, T.t3, mid), column(f[2], d[2], t, T.t2)];
  }

  // ---- 描く道具 ----
  function text(s, x, y, size, fill, o = {}) {
    g.font = `${o.weight || 900} ${size}px ${o.font || FONT}`;
    g.textAlign = o.align || 'center';
    g.textBaseline = 'middle';
    g.lineJoin = 'round';
    if (o.edge !== null) { g.lineWidth = o.edgeW || size * 0.20; g.strokeStyle = o.edge || '#0a0414'; g.strokeText(s, x, y); }
    g.fillStyle = fill;
    g.fillText(s, x, y);
  }
  function vert(y, h, a, b) {
    const f = g.createLinearGradient(0, y - h / 2, 0, y + h / 2);
    f.addColorStop(0, a); f.addColorStop(1, b);
    return f;
  }
  function spinRay(img, now, speed, size, alpha) {
    g.save();
    g.globalAlpha = alpha; g.globalCompositeOperation = 'lighter';
    g.translate(W / 2, H * 0.46); g.rotate(now / 1000 * speed);
    g.drawImage(img, -size / 2, -size / 2, size, size);
    g.restore();
  }
  function glow(img, x, y, r, a = 1) {
    g.save(); g.globalAlpha = a; g.globalCompositeOperation = 'lighter';
    g.drawImage(img, x - r, y - r, r * 2, r * 2); g.restore();
  }

  // ---- 背景: 宇宙と、手前へ流れる格子の床 ----
  const THEME = {
    normal: { top: '#090720', mid: '#241058', line: '#3d7bff', ray: RAY.blue, orb: ORB.blue },
    jitan: { top: '#04161c', mid: '#0a4a56', line: '#2af0c8', ray: RAY.green, orb: ORB.green },
    kakuhen: { top: '#1a0420', mid: '#6a0a5a', line: '#ff4ac0', ray: RAY.pink, orb: ORB.pink },
    reach: { top: '#1c0310', mid: '#6a0c22', line: '#ff5a4a', ray: RAY.red, orb: ORB.red },
    win: { top: '#2a1404', mid: '#a04a08', line: '#ffd060', ray: RAY.gold, orb: ORB.gold },
  };
  function backdrop(now, name, rush) {
    const t = THEME[name], hz = H * 0.62;
    const f = g.createLinearGradient(0, 0, 0, hz);
    f.addColorStop(0, t.top); f.addColorStop(1, t.mid);
    g.fillStyle = f; g.fillRect(0, 0, W, hz);
    g.fillStyle = t.top; g.fillRect(0, hz, W, H - hz);
    spinRay(t.ray, now, rush ? 0.9 : 0.12, 620, rush ? 0.9 : 0.5);
    glow(t.orb, W / 2, hz - 12, 120 + 8 * Math.sin(now / 400), 0.7);
    // 星。急ぐときは線になって流れる
    const v = rush ? 0.9 : 0.10;
    g.strokeStyle = '#cfe0ff'; g.lineWidth = 1.2;
    for (const s of STAR) {
      const k = (s.r + now / 1000 * v * s.s) % 1, r = k * k * 330, len = rush ? 26 * k : 1.6;
      g.globalAlpha = clamp(k * 1.6) * (rush ? 0.9 : 0.7);
      const cx = Math.cos(s.a), cy = Math.sin(s.a);
      g.beginPath(); g.moveTo(W / 2 + cx * r, H * 0.46 + cy * r); g.lineTo(W / 2 + cx * (r + len), H * 0.46 + cy * (r + len)); g.stroke();
    }
    // 格子の床
    g.strokeStyle = t.line; g.globalAlpha = 0.5; g.lineWidth = 1;
    g.beginPath();
    for (let i = -9; i <= 9; i++) { g.moveTo(W / 2 + i * 16, hz); g.lineTo(W / 2 + i * 92, H); }
    const ph = (now / (rush ? 220 : 900)) % 1;
    for (let i = 0; i < 7; i++) { const k = ((i + ph) / 7) ** 2.2, y = hz + (H - hz) * k; g.moveTo(0, y); g.lineTo(W, y); }
    g.stroke();
    g.globalAlpha = 1;
  }

  // ---- 図柄 ----
  const COLX = [92, 240, 388], CY = 128, STEP = 132;
  function reel(x, y, pos, fast, k, alpha = 1) {
    const h = 128 * k, w = h * SW / SH, base = Math.floor(pos);
    for (let i = base - 1; i <= base + 2; i++) {
      const yy = y + (pos - i) * STEP * k;
      if (yy < y - STEP * k * 1.2 || yy > y + STEP * k * 1.2) continue;
      g.globalAlpha = alpha * clamp(1.25 - Math.abs(yy - y) / (STEP * k) * (fast ? 0.7 : 1.05));
      g.drawImage((fast ? BLUR : SYM)[digitAt(i)], x - w / 2, yy - h / 2, w, h);
    }
    g.globalAlpha = 1;
  }
  function still(now, digits, k, pulse) {
    digits.forEach((d, i) => {
      const s = k * (pulse ? 1.04 + 0.08 * Math.sin(now / 110 - i * 0.7) : 1 + 0.012 * Math.sin(now / 520 + i));
      const h = 128 * s, w = h * SW / SH;
      g.drawImage(SYM[d], COLX[i] - w / 2, CY - h / 2, w, h);
    });
  }

  // ---- 帯の知らせ（リーチ・確変突入など）。横から入って横へ抜ける ----
  function banner(now, at, ms, label, a, b, size = 58) {
    const t = now - at;
    if (t < 0 || t > ms) return;
    const x = W / 2 + (1 - ease(t / 220)) * W - ease((t - ms + 200) / 200) * W;
    g.save();
    g.transform(1, 0, -0.16, 1, 22, 0);
    g.fillStyle = 'rgba(5,3,14,.78)'; g.fillRect(-80, CY - size * 0.78, W + 160, size * 1.56);
    g.fillStyle = b; g.fillRect(-80, CY - size * 0.78 - 4, W + 160, 4); g.fillRect(-80, CY + size * 0.78, W + 160, 4);
    text(label, x, CY + 2, size, vert(CY, size, '#ffffff', a), { edge: b, edgeW: size * 0.12 });
    g.restore();
  }

  const YOKOKU = [null, { s: 'チャンス', a: '#7fd0ff', b: '#1a5ae0' }, { s: '熱', a: '#ffc060', b: '#e04a00' }, { s: '激熱', a: '#ff8a8a', b: '#d00030' }];

  // ---- 変動 ----
  function drawSpin(now, s, theme) {
    const t = now - s.start, T = s.T;
    const inReach = T.reach && t >= T.call && t < T.t3;
    const sp = T.sp && t >= T.sp && t < T.t3;
    const won = T.win && t >= T.win;
    const lost = T.reach && !s.hit && t >= T.t3;
    backdrop(now, won ? 'win' : inReach ? 'reach' : theme, won || sp || (inReach && s.stage === 'full'));
    const c = columns(s, t);
    if (won) {
      const k = clamp((t - T.win) / 500);
      for (let i = 0; i < 26; i++) { // 飛び散る光
        const a = i * 2.39996, r = ((t - T.win) * (0.10 + (i % 5) * 0.035)) % 330;
        glow(ORB[i % 3 ? 'gold' : 'pink'], W / 2 + Math.cos(a) * r, CY + Math.sin(a) * r * 0.7, 9 + (i % 4) * 4, 0.9);
      }
      still(now, s.digits, 0.92, true);
      const y = 226 - 6 * Math.abs(Math.sin(now / 160));
      text('大当たり', W / 2, y, 60 * ease(k * 1.4), vert(y, 60, '#ffffff', '#ffc21a'), { edge: '#c01030', edgeW: 9 });
      if (k < 1) { g.globalAlpha = 1 - k; g.fillStyle = '#fff'; g.fillRect(0, 0, W, H); g.globalAlpha = 1; }
    } else if (sp) {
      // スーパーリーチ: 左右の図柄は脇へ寄り、中の図柄が大きく迫る
      const k = ease((t - T.sp) / 500), near = clamp((t - T.sp) / (T.t3 - T.sp));
      const shake = near > 0.75 ? (near - 0.75) * 14 : 0;
      const x = W / 2 + Math.sin(now / 23) * shake, y = CY + 8 + Math.cos(now / 19) * shake;
      glow(ORB.red, x, y, 90 + 80 * near, 0.8);
      reel(COLX[0] - 34 * k, CY - 46 * k, c[0].pos, false, 1 - 0.45 * k);
      reel(COLX[2] + 34 * k, CY - 46 * k, c[2].pos, false, 1 - 0.45 * k);
      reel(x, y, c[1].pos, false, 1 + 0.42 * k + 0.08 * Math.sin(now / 120));
    } else {
      const k = inReach ? 1 + 0.05 * Math.sin(now / 100) : 1;
      reel(COLX[0], CY, c[0].pos, c[0].fast, k);
      reel(COLX[2], CY, c[2].pos, c[2].fast, k);
      reel(COLX[1], CY, c[1].pos, c[1].fast, inReach ? 1.12 : 1);
      if (lost) { g.fillStyle = 'rgba(4,4,14,.45)'; g.fillRect(0, 0, W, H); }
    }
    if (T.yokoku) { const y = YOKOKU[Math.min(3, s.yokoku)]; banner(now, s.start + T.yokoku, Math.min(1100, T.t3 - T.yokoku), y.s, y.a, y.b, s.yokoku === 3 ? 78 : 62); }
    if (T.reach) banner(now, s.start + T.call, 1200, s.stage === 'full' ? '全回転' : 'リーチ', '#ffd24a', '#e01040', 74);
    if (T.sp) banner(now, s.start + T.sp, 1500, 'スーパーリーチ', '#ff9af0', '#8a10d8', 56);
    if (T.sp && t >= T.sp && t < T.sp + 260) { g.globalAlpha = 1 - (t - T.sp) / 260; g.fillStyle = '#fff'; g.fillRect(0, 0, W, H); g.globalAlpha = 1; }
  }

  // ---- 大当たり中 ----
  function drawJackpot(now, i) {
    const jp = i.jackpot, per = i.roundCount || 9;
    backdrop(now, 'win', true);
    g.fillStyle = 'rgba(8,3,14,.45)'; g.fillRect(0, 0, W, H);
    L.digits.forEach((d, n) => g.drawImage(SYM[d], 10 + n * 42, 8, 48, 52));
    text(jp.kind === 'kakuhen' ? '確変大当たり' : '大当たり', 318, 34, 34, vert(34, 34, '#fff', '#ffd23c'), { edge: '#b01030', edgeW: 7 });
    text('ROUND', 122, 106, 34, '#ffffff', { font: NUM, edge: '#6a10a0' });
    text(String(jp.round), 252, 104, 92, vert(104, 80, '#ffffff', '#ffb000'), { font: NUM, edge: '#a01030', edgeW: 12 });
    text('/ ' + jp.rounds, 356, 114, 40, '#ffe6b0', { font: NUM, edge: '#6a10a0' });
    const w = 40, x0 = W / 2 - (per - 1) * w / 2; // 入った玉の数だけ灯る
    for (let n = 0; n < per; n++) {
      const lit = n < jp.count;
      g.beginPath(); g.arc(x0 + n * w, 178, 13, 0, TAU);
      g.fillStyle = lit ? '#ffd23c' : 'rgba(255,255,255,.12)'; g.fill();
      g.lineWidth = 2.5; g.strokeStyle = lit ? '#fff' : 'rgba(255,255,255,.4)'; g.stroke();
      if (lit) glow(ORB.gold, x0 + n * w, 178, 24, 0.7);
    }
    const got = ((jp.round - 1) * per + Math.min(per, jp.count)) * (i.pay || 15);
    text('+' + got.toLocaleString('ja-JP'), 128, 236, 46, vert(236, 46, '#fff', '#7fffb0'), { font: NUM, edge: '#04402a' });
    if (jp.open || now % 900 < 620) text(jp.open ? '右を狙え ▶▶' : 'まもなく開放', 350, 236, 32, jp.open ? '#ffe070' : '#d8e4ff', { edge: '#50104a' });
  }

  // ---- 待機（だれも座っていない台） ----
  function drawAttract(now) {
    backdrop(now, 'normal', false);
    const y = 104 + 4 * Math.sin(now / 700);
    glow(ORB.pink, W / 2, y, 170, 0.35);
    g.save(); g.transform(1, 0, -0.12, 1, 14, 0);
    text('NOVA', W / 2, y - 30, 78, vert(y - 30, 70, '#ffffff', '#59d0ff'), { font: NUM, edge: '#1a2ad0', edgeW: 12 });
    text('DROP', W / 2, y + 42, 78, vert(y + 42, 70, '#ffffff', '#ff5ac8'), { font: NUM, edge: '#7a0a90', edgeW: 12 });
    g.restore();
    if (now % 1600 < 1150) text('遊技できます', W / 2, 232, 30, '#ffffff', { edge: '#1a1050' });
  }

  // ---- 上と下の帯: 状態と保留 ----
  function strip(now, i) {
    if (i.mode !== 'normal') {
      const kaku = i.mode === 'kakuhen';
      g.fillStyle = kaku ? 'rgba(190,10,120,.85)' : 'rgba(6,120,110,.85)'; g.fillRect(0, 0, W, 30);
      text(kaku ? '確変中' : `時短 残り ${i.jitanLeft} 回`, 14, 16, 22, '#fff', { align: 'left', edge: 'rgba(0,0,0,.6)', edgeW: 4 });
      if (now % 1000 < 700) text('右打ち ▶▶▶', W - 14, 16, 22, '#ffe470', { align: 'right', edge: 'rgba(0,0,0,.6)', edgeW: 4 });
    }
    g.fillStyle = 'rgba(4,3,14,.6)'; g.fillRect(0, H - 38, W, 38);
    text('保留', 40, H - 18, 20, '#c8d4f0', { edge: null });
    for (let n = 0; n < 4; n++) {
      const x = 96 + n * 44, y = H - 19, c = n < i.hold ? (i.holds[n] || 'white') : null;
      g.beginPath(); g.arc(x, y, 12, 0, TAU); g.lineWidth = 2; g.strokeStyle = 'rgba(200,215,255,.5)'; g.stroke();
      if (!c) continue;
      const b = y - 2.5 * Math.abs(Math.sin(now / 260 + n));
      glow(ORB[c] || ORB.white, x, b, 25, 1); glow(ORB[c] || ORB.white, x, b, 14, 1);
    }
    text('NOVA DROP', W - 14, H - 18, 20, '#8fb4ff', { font: NUM, align: 'right', edge: null });
  }

  // ---- 1 コマ ----
  function render(now) {
    const i = L.info;
    g.setTransform(2, 0, 0, 2, 0, 0);
    if (!i) return drawAttract(now);
    let s = L.spin;
    if (s && now - s.start >= s.duration) { L.digits = s.digits; L.spin = s = null; L.idleAt = now; }
    if (i.jackpot && !s) drawJackpot(now, i);
    else if (s) { drawSpin(now, s, i.mode); if (!(s.T.win && now - s.start > s.T.win)) strip(now, i); }
    else if (!i.seated && now - L.idleAt > 6000) drawAttract(now);
    else { backdrop(now, i.mode, false); still(now, L.digits, 1, false); strip(now, i); }
    const c = L.card;
    if (c) {
      if (now - c.at > c.ms) L.card = null;
      else banner(now, c.at, c.ms, c.text, c.a, c.b, 64);
    }
  }

  // ---- 届いた知らせ ----
  function setSpin(sp, now) {
    const start = now - (sp.elapsed || 0), cur = L.spin, digits = sp.digits.map(Number);
    if (cur && cur.duration === sp.duration && Math.abs(cur.start - start) < 900 && cur.digits.join() === digits.join()) return; // 同じ変動の送り直し
    if ((sp.elapsed || 0) >= sp.duration) { if (!cur) L.digits = digits; return; }
    L.spin = { start, duration: sp.duration, stage: sp.stage, yokoku: sp.yokoku || 0, hit: !!sp.hit, digits, T: window.PachiTimes(sp), from: cur ? cur.digits : L.digits };
  }
  const card = (at, text, a, b) => { L.card = { at, text, a, b, ms: 2300 }; };

  function receive(d, now) {
    if (d.type === 'off') { L.on = false; return; }
    if (d.type !== 'state' && d.type !== 'tick') return;
    if (!L.on) { L.on = true; requestAnimationFrame(loop); }
    if (d.info) {
      const was = L.info;
      L.info = d.info;
      L.info.holds = Array.isArray(d.info.holds) ? d.info.holds : []; // 空の表は {} で届く
      if (was && was.seated && !d.info.seated) L.idleAt = now;
    }
    for (const e of Array.isArray(d.events) ? d.events : []) {
      if (e.t === 'spin') setSpin(e, now);
      else if (e.t === 'jackpotEnd') { L.spin = null; if (e.mode === 'kakuhen') card(now, '確変突入', '#ff8ae0', '#c00a80'); else card(now, `時短 ${d.info.jitan} 回`, '#8affe0', '#0a8a78'); }
      else if (e.t === 'jitanEnd') card(now, '時短終了', '#c8d4f0', '#3a4a80');
    }
    if (d.info && d.info.spin) setSpin(d.info.spin, now);
  }
  addEventListener('message', (e) => receive(e.data || {}, performance.now()));

  let last = 0;
  function loop(now) {
    if (!L.on) return;
    requestAnimationFrame(loop);
    if (now - last < FRAME - 4) return;
    last = now;
    render(performance.now());
  }

  // ---- 見本（?preview&scene=reach&at=5000）。1 コマだけ描く ----
  const Q = new URLSearchParams(location.search);
  if (Q.has('preview')) {
    const at = Number(Q.get('at')) || 0, scene = Q.get('scene') || 'idle';
    const base = { mode: Q.get('mode') || 'normal', jitanLeft: 62, hold: 3, holds: ['white', 'green', 'red'], seated: true, pay: 15, roundCount: 9, jitan: 100, spin: null, jackpot: null };
    const SPIN = { none: [6000, [3, 8, 5]], reach: [16000, [7, 7, 7]], miss: [12000, [4, 5, 4]], sp: [30000, [7, 7, 7]], full: [22000, [3, 3, 3]] };
    const now = 100000;
    if (SPIN[scene]) base.spin = { elapsed: at, duration: SPIN[scene][0], stage: scene === 'miss' ? 'reach' : scene, yokoku: Number(Q.get('yokoku')) || 0, hit: scene !== 'none' && scene !== 'miss', digits: SPIN[scene][1] };
    if (scene === 'jackpot') base.jackpot = { kind: 'kakuhen', round: 3, rounds: 10, count: 4, open: true };
    if (scene === 'attract') base.seated = false;
    receive({ type: 'state', info: base, events: [] }, now);
    if (scene === 'card') card(now - 600, '確変突入', '#ff8ae0', '#c00a80');
    if (scene === 'jackpot') L.digits = [7, 7, 7];
    L.on = false;
    render(now);
  }
  window.PachiLcd = { L, receive, render, columns, digitAt };
})();
