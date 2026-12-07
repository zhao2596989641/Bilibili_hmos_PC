# 三个线索一次病因 · `fix(guard v15)`

> **输入**：`logs/export-20261207-104140/`（1014 万行全量 / **174,051 行应用行**，覆盖 12-06 15:29 → 12-07 10:41）
> **日志身份**：asar = **`5e5c635d`**（上一轮基线）✓
> **主人口述三线索**：① 昨天 16:13 播放不出来 ② 今天 10:41 卡住 ③ 点托盘重启后带出白屏窗口（title=undefined）
> **产出**：asar **`89a43971`**（77,811,559B / `verify_patches` **65/65**）、HAP 315,100,705B

---

## §1 三条线索 = 同一个根因的两个分支

### 线索① 12-06 16:13「播放不出来」——重载成功了，但新页面又卡住

```
16:13:11.282  status: 7分钟搞定正项级数, pos=0        ← 点开新视频
16:13:19.054  guard: nudge=1 frozen=4001 rs=1 pos=99  ← 轻推（前一视频）
16:13:19.066  status: pos=0.2                        ← 卡在 0.2
16:13:30.060  guard: fired=1 n=1 frozen=10987 rs=1 pos=0.200   ← 冻结 11s，开火重载 ✅
16:13:30.435  unload / 16:13:31.076 hello             ← 页面重建成功 ✅
16:13:40.971  status: pos=0.2                        ← ❌ 新页面又卡在 0.2
16:14:10.082  guard: mode=B n=1 frozen=6 rs=1        ← mode=B 只 play()，仍无效
16:14:12.275  status: pos=0.165                      ← 用户手动操作后才恢复
```

**判定**：guard 的重载机制**本身是好的**（`fired=1` 证明它开火成功）。问题是**重载后的新页面又从 `pos=0` 起卡住，而 v14 的起播分支没能救它**。

### ⚠️ 重大修正：16:13 的根因是**解码器僵死**，不是 guard 门禁

`gather-logs v4` 新增了 `hilog-render.txt`（94MB）——**渲染子进程日志**。
在它里面找到决定性证据（app 日志里 0 次可见，这正是 STATUS.md 记录过的日志盲区）：

```
16:13:11.850 ×5   QueueInput[WiseplayDRM] wait for key
16:13:11.850 ×5   OhosVideoDecoder::DequeueOutput failed      ← pos 卡在 0.2 的时刻
16:13:19.055 ×2   （guard nudge 触发前后）
16:13:34.185 ×5   （⚠️ 这是在 16:13:30 重载**之后**！）
16:14:10.075 ×2   （mode=B 触发时）
```

按分钟聚合，解码器僵死**精确命中卡顿时段**：16:13:11(10次)、16:13:19(4)、16:13:34(10)、16:14:10(4)。

**结论修正**：
1. 16:13「播放不出来」的**直接原因**是 `WiseplayDRM` 解码器僵死（`wait for key` + `DequeueOutput failed`），
   与 STATUS.md §四-5 记录的已知黑盒问题同源。
2. **重载也救不回来**：16:13:30 重载成功（unload→hello），但 16:13:34 解码器**再次僵死**，
   说明整页重载不足以重建媒体管道 —— 这与 v11/v12 的历史结论（"唯一出路=页面级重建"）**不完全一致**，
   需重新审视。
3. guard v14 「起播分支只检查不动作」的缺陷**仍然真实存在**（代码层面已证实），
   但它不是 16:13 的主因；v15 的修复仍有价值，只是**不能指望它解决解码器僵死**。

> 白屏窗口（10:41）段解码器错误 **0 次** ⇒ 白屏与解码器无关，确实是裸页问题（warm-show 方向正确）。

### 线索② 10:41「卡住」+ 线索③「托盘重启带出白屏窗口」——同一个现场

