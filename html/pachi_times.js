// ta-arcade のパチンコ「NOVA DROP」: 1 回の変動の時刻表（変動が始まってからのミリ秒）
// 音を出す画面（pachi.js）と台の液晶（pachi_lcd.js）が同じ時刻で動くように、ここに 1 つだけ置く
window.PachiTimes = (sp) => {
  'use strict';
  const D = sp.duration;
  const reach = sp.stage === 'reach' || sp.stage === 'sp' || sp.stage === 'full';
  const t1 = Math.min(900, D * 0.3);                                             // 左が止まる
  const t2 = sp.stage === 'full' ? t1 : Math.min(1500, D * 0.5);                 // 右が止まる（全回転は 3 つそろって動き出す）
  const t3 = reach ? D - (sp.hit ? 4000 : 500) : Math.min(2300, D - 200);        // 中が止まる
  return {
    reach, t1, t2, t3,
    yokoku: sp.yokoku ? 260 : null,                       // 予告
    call: reach ? t2 + 320 : null,                        // 「リーチ」「全回転」
    sp: sp.stage === 'sp' ? t2 + 2600 : null,             // スーパーリーチに発展
    win: sp.hit ? t3 + 280 : null,                        // 「大当たり」
  };
};
