// ta-arcade の管理画面（/arcadeadmin）と、打っている管理者の横に出る管理パネル
(() => {
  'use strict';

  const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'ta-arcade';
  const Q = new URLSearchParams(location.search);
  const PREVIEW = Q.has('preview');
  const $ = (id) => document.getElementById(id);
  const fmt = (n) => Math.floor(n || 0).toLocaleString('ja-JP');
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

  // lucide の線画（16px・線幅 1.5）
  const ICON = {
    plus: '<path d="M5 12h14"/><path d="M12 5v14"/>',
    x: '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>',
    pin: '<path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z"/><circle cx="12" cy="10" r="3"/>',
    reset: '<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/>',
    trash: '<path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/><path d="M10 11v6"/><path d="M14 11v6"/>',
    refresh: '<path d="M21 12a9 9 0 1 1-9-9c2.52 0 4.93 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/>',
  };
  const icon = (n) => `<svg class="a-svg" viewBox="0 0 24 24" aria-hidden="true">${ICON[n]}</svg>`;

  async function post(name, data = {}) {
    if (PREVIEW) return Mock[name] ? Mock[name](data) : { ok: true };
    try {
      const r = await fetch(`https://${RES}/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json; charset=UTF-8' }, body: JSON.stringify(data) });
      return await r.json();
    } catch (e) {
      return { ok: false, reason: '通信に失敗しました' };
    }
  }

  const MODE = { normal: '通常', big: 'BIG 中', reg: 'REG 中' };
  const dot = (on, text) => (on ? `<i class="a-dot"></i>${text}` : text);

  // ゲームごとの見せ方。台の一覧・データ・台の中の状態で使う
  //   summary: 一覧の 1 行、nums: データカウンターの数字、graph: 棒の見出しと色分け（hot は履歴の t）、
  //   rate: 確率の 1 行、state: 台の中、empty: データを消した後の形（見本用）
  const GAMES = {
    slot: {
      summary: (d) => `BIG ${fmt(d.big)} · REG ${fmt(d.reg)}`,
      nums: (d) => [['現在', d.since], ['BIG', d.big], ['REG', d.reg], ['総回転', d.total]],
      graph: { cap: 'ボーナス間の回転数', hot: 'big', hotLabel: 'BIG', coldLabel: 'REG' },
      rate: (d) => `ボーナス合算 <span class="a-num">${rate(d.total, (d.big || 0) + (d.reg || 0))}</span>　BIG <span class="a-num">${rate(d.total, d.big)}</span>　REG <span class="a-num">${rate(d.total, d.reg)}</span>`,
      state: (st) => {
        const left = st.mode && st.mode !== 'normal' ? `（あと ${fmt(Math.max(0, (A.bonusEnd[st.mode] || 0) - (st.bonusPay || 0)))} 枚）` : '';
        return [
          ['状態', `${MODE[st.mode] || '—'}${left}`],
          ['ボーナスの持ち越し', st.carried ? dot(true, st.carried.toUpperCase()) : 'なし'],
          ['告知ランプ', st.lamp ? dot(true, '点灯') : '消灯'],
        ];
      },
      note: '6 がいちばん出る。打っている人には見えない。変えるとすぐ次のゲームから効く',
      empty: () => ({ total: 0, big: 0, reg: 0, since: 0, history: [] }),
    },
    pachi: {
      summary: (d) => `確変 ${fmt(d.kakuhen)} · 通常 ${fmt(d.normal)}`,
      nums: (d) => [['現在', d.since], ['確変', d.kakuhen], ['通常', d.normal], ['総回転', d.total]],
      graph: { cap: '大当たり間の回転数', hot: 'kakuhen', hotLabel: '確変', coldLabel: '通常' },
      rate: (d) => `大当たり合算 <span class="a-num">${rate(d.total, (d.kakuhen || 0) + (d.normal || 0))}</span>　確変 <span class="a-num">${fmt(d.kakuhen)}</span> 回　通常 <span class="a-num">${fmt(d.normal)}</span> 回`,
      state: (st) => {
        const jp = st.jackpot;
        const mode = jp ? dot(true, `大当たり中（${jp.kind === 'kakuhen' ? '確変' : '通常'} ${jp.round} / ${jp.rounds}R）`)
          : st.mode === 'kakuhen' ? dot(true, '確変中')
            : st.mode === 'jitan' ? dot(true, `時短（残り ${fmt(st.jitanLeft)} 回転）`) : '通常';
        return [
          ['状態', mode],
          ['保留', `${fmt(st.hold)} 個`],
          ['変動', st.spin ? (st.spin.hit ? dot(true, '当たりの変動中') : ({ reach: 'リーチ中', sp: 'スーパーリーチ中', full: '全回転中' })[st.spin.stage] || '変動中') : '止まっている'],
        ];
      },
      note: '6 がいちばん出る。打っている人には見えない。変えるとすぐ次の変動から効く',
      empty: () => ({ total: 0, kakuhen: 0, normal: 0, since: 0, history: [] }),
    },
    pusher: {
      summary: (d) => `ジャックポット ${fmt(d.jackpot)} · 中当たり ${fmt(d.mid)}`,
      nums: (d) => [['現在', d.since], ['ジャックポット', d.jackpot], ['中当たり', d.mid], ['総投入', d.total]],
      graph: { cap: '中当たり以上の間の投入枚数', hot: 'jackpot', hotLabel: 'ジャックポット', coldLabel: '中当たり' },
      rate: (d) => `払い出し <span class="a-num">${d.total > 0 ? ((d.paid || 0) / d.total * 100).toFixed(1) + '%' : '—'}</span>（${fmt(d.paid)} / ${fmt(d.total)} 枚）　小当たり <span class="a-num">${fmt(d.small)}</span> 回`,
      state: (st) => [
        ['状態', st.jp ? dot(true, `ジャックポットの払い出し中（あと ${fmt(st.queue)} 枚）`) : st.queue > 0 ? dot(true, `当たりの払い出し中（あと ${fmt(st.queue)} 枚）`)
          : st.spin ? (st.spin.kind ? dot(true, '当たりの変動中') : '変動中') : st.running === false ? '止まっている' : st.tail ? '前の人の残りを精算中' : '通常'],
        ['抽選まで', `玉あと ${fmt(st.need)} 個`],
        ['抽選の残り回数', `${fmt(st.hold)} 回`],
        ['ジャックポットの積み立て', `${fmt(st.pool)} 枚`],
      ],
      note: '6 がいちばん出る。打っている人には見えない。変えるとすぐ次の抽選から効く',
      empty: () => ({ total: 0, paid: 0, jackpot: 0, mid: 0, small: 0, since: 0, pool: 100, history: [] }),
    },
  };
  const gameOf = (m) => GAMES[m.game] || GAMES.slot;

  // =====================================================================
  // 管理画面
  // =====================================================================
  const A = { open: false, machines: [], games: [], sel: null, view: 'detail', placeGame: null, placeSetting: 1, confirm: null, defaultSetting: 1, bonusEnd: { big: 252, reg: 96 } };
  let root = null, toastTimer = null, confirmTimer = null;

  // 窓の枠は最初に一度だけ作る。ボタンを押した時は中身（台数・一覧・右側）だけを差し替える。
  // 枠ごと作り直すと、開く時のアニメーションが毎回やり直しになり、一覧のスクロールも先頭に戻る
  function ensureRoot() {
    if (root) return root;
    root = document.createElement('div');
    root.id = 'admin';
    root.className = 'hidden';
    root.innerHTML = `
      <div class="a-win" role="dialog" aria-label="Arcade 管理">
        <header class="a-head">
          <span class="a-brand">Arcade<span>管理</span></span>
          <span class="a-unpaid hidden" data-part="unpaid"></span>
          <span class="a-spacer"></span>
          <button class="a-btn quiet" data-act="refresh" title="読み込み直す">${icon('refresh')}</button>
          <button class="a-btn quiet" data-act="close"><span class="a-key">Esc</span>閉じる</button>
        </header>
        <div class="a-body">
          <aside class="a-side">
            <div class="a-side-top">
              <span class="a-count">近い順 · <span class="a-num" data-part="count">0</span> 台</span>
              <button class="a-btn primary" data-act="place">${icon('plus')}台を置く</button>
            </div>
            <div class="a-list" data-part="list"></div>
          </aside>
          <main class="a-main" data-part="main"></main>
        </div>
      </div>
      <div class="a-toast hide" id="aToast"></div>`;
    document.body.appendChild(root);
    root.addEventListener('click', onClick);
    return root;
  }

  const part = (name) => root.querySelector(`[data-part="${name}"]`);

  function scaleWin() {
    const s = Math.min(innerWidth * 0.94 / 1200, innerHeight * 0.92 / 760, 1.6);
    const win = root && root.querySelector('.a-win');
    if (win) win.style.setProperty('--a-scale', s.toFixed(3));
  }
  window.addEventListener('resize', scaleWin);

  function selected() { return A.machines.find((m) => m.id === A.sel) || null; }
  function defaultSetting(name) {
    const g = A.games.find((x) => x.name === name);
    return (g && g.defaultSetting) || A.defaultSetting || 1;
  }

  function rowHtml(m) {
    const d = m.data || {};
    return `<button class="a-row${m.id === A.sel && A.view === 'detail' ? ' sel' : ''}" data-act="select" data-id="${m.id}">
      <i class="a-dot${m.lamp ? '' : ' off'}" title="${m.lamp ? 'ランプが灯っている' : ''}"></i>
      <span class="t"><span class="id">#${m.id}</span><span class="name">${esc(m.label)}</span></span>
      <span class="s">設定${m.setting}</span>
      <span class="m"><span class="a-num">${fmt(m.dist)} m</span><span class="a-num">${gameOf(m).summary(d)}</span>${m.busy ? '<span class="busy">打っている人あり</span>' : ''}</span>
    </button>`;
  }

  function graphHtml(d, G) {
    const hist = (d.history || []).slice(0, 8).reverse(); // 古い順に左から
    const items = hist.map((h) => ({ cls: h.t === G.hot ? 'big' : 'reg', g: h.g }));
    items.push({ cls: 'now', g: d.since || 0 });
    const max = Math.max(200, ...items.map((i) => i.g));
    const bars = items.map((i) => `<div class="bar ${i.cls}"><i style="height:${Math.max(2, Math.round(i.g / max * 100))}%"></i><em>${fmt(i.g)}</em></div>`).join('');
    return `<div class="a-graph">
      <div class="cap"><span>${G.cap}</span><span class="a-num">${hist.length ? '古い順' : 'まだありません'}</span></div>
      <div class="bars">${bars}</div>
      <div class="legend"><span><i style="background:var(--a-mark)"></i>${G.hotLabel}</span><span><i style="background:#4a4a50"></i>${G.coldLabel}</span><span><i style="box-shadow:inset 0 0 0 1px var(--a-muted)"></i>現在</span></div>
    </div>`;
  }

  function rate(total, n) { return n > 0 ? `1/${(total / n).toFixed(1)}` : '—'; }

  function detailHtml(m) {
    if (!m) {
      return `<div class="a-empty">${A.machines.length ? '左の一覧から台を選んでください' : 'まだ台がありません。「台を置く」から、見ている場所に台を置けます'}</div>`;
    }
    const d = m.data || {};
    const st = m.state || {};
    const game = A.games.find((g) => g.name === m.game);
    const confirmRemove = A.confirm === 'remove:' + m.id;
    const confirmReset = A.confirm === 'reset:' + m.id;
    const G = gameOf(m);
    return `
      <div>
        <div class="a-title"><h2>${esc(m.label)}</h2><span class="id">#${m.id}</span></div>
        <div class="a-meta">
          <span>${m.busy ? '打っている人: ' + esc(m.seatName || 'あり') : '空き'}</span>
          <span class="a-num">${fmt(m.dist)} m 先</span>
          <span class="a-num">${m.x.toFixed(1)}, ${m.y.toFixed(1)}, ${m.z.toFixed(1)}</span>
        </div>
      </div>

      <section class="a-section">
        <h3>データ</h3>
        <div class="a-counter">
          <div class="nums">
            ${G.nums(d).map(([k, v]) => `<div><span>${k}</span><b>${fmt(v)}</b></div>`).join('')}
          </div>
          ${graphHtml(d, G.graph)}
          <div class="rate">${G.rate(d)}</div>
        </div>
      </section>

      ${game && game.settings ? `
      <section class="a-section">
        <h3>設定</h3>
        <div class="a-seg num">${[1, 2, 3, 4, 5, 6].map((s) => `<button data-act="setting" data-v="${s}" class="${s === m.setting ? 'on' : ''}">${s}</button>`).join('')}</div>
        <div class="note">${G.note}</div>
      </section>` : ''}

      <section class="a-section">
        <h3>台の中</h3>
        <div class="a-state">
          ${G.state(st).map(([k, v]) => `<div><span>${k}</span><b>${v}</b></div>`).join('')}
        </div>
      </section>

      <div class="a-actions">
        <button class="a-btn" data-act="teleport">${icon('pin')}この台へ移動</button>
        <button class="a-btn quiet" data-act="reset">${icon('reset')}${confirmReset ? 'もう一度押すと消す' : 'データを消す'}</button>
        <span class="a-spacer"></span>
        <button class="a-btn danger${confirmRemove ? ' confirm' : ''}" data-act="remove">${icon('trash')}${confirmRemove ? 'もう一度押すと撤去' : '撤去する'}</button>
      </div>`;
  }

  function placeHtml() {
    const g = A.games.find((x) => x.name === A.placeGame) || A.games[0];
    return `
      <div>
        <div class="a-title"><h2>台を置く</h2></div>
        <div class="a-meta"><span>ゲームと設定を選ぶと、画面を閉じて設置に入る。見ている場所に台の見本が出る</span></div>
      </div>
      <section class="a-section">
        <h3>ゲーム</h3>
        <div class="a-games">${A.games.map((x) => `<button class="a-game${g && x.name === g.name ? ' sel' : ''}" data-act="pickGame" data-v="${x.name}"><i class="radio"></i>${esc(x.label)}</button>`).join('')}</div>
      </section>
      ${g && g.settings ? `
      <section class="a-section">
        <h3>設定</h3>
        <div class="a-seg num">${[1, 2, 3, 4, 5, 6].map((s) => `<button data-act="placeSetting" data-v="${s}" class="${s === A.placeSetting ? 'on' : ''}">${s}</button>`).join('')}</div>
      </section>` : ''}
      <section class="a-section">
        <h3>設置中の操作</h3>
        <div class="a-keys">
          <span class="k"><span class="a-key">マウス</span></span><span>置く場所</span>
          <span class="k"><span class="a-key">ホイール</span><span class="a-key">Q</span><span class="a-key">E</span></span><span>向き（Shift で細かく）</span>
          <span class="k"><span class="a-key">G</span></span><span>近くの台の隣にそろえる（入・切）</span>
          <span class="k"><span class="a-key">Enter</span></span><span>置く（続けて何台でも）</span>
          <span class="k"><span class="a-key">Backspace</span></span><span>終わってこの画面に戻る</span>
        </div>
      </section>
      <div class="a-actions">
        <button class="a-btn primary" data-act="startPlace">設置を始める</button>
        <button class="a-btn quiet" data-act="cancelPlace">やめる</button>
      </div>`;
  }

  function render() {
    ensureRoot();
    const sorted = A.machines.slice().sort((a, b) => a.dist - b.dist);
    part('count').textContent = sorted.length;
    // 払い戻せずに残っているお金があれば、上に出す（次に座ったときと起動時に払い直される）
    const up = part('unpaid');
    const has = !!(A.unpaid && A.unpaid.count > 0);
    up.classList.toggle('hidden', !has);
    if (has) up.innerHTML = `<i class="a-dot"></i>未払い <span class="a-num">${fmt(A.unpaid.count)}</span> 件 · <span class="a-num">${fmt(A.unpaid.total)}</span>円`;
    const list = part('list');
    const top = list.scrollTop; // 差し替えてもスクロール位置は残す
    list.innerHTML = sorted.map(rowHtml).join('') || '<div class="a-empty">まだ台がありません</div>';
    list.scrollTop = top;
    part('main').innerHTML = A.view === 'place' ? placeHtml() : detailHtml(selected());
    scaleWin();
  }

  function toast(text) {
    const el = $('aToast');
    if (!el || !text) return;
    el.textContent = text;
    el.classList.remove('hide');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.add('hide'), 2600);
  }

  function replaceRow(row) {
    if (!row) return;
    const i = A.machines.findIndex((m) => m.id === row.id);
    if (i >= 0) A.machines[i] = Object.assign({}, A.machines[i], row);
  }

  function armConfirm(key) {
    A.confirm = key;
    clearTimeout(confirmTimer);
    confirmTimer = setTimeout(() => { A.confirm = null; if (A.open) render(); }, 3000);
  }

  async function onClick(e) {
    const btn = e.target.closest('[data-act]');
    if (!btn) return;
    btn.blur();
    const act = btn.dataset.act;
    const m = selected();
    switch (act) {
      case 'close': return close();
      case 'refresh': {
        const res = await post('admin:refresh');
        if (res && res.machines) { load(res, false); toast('読み込み直しました'); }
        return;
      }
      case 'select': A.sel = +btn.dataset.id; A.view = 'detail'; A.confirm = null; return render();
      case 'place':
        A.view = 'place';
        A.placeGame = A.placeGame || (A.games[0] && A.games[0].name);
        A.placeSetting = defaultSetting(A.placeGame);
        return render();
      case 'pickGame': A.placeGame = btn.dataset.v; A.placeSetting = defaultSetting(A.placeGame); return render();
      case 'placeSetting': A.placeSetting = +btn.dataset.v; return render();
      case 'cancelPlace': A.view = 'detail'; return render();
      case 'startPlace':
        A.open = false;
        root.classList.add('hidden');
        return post('admin:place', { game: A.placeGame, setting: A.placeSetting });
      case 'setting': {
        if (!m) return;
        const res = await post('admin:setting', { id: m.id, setting: +btn.dataset.v });
        if (res && res.ok) { replaceRow(res.row); render(); toast(`#${m.id} を設定${res.row.setting} にしました`); } else toast((res && res.reason) || '変えられませんでした');
        return;
      }
      case 'reset': {
        if (!m) return;
        if (A.confirm !== 'reset:' + m.id) { armConfirm('reset:' + m.id); return render(); }
        A.confirm = null;
        const res = await post('admin:reset', { id: m.id });
        if (res && res.ok) { replaceRow(res.row); render(); toast(`#${m.id} のデータを消しました`); } else toast((res && res.reason) || '消せませんでした');
        return;
      }
      case 'remove': {
        if (!m) return;
        if (A.confirm !== 'remove:' + m.id) { armConfirm('remove:' + m.id); return render(); }
        A.confirm = null;
        const res = await post('admin:remove', { id: m.id });
        if (res && res.ok) {
          A.machines = A.machines.filter((x) => x.id !== m.id);
          A.sel = null;
          render();
          toast(`#${m.id} を撤去しました`);
        } else { render(); toast((res && res.reason) || '撤去できませんでした'); }
        return;
      }
      case 'teleport':
        if (!m) return;
        A.open = false;
        root.classList.add('hidden');
        return post('admin:teleport', { id: m.id, x: m.x, y: m.y, z: m.z, h: m.h });
    }
  }

  function load(d, reset) {
    A.machines = d.machines || [];
    A.games = d.games || [];
    A.defaultSetting = d.defaultSetting || 1;
    if (d.bonusEnd) A.bonusEnd = d.bonusEnd;
    A.unpaid = d.unpaid || null;
    if (reset) { A.view = 'detail'; A.confirm = null; }
    if (d.select) A.sel = d.select;
    if (!A.machines.some((m) => m.id === A.sel)) {
      const near = A.machines.slice().sort((a, b) => a.dist - b.dist)[0];
      A.sel = near ? near.id : null;
    }
    render();
  }

  function open(d) {
    A.open = true;
    ensureRoot();
    part('list').scrollTop = 0; // 開き直した時は一覧の先頭から
    clearTimeout(toastTimer);
    $('aToast').classList.add('hide'); // 前に開いていた時のお知らせは消す
    load(d, true);
    root.classList.remove('hidden');
    if (d.message) toast(d.message);
  }

  function close() {
    A.open = false;
    if (root) root.classList.add('hidden');
    post('admin:close');
  }

  window.addEventListener('keydown', (e) => {
    if (!A.open) return;
    if (e.key === 'Escape') { e.preventDefault(); close(); }
  });

  window.addEventListener('message', (e) => {
    const d = e.data || {};
    if (d.action === 'admin') open(d);
    else if (d.action === 'adminClose' && A.open) { A.open = false; if (root) root.classList.add('hidden'); }
  });

  // =====================================================================
  // 打っている管理者の横の管理パネル（app.js が台の情報を渡す）
  // =====================================================================
  const panel = $('slotAdmin');
  let last = null;

  function renderPanel(info) {
    last = info;
    if (!info || !info.admin) { panel.classList.add('hidden'); return false; }
    const a = info.admin;
    panel.classList.remove('hidden');
    const force = a.force || 'off';
    panel.innerHTML = `
      <div class="h"><b>管理</b><span class="a-num">台 #${info.id}</span></div>
      <div class="grp">
        <span>確実に当たり</span>
        <div class="a-seg" style="grid-template-columns:repeat(3,1fr)">
          ${[['off', '切'], ['big', 'BIG'], ['reg', 'REG']].map(([v, l]) => `<button data-force="${v}" class="${force === v ? (v === 'off' ? 'on neutral' : 'on') : ''}">${l}</button>`).join('')}
        </div>
        <div class="note">${force === 'off' ? '入れると、次のレバーから毎回ボーナスが当たり、どこで押しても揃う' : `<span class="force-on">入っています</span>。通常時のレバーごとに ${force.toUpperCase()} が揃う。ボーナス中は普段どおり`}</div>
      </div>
      <div class="grp">
        <span>設定</span>
        <div class="a-seg num" style="grid-template-columns:repeat(6,1fr)">
          ${[1, 2, 3, 4, 5, 6].map((s) => `<button data-setting="${s}" class="${a.setting === s ? 'on' : ''}">${s}</button>`).join('')}
        </div>
      </div>
      <dl>
        <dt>状態</dt><dd>${MODE[info.mode] || '—'}</dd>
        <dt>持ち越し</dt><dd>${a.carried ? `<i class="a-dot"></i>${a.carried.toUpperCase()}` : 'なし'}</dd>
        <dt>告知ランプ</dt><dd>${info.lamp ? '<i class="a-dot"></i>点灯' : '消灯'}</dd>
      </dl>
      <div class="note">G か Esc で閉じて、台に戻る</div>`;
    return true;
  }

  panel.addEventListener('click', async (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    b.blur();
    let res = null;
    if (b.dataset.force) res = await post('slotAdmin:force', { mode: b.dataset.force === 'off' ? null : b.dataset.force });
    else if (b.dataset.setting) res = await post('slotAdmin:setting', { setting: +b.dataset.setting });
    if (res && res.ok && res.info && window.SlotApp) window.SlotApp.applyInfo(res.info);
  });

  window.SlotAdminPanel = { render: renderPanel };

  // ---- パチンコ（pachi.js が台の情報を渡す） ----
  const pPanel = $('pachiAdmin');

  function renderPachiPanel(info) {
    if (!info || !info.admin) { pPanel.classList.add('hidden'); return false; }
    const a = info.admin;
    pPanel.classList.remove('hidden');
    const force = a.force || 'off';
    const label = { kakuhen: '確変', normal: '通常' };
    pPanel.innerHTML = `
      <div class="h"><b>管理</b><span class="a-num">台 #${info.id}</span></div>
      <div class="grp">
        <span>確実に当たり</span>
        <div class="a-seg" style="grid-template-columns:repeat(3,1fr)">
          ${[['off', '切'], ['kakuhen', '確変'], ['normal', '通常']].map(([v, l]) => `<button data-force="${v}" class="${force === v ? (v === 'off' ? 'on neutral' : 'on') : ''}">${l}</button>`).join('')}
        </div>
        <div class="note">${force === 'off' ? '入れると、通常時の変動が毎回大当たりになる' : `<span class="force-on">入っています</span>。通常時の変動が毎回 ${label[force]}当たりになる。確変・時短中は普段どおり`}</div>
      </div>
      <div class="grp">
        <span>設定</span>
        <div class="a-seg num" style="grid-template-columns:repeat(6,1fr)">
          ${[1, 2, 3, 4, 5, 6].map((s) => `<button data-setting="${s}" class="${a.setting === s ? 'on' : ''}">${s}</button>`).join('')}
        </div>
      </div>
      <dl>
        ${GAMES.pachi.state(info).map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join('')}
      </dl>
      <div class="note">G か Esc で閉じて、台に戻る</div>`;
    return true;
  }

  pPanel.addEventListener('click', async (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    b.blur();
    let res = null;
    if (b.dataset.force) res = await post('pachiAdmin:force', { mode: b.dataset.force === 'off' ? null : b.dataset.force });
    else if (b.dataset.setting) res = await post('pachiAdmin:setting', { setting: +b.dataset.setting });
    if (res && res.ok && res.info && window.PachiApp) window.PachiApp.applyInfo(res.info);
  });

  window.PachiAdminPanel = { render: renderPachiPanel };

  // ---- コインプッシャー（pusher.js が台の情報を渡す） ----
  const uPanel = $('pusherAdmin');

  function renderPusherPanel(info) {
    if (!info || !info.admin) { uPanel.classList.add('hidden'); return false; }
    const a = info.admin;
    uPanel.classList.remove('hidden');
    const force = a.force || 'off';
    const label = { jackpot: 'ジャックポット', mid: '中当たり', small: '小当たり' };
    uPanel.innerHTML = `
      <div class="h"><b>管理</b><span class="a-num">台 #${info.id}</span></div>
      <div class="grp">
        <span>次の抽選</span>
        <div class="a-seg" style="grid-template-columns:repeat(4,1fr)">
          ${[['off', '切'], ['jackpot', '大'], ['mid', '中'], ['small', '小']].map(([v, l]) => `<button data-force="${v}" class="${force === v ? (v === 'off' ? 'on neutral' : 'on') : ''}">${l}</button>`).join('')}
        </div>
        <div class="note">${force === 'off' ? '入れると、次の抽選（玉を決まった数落としたとき）が 1 回だけ当たる' : `<span class="force-on">入っています</span>。次の抽選が 1 回だけ${label[force]}になる`}</div>
      </div>
      <div class="grp">
        <span>設定</span>
        <div class="a-seg num" style="grid-template-columns:repeat(6,1fr)">
          ${[1, 2, 3, 4, 5, 6].map((s) => `<button data-setting="${s}" class="${a.setting === s ? 'on' : ''}">${s}</button>`).join('')}
        </div>
      </div>
      <dl>
        ${GAMES.pusher.state(info).map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join('')}
      </dl>
      <div class="note">G か Esc で閉じて、台に戻る</div>`;
    return true;
  }

  uPanel.addEventListener('click', async (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    b.blur();
    let res = null;
    if (b.dataset.force) res = await post('pusherAdmin:force', { mode: b.dataset.force === 'off' ? null : b.dataset.force });
    else if (b.dataset.setting) res = await post('pusherAdmin:setting', { setting: +b.dataset.setting });
    if (res && res.ok && res.info && window.PusherApp) window.PusherApp.applyInfo(res.info);
  });

  window.PusherAdminPanel = { render: renderPusherPanel };

  // =====================================================================
  // ブラウザで見るための見本（?preview&admin）
  // =====================================================================
  const Mock = {
    'admin:setting': (d) => { const m = A.machines.find((x) => x.id === d.id); return { ok: true, row: Object.assign({}, m, { setting: d.setting }) }; },
    'admin:reset': (d) => { const m = A.machines.find((x) => x.id === d.id); return { ok: true, row: Object.assign({}, m, { data: gameOf(m).empty() }) }; },
    'admin:remove': () => ({ ok: true }),
    'admin:refresh': () => ({ machines: A.machines, games: A.games, defaultSetting: 1, unpaid: A.unpaid }),
    'slotAdmin:force': (d) => { const i = Object.assign({}, last, { admin: Object.assign({}, last.admin, { force: d.mode }) }); return { ok: true, info: i }; },
    'slotAdmin:setting': (d) => { const i = Object.assign({}, last, { admin: Object.assign({}, last.admin, { setting: d.setting }) }); return { ok: true, info: i }; },
  };
  if (PREVIEW && Q.has('admin')) {
    window.addEventListener('load', () => open({
      games: [{ name: 'slot', label: 'スロット NEON SEVENS', settings: true, defaultSetting: 1 }, { name: 'pachi', label: 'パチンコ NOVA DROP', settings: true, defaultSetting: 1 }, { name: 'pusher', label: 'コインプッシャー', settings: true, defaultSetting: 1 }],
      defaultSetting: 1,
      unpaid: Q.has('unpaid') ? { count: 2, total: 12400000 } : null,
      select: Q.has('pachi') ? 8 : Q.has('pusher') ? 12 : null,
      machines: [
        { id: 8, game: 'pachi', label: 'パチンコ NOVA DROP', x: -1202.0, y: -1563.8, z: 4.6, h: 35, dist: 4.5, setting: 3, busy: true, seatName: '佐藤 花子', lamp: true,
          data: { total: 2210, kakuhen: 7, normal: 5, since: 64, history: [{ t: 'kakuhen', g: 31, r: 10 }, { t: 'kakuhen', g: 12, r: 4 }, { t: 'normal', g: 402, r: 4 }, { t: 'kakuhen', g: 88, r: 4 }, { t: 'normal', g: 251, r: 10 }, { t: 'kakuhen', g: 143, r: 4 }] },
          state: { mode: 'kakuhen', jitanLeft: 0, hold: 3, spin: { stage: 'none', hit: false }, jackpot: null } },
        { id: 12, game: 'pusher', label: 'コインプッシャー', x: -1203.1, y: -1564.6, z: 4.6, h: 35, dist: 4.6, setting: 2, busy: true, seatName: '鈴木 一郎', lamp: true,
          data: { total: 4210, paid: 4066, jackpot: 1, mid: 6, small: 31, since: 318, pool: 100, history: [{ t: 'mid', g: 402 }, { t: 'jackpot', g: 1180 }, { t: 'mid', g: 96 }, { t: 'mid', g: 733 }, { t: 'mid', g: 251 }] },
          state: { hold: 2, queue: 84, pool: 100, coins: 168, orbs: 1, need: 2, running: true, jp: true, tail: false, spin: null } },
        { id: 3, game: 'slot', label: 'スロット NEON SEVENS', x: -1201.4, y: -1563.2, z: 4.6, h: 35, dist: 4.2, setting: 4, busy: true, seatName: '山田 太郎', lamp: true,
          data: { total: 1834, big: 6, reg: 4, since: 142, history: [{ t: 'big', g: 88 }, { t: 'reg', g: 301 }, { t: 'big', g: 46 }, { t: 'big', g: 412 }, { t: 'reg', g: 157 }, { t: 'big', g: 233 }, { t: 'reg', g: 19 }, { t: 'big', g: 264 }] },
          state: { mode: 'normal', carried: 'big', bonusPay: 0, lamp: true } },
        { id: 4, game: 'slot', label: 'スロット NEON SEVENS', x: -1200.9, y: -1562.7, z: 4.6, h: 35, dist: 4.8, setting: 1, busy: false, lamp: false,
          data: { total: 922, big: 2, reg: 1, since: 377, history: [{ t: 'big', g: 301 }, { t: 'reg', g: 96 }, { t: 'big', g: 148 }] },
          state: { mode: 'normal', carried: null, bonusPay: 0, lamp: false } },
        { id: 5, game: 'slot', label: 'スロット NEON SEVENS', x: -1200.4, y: -1562.2, z: 4.6, h: 35, dist: 5.3, setting: 6, busy: false, lamp: false,
          data: { total: 2410, big: 11, reg: 9, since: 23, history: [{ t: 'reg', g: 61 }, { t: 'big', g: 12 }] },
          state: { mode: 'big', carried: null, bonusPay: 105, lamp: false } },
        { id: 1, game: 'slot', label: 'スロット NEON SEVENS', x: 154.2, y: -1040.8, z: 29.4, h: 160, dist: 1480, setting: 2, busy: false, lamp: false,
          data: { total: 0, big: 0, reg: 0, since: 0, history: [] }, state: { mode: 'normal', carried: null, bonusPay: 0, lamp: false } },
      ],
    }));
  }
})();