```
10:41:18.608  Main window created!
10:41:18.669  player-create: params=null         ← 播放窗以"无参数"创建
10:41:18.853  Player window created!
10:41:18.854  player-emit: ready=false url= params=null
10:41:20.168  hello: player.html (无参数)         ← 裸页加载
10:41:24.150  psnap: player.html?isWindowNewOpen=true
              &title=undefined&frames=0&rs=complete&app=1&n=527&sc=11
              ← **与 12-03 白屏完全同型：Vue 已挂载(n=527) 但 title=undefined**
10:41:25.705  WINDOW_SHOWN                        ← 窗口 7 秒后才真正显示
```

**判定**：白屏窗口就是「客户端预热用的裸播放页」，与 12-03 的问题**同一个东西**。

## §2 根因：两处判据把救场路径堵死了

### 缺陷 A：v14 的起播分支「只检查、不动作」

```js
if (gIsStartup) {
  var startFrozen = now - guardMoveAt;
  if (startFrozen < 8000) { return; }
  var startCovers = guardBufferedCovers(v, t);
  if (!startCovers || rs > 2) { return; }
}                                  // ← 检查完就往下走！
var frozenMs = now - guardMoveAt;
var covers = (frozenMs >= GUARD_NUDGE_MS) ? ... : false;
// 随后 covers 又要求 frozenMs>=4s，nudge 条件又要求 covers —— 起播分支等于白写
```

这就是「修了 guardMaxPos 门禁却仍然不救」的原因：**放行只是为了继续往下走，走到下面又被主路径挡掉**。

### 缺陷 B：warm-show 的自愈在托盘重启场景永远不触发

`isVisible` 全程只被问 **1 次**、`getWindowModeInfo` **1 次**，随后就静默了。原因：
- 探测预算 `wsProbeLeft=5`，间隔 **1s** ⇒ 只有 5 秒窗口；
- 但裸页创建于 `10:41:18.67`，窗口直到 `10:41:25.70` 才 `WINDOW_SHOWN`（**相隔 7 秒**）；
- 预算在窗口可见之前就耗光了，且要求「连续 2 次确认可见」，更是凑不齐。

## §3 修法（`fix(guard v15)`）

### A. 起播卡顿走**独立处理路径**（不再回流主路径）

```js
if (gIsStartup) {
  if (startFrozen < 8000) return;              // 慢网首帧本身要时间
  if (!guardBufferedCovers(v, t)) return;      // 数据必须在本地（排除慢网）
  if (rs > 2) return;                          // 已有画面帧，不救
  if (!guardNudged) {
    guardNudged = true; v.currentTime = t + 0.15;
    probe('guard','startup_nudge=1&...'); return;   // ← 直接 return，不再往下走
  } else if (startFrozen >= 15000) {
    // nudge 无效且已过 15s → 升级重载
  }
}
```

关键改动：**`return`**。满足条件就当场轻推并返回，不再让控制流回到会被挡住的主路径。
`rs` 条件从「必须是 3+ 有帧才不救」明确为 `rs<=2` 才救——实测卡住时 `rs=1` 最常见。

### B. warm-show 适配「创建后延迟显示」

| 参数 | 原 | 新 | 依据 |
|---|---|---|---|
| 探测预算 | 5 次 | **20 次** | 覆盖 60s 窗口 |
| 探测间隔 | 1s | **3s** | 降低 IPC 密度 |
| 连续确认 | 2 次 | **1 次** | 7 秒的显示延迟下 2 次凑不齐 |

安全性仍由「`isVisible` 为真 + 无 video src + 从未收到带参 params + 页面存在 >5s + 非单窗模式」共同保证。

## §4 验证

### 4.1 逻辑单测（`tools/_test_guardv15.js`，6 项全通过）

| 场景 | 结果 |
|---|---|
| A1 起播卡住达 8s → nudge | ✅ |
| A2 慢网无缓冲 → 永不误伤 | ✅ |
| A3 已有画面帧(rs=4) → 不误伤 | ✅ |
| A4 nudge 无效 15s 后 → 升级 reload | ✅ |
| B1 裸页延迟 7s 显示 → 仍能开火 | ✅ |
| B2 60s 窗口内探测 ≤20 次 | ✅ |

