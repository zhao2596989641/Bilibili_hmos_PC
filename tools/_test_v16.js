// guard v16 逻辑单测：位置丢失自动续播
'use strict';

function makePosWatch() {
  return {
    pwLastGoodPos: 0, pwLastGoodAt: 0, pwLastSrc: '', pwLastPos: 0,
    pwSeekedAt: 0, pwLastInputAt: 0, pwFixCount: 0, pwLastFixAt: 0,
    fixes: [],
    tick(now, pos, paused, src, seekedAt, inputAt) {
      if (src !== this.pwLastSrc) {
        this.pwLastSrc = src;
        this.pwLastGoodPos = 0; this.pwLastGoodAt = 0;
        this.pwLastPos = 0; this.pwFixCount = 0; this.pwLastFixAt = 0;
        return 'newsrc';
      }
      if (!paused && pos > 5 && pos > this.pwLastPos - 0.5) {
        this.pwLastGoodPos = pos; this.pwLastGoodAt = now;
      }
      const dropped = (this.pwLastPos > 30) && (pos < 2);
      const hasGood = (this.pwLastGoodPos > 30) && (this.pwLastGoodAt > 0) &&
                      (now - this.pwLastGoodAt < 120000);
      if (dropped && hasGood) {
        const userSeeked = (now - (seekedAt || 0) < 3000);
        const userInput = (now - (inputAt || 0) < 3000);
        if (!userSeeked && !userInput &&
            this.pwFixCount < 3 && (now - this.pwLastFixAt) > 2000) {
          this.pwFixCount += 1; this.pwLastFixAt = now;
          this.fixes.push({ at: now, to: this.pwLastGoodPos });
          this.pwLastPos = pos;
          return 'fix';
        }
      }
      if (pos >= 0) this.pwLastPos = pos;
      return 'ok';
    }
  };
}

let fail = 0;
const check = (d, c) => { console.log(`${c ? 'PASS' : 'FAIL'}  ${d}`); if (!c) fail++; };

const SRC = 'player?aid=1';

// A1: 正常播放推进，不应触发
let g = makePosWatch();
let fired = false;
for (let t = 1000; t <= 60000; t += 1000) {
  if (g.tick(t, (t - 1000) / 1000 * 5, false, SRC, 0, 0) === 'fix') fired = true;
}
check('A1: 正常播放不误触发', !fired);

// A2: 位置从 551 掉到 0（22:28 现场）→ 应自动续播
g = makePosWatch();
g.tick(1000, 100, false, SRC, 0, 0);
for (let t = 2000; t <= 550000; t += 1000) g.tick(t, 100 + (t - 1000) / 1000, false, SRC, 0, 0);
const tDrop = 560000;
const r = g.tick(tDrop, 0, true, SRC, 0, 0);
check('A2: 位置掉到 0 → 触发续播', r === 'fix' && g.fixes.length === 1);
// 本构造下 pos 从 100 按 1/s 涨到 550s → 健康位置应为 549~649 区间
check('A2: 续播目标 = 掉之前的健康位置(>500)', g.fixes[0] && g.fixes[0].to > 500);

// A3: 用户主动拖回开头（3s 内有 seeked）→ 不救
g = makePosWatch();
for (let t = 1000; t <= 550000; t += 1000) g.tick(t, 100 + (t - 1000) / 1000, false, SRC, 0, 0);
let r3 = g.tick(560000, 0, false, SRC, 559000, 0);   // 1s 前刚 seeked
check('A3: 用户拖动回开头 → 不误救', r3 !== 'fix');

// A4: 换视频（src 变化）→ 不救
g = makePosWatch();
for (let t = 1000; t <= 550000; t += 1000) g.tick(t, 100 + (t - 1000) / 1000, false, SRC, 0, 0);
let r4 = g.tick(560000, 0, false, 'player?aid=2', 0, 0);
check('A4: 换视频归零 → 不误救', r4 === 'newsrc');

// A5: 每视频最多救 3 次
g = makePosWatch();
let n = 0;
for (let t = 1000; t <= 1000000; t += 1000) {
  let pos = (t % 50000 < 40000) ? 200 + t / 1000 : 0;
  if (g.tick(t, pos, false, SRC, 0, 0) === 'fix') n++;
  if (n >= 5) break;
}
check('A5: 每视频上限 3 次', n <= 3);

// A6: 位置小抖动（100 → 95）不应触发
g = makePosWatch();
for (let t = 1000; t <= 100000; t += 1000) g.tick(t, 100 + (t - 1000) / 1000, false, SRC, 0, 0);
let r6 = g.tick(110000, 95, false, SRC, 0, 0);
check('A6: 小回退不误救', r6 !== 'fix');

console.log(fail === 0 ? '\n=== 全部通过 ===' : `\n=== ${fail} 项失败 ===`);
process.exit(fail === 0 ? 0 : 1);
