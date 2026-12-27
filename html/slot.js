// ta-arcade のスロット「NEON SEVENS」の画面: クレジット・状態・操作の案内・音・データ表示
// リール・ボタン・数字はゲームの中（client/slot.lua）で動く
(() => {
  'use strict';
  const { $, fmt, partial, noise } = window.Hud;
  let price = 100000, bet = 3;
  const win = window.Hud.banner($('slWin'));

  const play = window.Hud.player({
    bet: () => { partial(990, 0.05, 0.05, 0, 'square'); partial(1320, 0.07, 0.05, 0.06, 'square'); },
    lever: () => { noise(420, 1.2, 0.06, 0.16); partial(110, 0.12, 0.16, 0, 'triangle'); partial(70, 0.14, 0.14); },
    stop: () => { noise(700, 1.4, 0.035, 0.18); partial(180, 0.05, 0.06, 0, 'square'); partial(90, 0.09, 0.16, 0, 'triangle'); },
    medal: () => { partial(1500, 0.06, 0.06, 0, 'triangle'); partial(3020, 0.05, 0.03); },
    replay: () => { partial(660, 0.12, 0.08, 0, 'triangle'); partial(880, 0.18, 0.08, 0.11, 'triangle'); },
    lamp: () => [523, 659, 784, 1047].forEach((f, i) => partial(f, 0.30, 0.11, i * 0.07, 'triangle')),
    bonus: () => [392, 523, 659, 784, 659, 784, 1047].forEach((f, i) => { partial(f, 0.24, 0.10, i * 0.13, 'square'); partial(f / 2, 0.24, 0.10, i * 0.13, 'triangle'); }),
    bonusEnd: () => [784, 659, 523].forEach((f, i) => partial(f, 0.22, 0.09, i * 0.13, 'triangle')),
    deny: () => partial(140, 0.16, 0.09, 0, 'sawtooth'),
  });

  const NAME = { big: 'ビッグボーナス', reg: 'レギュラーボーナス' };
  function mode(info) {
    if (NAME[info.mode]) return [`${info.mode === 'big' ? 'BIG' : 'REG'} あと ${Math.max(0, info.endPay - info.bonusPay)} 枚`, 'hot'];
    if (info.lamp) return ['ボーナス確定', 'hot'];
    if (info.replay) return ['リプレイ（次は無料）', ''];
    return ['通常', ''];
  }

  const S = window.Hud.game('slot', {
    panel: () => window.SlotAdminPanel,
    open(d) {
      price = d.price || price;
      bet = d.bet || bet;
      $('slPrice').textContent = `クレジット（1枚 ¥${fmt(price)}）`;
      $('slBet').textContent = `レバー（${bet}枚賭け）`;
      $('slWait').classList.remove('on');
      win.hide();
    },
    info(info) {
      $('slCredit').textContent = fmt(info.credit);
      $('slCash').textContent = '¥' + fmt(info.cash);
      const [text, cls] = mode(info);
      $('slMode').textContent = text;
      $('slMode').parentElement.classList.toggle('hot', cls === 'hot');
      $('slSince').textContent = fmt(info.data.since);
      $('slCount').textContent = `${fmt(info.data.big)} / ${fmt(info.data.reg)}`;
    },
    on: {
      sfx(d) {
        play(d.name, d.v);
        if (d.name === 'bonus') win.show(NAME[d.v] || '', 'hot', 3200);
        else if (d.name === 'bonusEnd') win.show(`ボーナス終了 <b>${fmt(d.v)}</b> 枚獲得`, '', 3200);
      },
      wait(d) { $('slWait').classList.toggle('on', !!d.on); },
    },
    data(d) {
      const x = d.data || {};
      const n = (x.big || 0) + (x.reg || 0);
      $('sldId').textContent = '#' + d.id;
      $('sldSince').textContent = fmt(x.since);
      $('sldTotal').textContent = fmt(x.total);
      $('sldBig').textContent = fmt(x.big);
      $('sldReg').textContent = fmt(x.reg);
      $('sldOdds').textContent = n ? '1/' + fmt(Math.round((x.total || 0) / n)) : '—';
      const list = Array.isArray(x.history) ? x.history : [];
      $('sldHist').innerHTML = list.length
        ? list.map((h) => `<li class="${h.t === 'big' ? 'top' : ''}"><span>${h.t === 'big' ? 'BIG' : 'REG'}</span><span>${fmt(h.g)} 回転</span></li>`).join('')
        : '<li><span>まだありません</span></li>';
    },
  });

  window.SlotApp = { applyInfo: (info) => { if (S.open) S.apply(info); } };

  // 見本（?preview&slot）。&slotadmin=big で管理パネル、&data でデータ表示、&bonus でボーナス中
  const Q = new URLSearchParams(location.search);
  if (window.Hud.PREVIEW && Q.has('slot')) {
    addEventListener('load', () => {
      const data = { total: 2841, big: 9, reg: 6, since: 214, history: [{ t: 'big', g: 312 }, { t: 'reg', g: 88 }, { t: 'big', g: 540 }, { t: 'big', g: 41 }, { t: 'reg', g: 197 }] };
      if (Q.has('data')) { S.on.data({ id: 7, data }); return; }
      if (!Q.has('nobg')) document.body.style.background = '#4a4e55';
      const bonus = Q.has('bonus');
      S.on.open({ price: 100000, bet: 3, scale: 1, info: { id: 7, credit: 32, mode: bonus ? 'big' : 'normal', bonusPay: 120, endPay: 300, lamp: false, replay: false, data, cash: 15230000, admin: Q.has('slotadmin') ? { setting: 3, force: Q.get('slotadmin') || null } : null } });
      if (Q.has('slotadmin')) S.on.panel({ on: true });
      if (bonus) win.show(NAME.big, 'hot', 1e6);
    });
  }
})();
