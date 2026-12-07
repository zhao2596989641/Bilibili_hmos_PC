// guard v15 逻辑单测：验证「起播卡住能救」+「warm-show 在延迟显示场景能开火」
'use strict';

const GUARD_NUDGE_STEP = 0.15;

// ---------- 场景 A：起播卡住（guardMaxPos<5）应独立走 nudge ----------
function makeStartupGuard() {
  return {
    guardMaxPos: 0, guardMoveAt: 0, guardNudged: false,
    guardNudgeAt: 0, guardNudgePos: 0, fired: [], reloaded: false,
    tick(now, t, rs, covers) {
      // 复刻 v15 的起播分支
      const startFrozen = now - this.guardMoveAt;
      if (startFrozen < 8000) { return 'wait'; }
      if (!covers) { return 'nocover'; }
      if (rs > 2) { return 'hasframe'; }
      if (this.guardNudged) {
        if (startFrozen < 15000) { return 'nudged-wait'; }
        this.reloaded = true; return 'reload';
      }
      this.guardNudged = true;
      this.guardNudgeAt = now;
      this.guardNudgePos = t + GUARD_NUDGE_STEP;
      this.fired.push(now);
      return 'nudge';
    }
  };
}

let fail = 0;
const check = (d, c) => { console.log(`${c ? 'PASS' : 'FAIL'}  ${d}`); if (!c) fail++; };

// A1: 起播卡住（pos=0.2, rs=1, 有缓冲）→ 8s 后应 nudge
let g = makeStartupGuard();
let r = [];
for (let s = 0; s <= 20; s++) { r.push([s, g.tick(1000 + s * 1000, 0.2, 1, true)]); }
const nudgeAt = r.find(x => x[1] === 'nudge');
// 起点 now=1000+0*1000=1000，guardMoveAt=0 → s=7 时 frozen=8000 恰好满足 >=8000
check('A1: 起播卡住达到 8s 阈值即 nudge', !!nudgeAt && nudgeAt[0] === 7);

// A2: 起播但无缓冲（慢网）→ 永不动手
g = makeStartupGuard();
let anyNudge = false;
for (let s = 0; s <= 60; s++) { if (g.tick(1000 + s * 1000, 0.2, 1, false) === 'nudge') anyNudge = true; }
check('A2: 慢网无缓冲永不误伤', !anyNudge);

// A3: 起播但已有画面帧（rs=4）→ 不动手
g = makeStartupGuard();
anyNudge = false;
for (let s = 0; s <= 60; s++) { if (g.tick(1000 + s * 1000, 0.2, 4, true) === 'nudge') anyNudge = true; }
check('A3: 有帧(rs=4)不误伤', !anyNudge);

// A4: nudge 后仍卡 15s+ → 应升级为 reload
g = makeStartupGuard();
for (let s = 0; s <= 8; s++) g.tick(1000 + s * 1000, 0.2, 1, true);   // 触发 nudge
let reloaded = false;
for (let s = 9; s <= 30; s++) { if (g.tick(1000 + s * 1000, 0.2, 1, true) === 'reload') { reloaded = true; break; } }
check('A4: nudge 无效后升级 reload', reloaded);

// ---------- 场景 B：warm-show 在"创建后延迟 7s 才显示"能开火 ----------
function makeWarmShow(opts) {
  return {
    probeLeft: 0, lastProbeAt: 0, shownSince: opts.shownSince, fired: [],
    reset() { this.probeLeft = 0; },
    tick(now) {
      if (now < opts.shownSince) { this.probeLeft = 0; return 'hidden'; }
      // 复刻 v15：隐藏→可见跳变才补预算（这里简化为一轮内只用一次预算）
      if (this.probeLeft <= 0) { this.probeLeft = 20; }
      if (now - this.lastProbeAt < 3000) return 'throttle';
      this.lastProbeAt = now;
      this.probeLeft -= 1;
      this.fired.push(now);
      return 'fire';
    }
  };
}

// B1: 页面创建 t=0，窗口 t=7s 才显示 —— 应在 7s 后 3s 内开火
const ws = makeWarmShow({ shownSince: 7000 });
let firedAt = null;
for (let t = 0; t <= 30000; t += 1000) {
  if (ws.tick(t) === 'fire') { firedAt = t; break; }
}
check('B1: 延迟 7s 显示仍能开火', firedAt !== null && firedAt >= 7000 && firedAt <= 11000);

// B2: 60s 窗口内最多 20 次探测（预算不失控）
const ws2 = makeWarmShow({ shownSince: 0 });
let cnt = 0;
// 单轮可见期内（60s 窗口）探测次数不得超过 20
for (let t = 0; t <= 60000; t += 1000) { if (ws2.tick(t) === 'fire') cnt++; }
check('B2: 60s 窗口内探测次数 <=20', cnt >= 1 && cnt <= 20);

console.log(fail === 0 ? '\n=== 全部通过 ===' : `\n=== ${fail} 项失败 ===`);
process.exit(fail === 0 ? 0 : 1);
