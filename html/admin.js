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
    copy: '<rect width="14" height="14" x="8" y="8" rx="2"/><path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/>',
    minus: '<path d="M5 12h14"/>',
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
    crane: {
      summary: (d) => `取れた ${fmt(d.won)} / ${fmt(d.total)} 回 · ${prizeCount(d) ? `残り ${fmt(prizeCount(d))} 個` : '箱は空'}`,
      nums: (d) => [['現在', d.since], ['取れた数', d.won], ['遊んだ回数', d.total], ['残り', prizeCount(d)]],
      graph: { cap: '取れるまでの回数', hot: () => true, hotLabel: '取れた', min: 10 },
      rate: (d) => `取れた割合 <span class="a-num">${d.total > 0 ? (d.won / d.total * 100).toFixed(1) + '%' : '—'}</span>（${fmt(d.won)} / ${fmt(d.total)} 回）　1 回 <span class="a-num">${fmt(d.price)}</span> 円`,
      state: (st) => [
        ['状態', CRANE_PHASE[st.phase] ? dot(true, CRANE_PHASE[st.phase]) : '待機中'],
        ['1 回の料金', `${fmt(st.price)} 円`],
        ['残りのカプセル', `${fmt(list(st.prizes).reduce((n, p) => n + p.qty, 0))} 個`],
      ],
      note: (s) => `アームの握る強さ。6 がいちばん強い。満杯の箱が空になるまでまっすぐ狙い続けたときに取れる割合は、今の設定${s}で平均およそ ${CRANE_RATE[s - 1]}%。遊んでいる人には見えない。変えるとすぐ次の 1 回から効く`,
      section: (m) => prizeHtml(m),
      empty: () => ({ total: 0, won: 0, since: 0, history: [] }),
    },
  };
  const CRANE_PHASE = { paying: '支払い中', move: '狙いを決めている', play: 'アームが動いている' };
  const CRANE_RATE = [15, 24, 34, 43, 55, 77]; // tests/crane-rate.lua の drain で測った値（54 個を取り切るまでの平均）
  const prizeCount = (d) => (d.stock ? d.stock.count : 0);
  const gameOf = (m) => GAMES[m.game] || GAMES.slot;

  // =====================================================================
  // 管理画面
  // =====================================================================
  const A = { open: false, machines: [], games: [], sel: null, view: 'detail', placeGame: null, placeSetting: 1, confirm: null, defaultSetting: 1, bonusEnd: { big: 252, reg: 96 }, drafts: {}, items: null, pick: null, copy: false };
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
    root.addEventListener('input', onInput);
    root.addEventListener('change', (e) => { // 打ち終わったら桁を区切って見せる
      const el = e.target, v = el.dataset && el.dataset.f && el.dataset.f !== 'q' ? num(el.value) : null;
      if (v !== null) el.value = fmt(v);
    });
    root.addEventListener('error', (e) => { if (e.target.tagName === 'IMG') e.target.classList.add('none'); }, true); // 絵の無いアイテム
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
      <span class="m">${A.drafts[m.id] && A.drafts[m.id].dirty ? '<span class="busy">未保存</span>' : ''}<span class="a-num">${fmt(m.dist)} m</span><span class="a-num">${gameOf(m).summary(d)}</span>${m.busy ? '<span class="busy">打っている人あり</span>' : ''}</span>
    </button>`;
  }

  function graphHtml(d, G) {
    const hist = (d.history || []).slice(0, 8).reverse(); // 古い順に左から
    const items = hist.map((h) => ({ cls: (typeof G.hot === 'function' ? G.hot(h) : h.t === G.hot) ? 'big' : 'reg', g: h.g }));
    items.push({ cls: 'now', g: d.since || 0 });
    const max = Math.max(G.min || 200, ...items.map((i) => i.g));
    const bars = items.map((i) => `<div class="bar ${i.cls}"><i style="height:${Math.max(2, Math.round(i.g / max * 100))}%"></i><em>${fmt(i.g)}</em></div>`).join('');
    return `<div class="a-graph">
      <div class="cap"><span>${G.cap}</span><span class="a-num">${hist.length ? '古い順' : 'まだありません'}</span></div>
      <div class="bars">${bars}</div>
      <div class="legend"><span><i style="background:var(--a-mark)"></i>${G.hotLabel}</span>${G.coldLabel ? `<span><i style="background:#4a4a50"></i>${G.coldLabel}</span>` : ''}<span><i style="box-shadow:inset 0 0 0 1px var(--a-muted)"></i>現在</span></div>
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
        <div class="note">${typeof G.note === 'function' ? G.note(m.setting) : G.note}</div>
      </section>` : ''}
${G.section ? G.section(m) : ''}

      <section class="a-section">
        <h3>台の中</h3>
        <div class="a-state">
          ${G.state(st).map(([k, v]) => `<div><span>${k}</span><b>${v}</b></div>`).join('')}
        </div>
      </section>

      <div class="a-actions">
        <button class="a-btn" data-act="teleport">${icon('pin')}この台へ移動</button>
        <button class="a-btn quiet" data-act="reset">${icon('reset')}${confirmReset ? 'もう一度押すと消す' : 'データを消す'}</button>
        ${m.game === 'crane' ? `<button class="a-btn quiet" data-act="restack">${icon('refresh')}カプセルを積み直す</button>` : ''}
        <span class="a-spacer"></span>
        <button class="a-btn danger${confirmRemove ? ' confirm' : ''}" data-act="remove">${icon('trash')}${confirmRemove ? 'もう一度押すと撤去' : '撤去する'}</button>
      </div>`;
  }

  // =====================================================================
  // クレーンゲームの料金と景品。書きかけは台ごとに A.drafts に持ち、「保存する」で初めて送る
  // （画面は操作のたびに作り直すので、入力欄の中身を頼りにしない）
  // =====================================================================
  const LIMIT = { price: [0, 9999999], count: [1, 10000], amount: [1, 1000000000], qty: [0, 54] };
  const list = (v) => (Array.isArray(v) ? v : []); // Lua の空の表は {} で届くことがある
  // 全角の数字や桁区切りも受け付ける。読めなければ null
  function num(v) {
    const s = String(v ?? '').normalize('NFKC').replace(/[,\s円¥]/g, '');
    return /^\d{1,12}$/.test(s) ? +s : null;
  }
  const okNum = (f, v) => v !== null && v >= LIMIT[f][0] && v <= LIMIT[f][1];

  // was = 書きかけを作ったときの残りの数。編集している間に取られた分が戻らないよう、サーバーは was からの増減だけを使う
  function draftOf(m) {
    const d = A.drafts[m.id];
    if (d && d.dirty) return d;
    const st = m.state || {};
    return (A.drafts[m.id] = { dirty: false, price: st.price || 0, prizes: list(st.prizes).map((p) => Object.assign({}, p, { was: p.qty })) });
  }
  const usedOf = (d) => d.prizes.reduce((n, p) => n + (p.qty || 0), 0);
  const anyDirty = () => A.machines.some((m) => A.drafts[m.id] && A.drafts[m.id].dirty);

  // 保存できない理由（無ければ空）
  function draftError(d, max) {
    if (!okNum('price', d.price)) return `料金は 0〜${fmt(LIMIT.price[1])} 円で入れてください`;
    for (const p of d.prizes) {
      if (p.kind === 'item' && p.missing) return `「${p.name}」は今のサーバーにありません。変えるか削除してください`;
      if (p.kind === 'item' && !okNum('count', p.count)) return `「${p.label || p.name}」の個数は 1〜${fmt(LIMIT.count[1])} で入れてください`;
      if (p.kind === 'cash' && !okNum('amount', p.amount)) return `現金は 1〜${fmt(LIMIT.amount[1])} 円で入れてください`;
      if (!okNum('qty', p.qty)) return `カプセルの数は 0〜${max} で入れてください`;
    }
    const over = usedOf(d) - max;
    return over > 0 ? `カプセルが ${over} 個多すぎます（この台は ${max} 個）` : '';
  }

  const itemImg = (name) => `<img src="nui://ox_inventory/web/images/${encodeURIComponent(name)}.png" alt="">`;
  const field = (f, i, v, w) => `<input class="a-in" data-f="${f}" data-i="${i}" value="${v === null || v === undefined ? '' : fmt(v)}" inputmode="numeric" autocomplete="off" maxlength="14" style="width:${w}px" aria-label="${{ price: '料金', count: '個数', amount: '金額', qty: 'カプセルの数' }[f]}">`;

  function prizeRow(p, i) {
    const cash = p.kind === 'cash';
    return `<div class="a-prize">
      <span class="pic">${cash ? '¥' : itemImg(p.name)}</span>
      ${cash ? '<span class="nm">現金</span>' : `<button class="nm" data-act="pickItem" data-i="${i}" title="ほかのアイテムに変える"><span>${esc(p.label || p.name)}</span><small>${p.missing ? '<b>見つかりません</b> ' : ''}${esc(p.name)}</small></button>`}
      <span class="val">${cash ? field('amount', i, p.amount, 128) + '円' : field('count', i, p.count, 76) + '個'}</span>
      <span class="qty"><button class="a-btn quiet" data-act="qty" data-i="${i}" data-v="-1" title="カプセルを減らす">${icon('minus')}</button>${field('qty', i, p.qty, 48)}<button class="a-btn quiet" data-act="qty" data-i="${i}" data-v="1" title="カプセルを増やす">${icon('plus')}</button></span>
      <button class="a-btn danger" data-act="delPrize" data-i="${i}" title="この景品を削除">${icon('trash')}</button>
    </div>`;
  }

  function foundItems() {
    const q = (A.pick.q || '').normalize('NFKC').trim().toLowerCase();
    const all = A.items || [];
    return (q ? all.filter((x) => x.name.toLowerCase().includes(q) || String(x.label).normalize('NFKC').toLowerCase().includes(q)) : all).slice(0, 60);
  }
  function foundHtml() {
    if (!A.items) return `<div class="a-empty">${esc(A.pick.error || 'アイテムの一覧を読んでいます')}</div>`;
    const hit = foundItems();
    return hit.map((x) => `<button data-act="useItem" data-v="${esc(x.name)}">${itemImg(x.name)}<span>${esc(x.label)}<small>${esc(x.name)}</small></span></button>`).join('') || '<div class="a-empty">見つかりません</div>';
  }

  // 数字を打つたびに変わる所（残りの数・保存ボタン）。入力中の欄を作り直さないように分けておく
  function footHtml(m, d) {
    const max = m.state.count, used = usedOf(d), err = draftError(d, max);
    return `<div class="sum"><i style="width:${Math.min(100, used / max * 100)}%"></i></div>
      <div class="a-foot">
        <span class="${err ? 'err' : ''}">${err || (used ? `箱に入るカプセル <b class="a-num">${used}</b> / ${max} 個` : 'カプセルが 0 個なので、箱は空になります（遊べません）')}</span>
        <span class="a-spacer"></span>
        ${d.dirty ? '<button class="a-btn quiet" data-act="undoPrizes">元に戻す</button>' : ''}
        <button class="a-btn primary" data-act="savePrizes"${d.dirty && !err ? '' : ' disabled'}>${d.dirty ? '保存する' : '保存済み'}</button>
      </div>`;
  }

  function prizeHtml(m) {
    const d = draftOf(m), st = m.state || {};
    const others = A.machines.filter((x) => x.game === 'crane' && x.id !== m.id);
    const full = d.prizes.length >= (st.maxRows || 20) || usedOf(d) >= st.count;
    return `
      <section class="a-section" data-part="prizes">
        <h3>料金と景品</h3>
        <div class="a-price"><span>1 回の料金</span>${field('price', '', d.price, 128)}円</div>
        <div class="a-prizes">
          ${d.prizes.length ? `<div class="a-prize head"><span></span><span>景品</span><span>1 個の中身</span><span>残りのカプセル</span><span></span></div>${d.prizes.map(prizeRow).join('')}` : '<div class="a-empty">景品が無いので、箱は空です。下のボタンから追加すると、その数だけカプセルが入ります</div>'}
        </div>
        <div class="a-tools">
          <button class="a-btn" data-act="pickItem"${full ? ' disabled' : ''}>${icon('plus')}アイテムを追加</button>
          <button class="a-btn" data-act="addCash"${full ? ' disabled' : ''}>${icon('plus')}現金を追加</button>
          <span class="a-spacer"></span>
          ${others.length ? `<button class="a-btn quiet" data-act="copyOpen">${icon('copy')}ほかの台からコピー</button>` : ''}
          ${d.prizes.length ? '<button class="a-btn quiet" data-act="clearPrizes">景品をすべて外す</button>' : ''}
        </div>
        ${A.pick ? `<div class="a-pick"><div class="top"><input class="a-in" data-f="q" value="${esc(A.pick.q || '')}" placeholder="アイテムの名前で探す" autocomplete="off" maxlength="60" aria-label="アイテムを探す"><button class="a-btn quiet" data-act="pickClose">やめる</button></div><div class="res" data-part="found">${foundHtml()}</div></div>` : ''}
        ${A.copy ? `<div class="a-pick"><div class="top"><span>景品をコピーする台（料金は変わりません）</span><button class="a-btn quiet" data-act="copyClose">やめる</button></div><div class="res">${others.map((x) => `<button data-act="copyFrom" data-v="${x.id}"><span>#${x.id}　${list(x.state && x.state.prizes).map((p) => esc(p.kind === 'cash' ? `現金 ${fmt(p.amount)}円` : `${p.label || p.name} ×${fmt(p.count)}`)).join('、') || '景品なし'}<small>${fmt(x.dist)} m</small></span></button>`).join('')}</div></div>` : ''}
        <div data-part="foot">${footHtml(m, d)}</div>
      </section>`;
  }

  function touch(d) { // 必ず変えた下書きそのものに印を付ける（取り直すと作り直され、変更が消える）
    d.dirty = true;
    A.confirm = null;
  }

  function onInput(e) {
    const el = e.target, f = el.dataset && el.dataset.f, m = selected();
    if (!f || !m || !m.state) return;
    if (f === 'q') {
      if (A.pick) { A.pick.q = el.value; part('found').innerHTML = foundHtml(); }
      return;
    }
    const d = draftOf(m), v = num(el.value);
    if (f === 'price') d.price = v;
    else if (d.prizes[+el.dataset.i]) d.prizes[+el.dataset.i][f] = v;
    d.dirty = true;
    el.classList.toggle('bad', !okNum(f, v));
    part('foot').innerHTML = footHtml(m, d);
  }

  async function openPick(row) {
    A.copy = false;
    A.pick = { row, q: '' };
    render();
    focusField('q');
    if (A.items) return;
    const res = await post('admin:craneItems');
    if (res && res.ok) A.items = list(res.items);
    else if (A.pick) A.pick.error = (res && res.reason) || 'アイテムの一覧を読めませんでした';
    if (A.pick && part('found')) part('found').innerHTML = foundHtml();
  }
  function focusField(f, i) {
    const el = root.querySelector(`[data-f="${f}"]${i === undefined ? '' : `[data-i="${i}"]`}`);
    if (el) { el.focus(); el.select(); }
  }

  // 景品の欄のボタン。ここで扱ったら true
  function onPrizeAct(act, btn, m) {
    if (!m || m.game !== 'crane') return false;
    const d = draftOf(m), i = +btn.dataset.i;
    const free = () => Math.max(0, Math.min(3, m.state.count - usedOf(d))); // 足した景品は、まずカプセル 3 個ぶん
    switch (act) {
      case 'pickItem': openPick(btn.dataset.i === undefined ? null : i); return true;
      case 'pickClose': A.pick = null; render(); return true;
      case 'copyOpen': A.pick = null; A.copy = !A.copy; render(); return true;
      case 'copyClose': A.copy = false; render(); return true;
      case 'useItem': {
        const x = (A.items || []).find((v) => v.name === btn.dataset.v);
        if (!x || !A.pick) return true;
        let at = A.pick.row;
        if (at !== null && d.prizes[at]) Object.assign(d.prizes[at], { name: x.name, label: x.label, missing: false });
        else at = d.prizes.push({ kind: 'item', name: x.name, label: x.label, count: 1, qty: free() }) - 1;
        A.pick = null;
        touch(d); render(); focusField('count', at);
        return true;
      }
      case 'addCash': d.prizes.push({ kind: 'cash', amount: 100000, qty: free() }); touch(d); render(); focusField('amount', d.prizes.length - 1); return true;
      case 'qty': {
        const p = d.prizes[i];
        if (!p) return true;
        const add = +btn.dataset.v;
        if (add > 0 && usedOf(d) >= m.state.count) { toast(`カプセルは ${m.state.count} 個までです`); return true; }
        p.qty = Math.max(0, (p.qty || 0) + add);
        touch(d); render();
        return true;
      }
      case 'delPrize': d.prizes.splice(i, 1); A.pick = null; touch(d); render(); return true;
      case 'clearPrizes': d.prizes = []; A.pick = null; touch(d); render(); return true;
      case 'undoPrizes': delete A.drafts[m.id]; A.pick = null; A.copy = false; render(); return true;
      case 'copyFrom': {
        const from = A.machines.find((x) => x.id === +btn.dataset.v);
        if (from) d.prizes = list(from.state && from.state.prizes).map((p) => Object.assign({}, p, { id: undefined, was: undefined }));
        A.copy = false;
        touch(d); render(); toast(`#${from ? from.id : ''} の景品を写しました。「保存する」で決まります`);
        return true;
      }
      case 'savePrizes': savePrizes(m, d); return true;
      case 'restack': restack(m); return true;
    }
    return false;
  }

  let saving = false;
  async function savePrizes(m, d) {
    if (saving || draftError(d, m.state.count)) return;
    saving = true;
    const sent = JSON.stringify([d.price, d.prizes]), rows = d.prizes.map((p) => ({ p, qty: p.qty }));
    const res = await post('admin:cranePrizes', { id: m.id, price: d.price, prizes: d.prizes.map((p) => (p.kind === 'cash' ? { id: p.id, was: p.was, kind: 'cash', amount: p.amount, qty: p.qty } : { id: p.id, was: p.was, kind: 'item', name: p.name, count: p.count, qty: p.qty })) });
    saving = false;
    if (res && res.ok) {
      if (A.drafts[m.id] === d) {
        if (JSON.stringify([d.price, d.prizes]) === sent) delete A.drafts[m.id]; // 保存された行（番号・残りの数）から作り直す
        else { // 待つ間に直していたら書きかけを残し、行の番号と残りの数だけ合わせる
          const saved = list(res.row && res.row.state && res.row.state.prizes);
          rows.forEach(({ p, qty }, k) => {
            const now = saved[k];
            if (!now) return;
            if (p.qty !== null) p.qty = Math.max(0, p.qty + now.qty - qty);
            p.id = now.id;
            p.was = now.qty;
          });
        }
      }
      replaceRow(res.row);
      render();
      toast(`#${m.id} の料金と景品を保存しました`);
    } else toast((res && res.reason) || '保存できませんでした');
  }
  async function restack(m) {
    const res = await post('admin:craneRestack', { id: m.id });
    if (res && res.ok) { replaceRow(res.row); render(); toast(`#${m.id} のカプセルを積み直しました`); } else toast((res && res.reason) || '積み直せませんでした');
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
    // 入力している途中で作り直しても、カーソルの場所を残す
    const cur = document.activeElement, main = part('main');
    const keep = cur && main.contains(cur) && cur.dataset.f ? { f: cur.dataset.f, i: cur.dataset.i, at: cur.selectionStart } : null;
    main.innerHTML = A.view === 'place' ? placeHtml() : detailHtml(selected());
    const back = keep && main.querySelector(`[data-f="${keep.f}"][data-i="${keep.i}"]`);
    if (back) { back.focus(); back.setSelectionRange(keep.at, keep.at); }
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
    if (onPrizeAct(act, btn, m)) return;
    switch (act) {
      case 'close': return close();
      case 'refresh': {
        const res = await post('admin:refresh');
        if (res && res.machines) { load(res, false); toast('読み込み直しました'); }
        return;
      }
      case 'select': A.sel = +btn.dataset.id; A.view = 'detail'; A.confirm = null; A.pick = null; A.copy = false; part('main').scrollTop = 0; return render();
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
    if (reset) { A.view = 'detail'; A.confirm = null; A.pick = null; A.copy = false; A.items = null; }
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
    if (anyDirty() && A.confirm !== 'close') {
      armConfirm('close');
      toast('保存していない景品の変更があります。もう一度閉じると捨てます');
      return;
    }
    A.confirm = null;
    A.drafts = {};
    A.open = false;
    if (root) root.classList.add('hidden');
    post('admin:close');
  }

  window.addEventListener('keydown', (e) => {
    if (!A.open) return;
    if (e.key === 'Escape') {
      e.preventDefault();
      if (A.pick || A.copy) { A.pick = null; A.copy = false; render(); } else close();
    } else if (e.key === 'Enter' && e.target.dataset && e.target.dataset.f) {
      e.preventDefault();
      if (e.target.dataset.f !== 'q') { e.target.blur(); return; }
      const first = !e.isComposing && part('found') && part('found').querySelector('button'); // 変換を決める Enter では選ばない
      if (first) first.click();
    }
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

  // ---- クレーンゲーム（crane.js が台の情報を渡す） ----
  const cPanel = $('craneAdmin');

  function renderCranePanel(info) {
    if (!info || !info.admin) { cPanel.classList.add('hidden'); return false; }
    const a = info.admin, d = info.data || {};
    cPanel.classList.remove('hidden');
    cPanel.innerHTML = `
      <div class="h"><b>管理</b><span class="a-num">台 #${info.id}</span></div>
      <div class="grp">
        <span>設定（アームの強さ）</span>
        <div class="a-seg num" style="grid-template-columns:repeat(6,1fr)">
          ${[1, 2, 3, 4, 5, 6].map((s) => `<button data-setting="${s}" class="${a.setting === s ? 'on' : ''}">${s}</button>`).join('')}
        </div>
        <div class="note">まっすぐ狙い続けて取れる割合は平均およそ ${CRANE_RATE[a.setting - 1]}%</div>
      </div>
      <div class="grp">
        <button class="a-btn" data-restack="1">${icon('refresh')}カプセルを積み直す</button>
      </div>
      <dl>
        <dt>取れた数</dt><dd>${fmt(d.won)} / ${fmt(d.total)} 回</dd>
        <dt>残りのカプセル</dt><dd>${fmt(prizeCount(d))} 個</dd>
      </dl>
      <div class="note">料金と景品は /arcadeadmin で変えられる。G か Esc で閉じて、台に戻る</div>`;
    return true;
  }

  cPanel.addEventListener('click', async (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    b.blur();
    const res = b.dataset.restack ? await post('craneAdmin:force', {}) : await post('craneAdmin:setting', { setting: +b.dataset.setting });
    if (res && res.ok && res.info && window.CraneApp) window.CraneApp.applyInfo(res.info);
    else if (res && res.reason) cPanel.querySelector('.note').textContent = res.reason;
  });

  window.CraneAdminPanel = { render: renderCranePanel };

  // =====================================================================
  // ブラウザで見るための見本（?preview&admin）
  // =====================================================================
  const Mock = {
    'admin:setting': (d) => { const m = A.machines.find((x) => x.id === d.id); return { ok: true, row: Object.assign({}, m, { setting: d.setting }) }; },
    'admin:reset': (d) => { const m = A.machines.find((x) => x.id === d.id); return { ok: true, row: Object.assign({}, m, { data: gameOf(m).empty() }) }; },
    'admin:remove': () => ({ ok: true }),
    'admin:craneItems': () => ({ ok: true, items: [['bandage', '包帯'], ['burger', 'ハンバーガー'], ['lockpick', 'ロックピック'], ['phone', 'スマートフォン'], ['repairkit', '修理キット'], ['water', '水']].map(([name, label]) => ({ name, label })) }),
    'admin:cranePrizes': (d) => {
      const m = A.machines.find((x) => x.id === d.id);
      const prizes = d.prizes.map((p, i) => Object.assign({ label: ((A.items || []).concat(m.state.prizes).find((x) => x.name === p.name) || {}).label }, p, { id: p.id || 100 + i, was: undefined }));
      const count = prizes.reduce((n, p) => n + p.qty, 0);
      return { ok: true, row: Object.assign({}, m, { state: Object.assign({}, m.state, { price: d.price, prizes }), data: Object.assign({}, m.data, { price: d.price, stock: { list: [], count, max: m.state.count } }) }) };
    },
    'admin:craneRestack': (d) => { const m = A.machines.find((x) => x.id === d.id); return m.busy ? { ok: false, reason: '遊んでいる途中なので、終わってから積み直してください' } : { ok: true, row: m }; },
    'admin:refresh': () => ({ machines: A.machines, games: A.games, defaultSetting: 1, unpaid: A.unpaid }),
    'slotAdmin:force': (d) => { const i = Object.assign({}, last, { admin: Object.assign({}, last.admin, { force: d.mode }) }); return { ok: true, info: i }; },
    'slotAdmin:setting': (d) => { const i = Object.assign({}, last, { admin: Object.assign({}, last.admin, { setting: d.setting }) }); return { ok: true, info: i }; },
  };
  if (PREVIEW && Q.has('admin')) {
    window.addEventListener('load', () => open({
      games: [{ name: 'slot', label: 'スロット NEON SEVENS', settings: true, defaultSetting: 1 }, { name: 'pachi', label: 'パチンコ NOVA DROP', settings: true, defaultSetting: 1 }, { name: 'pusher', label: 'コインプッシャー', settings: true, defaultSetting: 1 }, { name: 'crane', label: 'クレーンゲーム NEON CLAW', settings: true, defaultSetting: 3 }],
      defaultSetting: 1,
      unpaid: Q.has('unpaid') ? { count: 2, total: 12400000 } : null,
      select: Q.has('pachi') ? 8 : Q.has('pusher') ? 12 : Q.has('crane') ? 21 : null,
      machines: [
        { id: 21, game: 'crane', label: 'クレーンゲーム NEON CLAW', x: -1204.0, y: -1565.3, z: 4.6, h: 35, dist: 5.6, setting: 3, busy: false, lamp: false,
          data: { total: 128, won: 41, since: 3, price: 100000, history: [{ k: 'item', t: 'ハンバーガー ×5', g: 4 }, { k: 'item', t: 'ハンバーガー ×5', g: 7 }, { k: 'cash', t: '現金 1,000,000円', g: 2 }, { k: 'item', t: '修理キット ×3', g: 5 }], stock: { list: [], count: 16, max: 54 } },
          state: { phase: 'idle', price: 100000, count: 54, maxRows: 20, prizes: [{ id: 1, kind: 'cash', amount: 1000000, qty: 2 }, { id: 2, kind: 'item', name: 'repairkit', label: '修理キット', count: 3, qty: 6 }, { id: 3, kind: 'item', name: 'burger', label: 'ハンバーガー', count: 5, qty: 8 }] } },
        { id: 22, game: 'crane', label: 'クレーンゲーム NEON CLAW', x: -1204.7, y: -1566.0, z: 4.6, h: 35, dist: 6.4, setting: 1, busy: true, seatName: '高橋 次郎', lamp: false,
          data: { total: 0, won: 0, since: 0, price: 50000, history: [], stock: { list: [], count: 0, max: 54 } },
          state: { phase: 'move', price: 50000, count: 54, maxRows: 20, prizes: {} } },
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