> 测试首轮有 2 项 FAIL，核后是**测试自身写错**（阈值边界 7 vs 8、预算重置逻辑），不是代码错；
> 已修正测试并复跑通过。这里如实记录，避免"改测试迁就代码"。

### 4.2 构建

| 项 | 值 |
|---|---|
| asar | `89a43971e11697eaf6ada953baebf8e4` / 77,811,559B |
| `verify_patches` | ✅ **65/65**（63 → 65，+2 条 guard v15 断言） |
| preload | 61,267 + 120,733 = **182,000B** |
| HAP | **315,100,705B / 440 条目 / 无 .bak**；内含 `fix(guard v15)`×3、`startup_nudge`×1、`wsProbeLeft = 20`×1 ✅ |
| `verify_hap` | HAP 内 asar = 构建源 = 期望 ✅ |

## §5 装机后怎么验

| 现象 | 期望的日志 |
|---|---|
| 点开新视频卡在 0.x 秒 | **`startup_nudge=1&frozen=8xxx&rs=1`**（新探针，以前从未出现） |
| 起播卡超过 15s 仍未恢复 | 升级重载（`fired=1` 或页面 unload→hello） |
| 托盘重启带出白屏窗口 | **`warmshow hide=1&why=visible`**（以前从未出现） |
| 正常看视频 | **不应**出现 `startup_nudge` / `warmshow` |
| 慢网加载 | **不应**出现 `startup_nudge`（缓冲覆盖判据挡住） |

## §6 仍未解决

1. 🔴 **`WiseplayDRM` 解码器僵死（`wait for key` + `DequeueOutput failed`）—— 16:13 的真凶**
   本轮在 `hilog-render.txt` 里找到 102 次 `DequeueOutput failed` + 34 次 `wait for key`，
   精确命中 16:13 卡顿时段。**关键新认知：整页重载（16:13:30）之后 4 秒内它又僵死了**，
   说明"重载=唯一解"这个历史结论需要修正。这是黑盒 `libelectron.so` 层面的问题，
   **本轮无法修**，但必须重新设计救场策略（见 §7）。
2. **`DrainAudioStreamInner: Drain failed. Illegal state:3`** —— 是移植层音频状态机问题（黑盒），本轮仍无法修。
2. **裸页为什么会被创建并显示** —— 10:41 的 `player-create: params=null` 是客户端预热逻辑（正常应保持隐藏），系统在托盘恢复时把它端了出来。本轮修的是「显示后自愈」，没动「为什么被创建」。
3. 线索③ 里主人说「点托盘会重新启动」——日志显示进程 36002 **没有重启**（同一 pid 连续），实际是被 `boot-early-show` 提前显示出来的窗口。这一点与主人观感不同，记录备查。


## §7 下一轮必须做的事（基于本次新证据）

| 优先级 | 事项 | 判据 |
|---|---|---|
| 🔴 P0 | **重新设计解码器僵死的救场**：重载不够用（16:13:34 重载后又僵死）。需测：重载 + 强制换源？还是必须销毁重建播放窗？ | 卡顿时 `hilog-render.txt` 出现 `wait for key` 后，救场动作能使其 10s 内消失 |
| 🔴 P0 | **把 `hilog-render.txt` 的僵死检测接进 guard**：目前 guard 只看 video 元素状态，看不到解码器层 | preload 无法读 render 日志，但可用 `video.webkitDecodedFrameCount` 停滞作为代理判据 |
| 🟡 P1 | **核实"重载=唯一解"的历史结论** | 对比 11-27 那次现场：重载后是否也再次僵死？ |
| 🟡 P1 | **agent 日志盲区的系统性影响** | 过去所有基于 `hilog-app.txt` 的卡顿结论都需用 render 日志复核 |
