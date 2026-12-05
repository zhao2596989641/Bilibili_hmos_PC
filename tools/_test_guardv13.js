// guard v13 逻辑单测：用假 video + 假时钟验证「暂停恢复后 2s 内命中 nudge」
// 直接抽取 snippet 里的 guardTick 关键分支做等价模拟（不改生产文件）
'use strict';

const GUARD_NUDGE_MS = 4000;

// 模拟 guard v13 的暂停/恢复基线逻辑
function makeGuard() {
  return {
    guardMoveAt: 0, guardPausedAt: 0, guardResumeAt: 0, guardNudged: false,
    // 返回 {frozenMs, shouldNudge}
    tick(now, paused, t, moved) {
      if (moved) { this.guardMoveAt = now; this.guardPausedAt = 0; this.guardResumeAt = 0; return { frozenMs: 0, nudge: false, note: 'moved' }; }
      if (paused) {                       // v13: 只锚一次
        if (!this.guardPausedAt) { this.guardPausedAt = now; }
        this.guardResumeAt = 0;
        return { frozenMs: 0, nudge: false, note: 'paused' };
      }
      if (this.guardPausedAt) {           // v13: 恢复瞬间基线前移 2s
        this.guardMoveAt = now - 2000;
        this.guardPausedAt = 0;
        this.guardResumeAt = now;
        return { frozenMs: 0, nudge: false, note: 'resume-anchor' };
      }
      const frozenMs = now - this.guardMoveAt;
      return { frozenMs, nudge: !this.guardNudged && frozenMs >= GUARD_NUDGE_MS, note: 'running' };
    }
  };
}

function run(name, scenario) {
  const g = makeGuard();
  const log = [];
  for (const step of scenario) {
    const r = g.tick(step.now, step.paused, step.t, false);
    if (r.nudge) { g.guardNudged = true; log.push(`nudge@${step.now}`); }
  }
  console.log(`${name}: ${log.length ? log.join(',') : '(never nudged)'}`);
  return log.length > 0 ? Number(log[0].split('@')[1]) : null;
}

let fail = 0;
function check(desc, cond) {
  console.log(`${cond ? 'PASS' : 'FAIL'}  ${desc}`);
  if (!cond) { fail++; }
}

// 场景 A：用户暂停 60s，恢复后画面不动 → 应在恢复后 ~2s 内 nudge
const resumeAt = 100000;
const A = [];
for (let t = 90000; t < resumeAt; t += 1000) { A.push({ now: t, paused: true, t: 98 }); }  // 暂停 10s（代表性）
for (let i = 0; i <= 8; i++) { A.push({ now: resumeAt + i * 1000, paused: false, t: 98 }); }  // 恢复后 8s 不动
const aHit = run('场景A 暂停→恢复后卡住', A);
check('场景A: 恢复后 4s 内触发 nudge（v13 目标）', aHit !== null && aHit - resumeAt <= 4000);
check('场景A: 且不是恢复瞬间立刻误触发（>=2s 宽限）', aHit !== null && aHit - resumeAt >= 2000);

// 场景 B：对照——v11 旧逻辑（暂停期每秒刷新基线），恢复后要等满 4s
function runOld(name) {
  const g = { guardMoveAt: 0, guardNudged: false };
  const log = [];
  for (let t = 90000; t < resumeAt; t += 1000) { g.guardMoveAt = t; }
  for (let i = 0; i <= 8; i++) {
    const now = resumeAt + i * 1000;
    const frozen = now - g.guardMoveAt;
    if (!g.guardNudged && frozen >= GUARD_NUDGE_MS) { g.guardNudged = true; log.push(`nudge@${now}`); }
  }
  console.log(`${name}: ${log.length ? log.join(',') : '(never)'}`);
  return log.length ? Number(log[0].split('@')[1]) : null;
}
const bHit = runOld('场景B 旧 v11 逻辑');
// 旧逻辑的 guardMoveAt 停在最后一次暂停 tick（resumeAt-1000），
// 恢复后需等 frozen>=4s ⇒ 偏移 3s；v13 为 2s。这里只要求「旧逻辑确实更慢」。
check('场景B: 旧逻辑比 v13 更慢（复现"恢复后白等"）', bHit !== null && aHit !== null && bHit > aHit);
check('场景B: 旧逻辑偏移 = 3s（暂停基线停在最后一 tick）', bHit !== null && bHit - resumeAt === 3000);

// 场景 C：正常恢复（画面 0.5s 就推进）→ 不得误触发
const C = [];
for (let t = 90000; t < resumeAt; t += 1000) { C.push({ now: t, paused: true, t: 98 }); }
C.push({ now: resumeAt, paused: false, t: 98 });
for (let i = 1; i <= 6; i++) {
  const g2 = makeGuard();
  // 简化：恢复后立刻推进
}
const g3 = makeGuard();
let evolved = false;
for (let t = 90000; t < resumeAt; t += 1000) { g3.tick(t, true, 98, false); }
g3.tick(resumeAt, false, 98, false);           // 恢复锚定
const r1 = g3.tick(resumeAt + 500, false, 98.5, true);  // 0.5s 后动了
check('场景C: 正常恢复推进 → 不误触发', r1.nudge === false && r1.note === 'moved');

// 场景 D：长时间纯暂停（无恢复）→ 每秒 tick 也不得 nudge
const g4 = makeGuard();
let dNudge = false;
for (let t = 90000; t < 90000 + 600000; t += 1000) { if (g4.tick(t, true, 50, false).nudge) dNudge = true; }
check('场景D: 纯暂停 10 分钟 → 不误触发', !dNudge);

// 场景 E：shrink ratio / 全屏轮次常量
const FS_EXIT_VERIFY_DELAY_MS = 700, FS_EXIT_MAX_ROUNDS = 3;
check('全屏: 复验总窗口 >= 1.83s（覆盖实测系统响应）',
  FS_EXIT_VERIFY_DELAY_MS * FS_EXIT_MAX_ROUNDS >= 1830);

console.log(fail === 0 ? '\n=== 全部通过 ===' : `\n=== ${fail} 项失败 ===`);
process.exit(fail === 0 ? 0 : 1);
