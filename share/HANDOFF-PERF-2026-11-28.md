# 交接 · 性能优化对话（卡顿 / 反应慢）

> 🟥 **历史快照（截至 2026-11-28（基线 3150fb1f / 52 项））**
> 本文件**不再是状态源**，其中的基线 md5 / verify 项数 / 文件大小**全部过期**。
> 当前状态 → [`../docs/STATUS.md`](../docs/STATUS.md)　经验与坑 → [`../docs/PLAYBOOK.md`](../docs/PLAYBOOK.md)
> 架构、根因分析、SOP **仍然有效**，可当一手证据使用。

> **交接人**：dsh（主对话 / 上游跟进 + 统筹）
> **接任人**：性能优化对话（新建）
> **时间**：2026-11-28
> **项目**：鸿蒙 PC 版哔哩哔哩（Electron 移植）
> **一句话任务**：**在不削减功能的前提下，把「卡顿 / 反应慢」压下去**。已知一半根因在 black-box 移植层（改不了），先把能改的那半吃干榨净，并把不能改的那半写成可交付的上游问题清单。

---

## §0 先读这四条（决定你后面会不会白干）

1. **先量化，再动手。** 本对话最容易犯的错是「凭印象优化」。历史教训：有人为了修风扇去改 `pageTick`，实测 JS 主线程 <0.2%，纯白干（见 §3.6）。**没有测量数据的优化一律不做。**
2. **一次只改一个变量。** 每轮只动一处，前后各测一次，否则数字没法归因。
3. **禁降功能 / 禁花招**：不允许降帧率、砍特性、隐藏问题式优化（主人明令，2026-10-13 原话）。
4. **`libelectron.so` 是 155.8MB 黑盒，不可改。** 需要改它才能解决的问题，写成「上游项」，不要硬啃。

---

## §1 项目与环境（新对话必看）

### 1.1 三层架构

```
ArkTS 壳（133 个 .ets，自研）  ← 我们可以改
   ▼ libelectron.so（155.8MB，Chromium 移植层，黑盒）
app.asar（B站官方 Electron 前端 + 我们的 7 文件补丁）  ← 我们可以改
```

- 改行为的两条路：**ArkTS 源码** / **asar 里的 JS 补丁**；第三条（libelectron）不存在。
- 性能瓶颈大概率在 `libelectron` 的合成/解码/copy 路径 → 见 §3。

### 1.2 当前基线（2026-11-28 实测）

| 项 | 值 |
|---|---|
| asar | **`3150fb1f`** / 77,796,160B / `verify_patches` **52/52** |
| HAP | `electron-default-signed.hap` **23:20 / 315,020,844B**（含 bug 对话的 ArkTS 托盘/ShareMeta 修复） |
| 版本号 | `1.20.0.2101` / `102002101`（**只有主人能下令改**） |
| 上游基线 | v1.20.0-3（已追平，见 `REPORT-UPSTREAM-2026-11-27.md`） |
| 工程根 | `codes/bilibili-electron-HarmonyOS/` |

### 1.3 🔴 三条铁律（违反会毁掉两个月的工作）

1. **git 只有一个上游 commit，我们全部改动未提交。** 绝对不要 `git checkout .` / `git reset --hard` / `git clean -fd`。
2. **改 asar 前后必跑** `python3 tools/verify_patches.py --expect-md5 <当前>`，改完必须仍 52/52（新增补丁要同步加断言）。
3. **构建源目录禁止 `.bak`**（`web_engine/src/main/resources/resfile/resources/` 会整目录拷进 HAP）。

### 1.4 工具能力边界（2026-11-28 实测）

| 能做 | 命令 |
|---|---|
| ✅ 改 asar | `python3 tools/patch_asar.py app.asar <内部路径> <新文件> [--dry-run]` |
| ✅ 只读看 asar | `python3 tools/read_asar.py <asar> ls/cat/stat` |
| ✅ **自己构建 HAP** | `node ~/.harmonybrew/lib/node_modules/@deveco/deveco-code/node_modules/@deveco/deveco-cli/cli.js build --product default --build-mode debug`（约 25s） |
| ✅ 校验 HAP | `python3 tools/verify_hap.py --expect-md5 <asar md5>` |
| ❌ 装机 / 抓日志 | **`hdc` 在沙箱内起不来** → 必须主人做 |

**日志必须流式抓**（2026-11-27 实测教训：本机 hilog 环形缓冲只有约 10 秒）：

```sh
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
sh tools/gather-logs.sh --start     # 主人开始做事前跑
# … 正常用 B 站（按 §4 的测试剧本）…
sh tools/gather-logs.sh --stop      # 结束，产出 logs/export-<时间>/ + tar.gz
```
- 45 分钟约 150–200MB 原始 hilog，tar 后小很多；
- 先看 `hilog-app.txt`（自动筛出的应用行），再看 `hilog-full.txt`；
- 每次日志第一行必须写清「该日志对应 asar 的 md5」（`verify_hap` 一键读）。

### 1.5 环境坑

- 构建/`node --check` 前 **`unset NODE_OPTIONS`**；
- `grep "a\|b"` 会静默漏报 → **拆成单关键词**或用 Python；
- 大文件比对禁用 `SequenceMatcher`（O(n²)），用「公共前缀+公共后缀」；
- hmdfs 不支持 chmod/硬链接/flock；工作区 `rm` 可能被拦，用 Python。

---

## §2 已经做过的优化（不要重复劳动）

| 版本 | 做了什么 | 实测效果 |
|---|---|---|
| perf-v10 | preload HTTP keep-alive + 命令长轮询 + report 节流 + ensureHook 分级扫描 + 5 定时器合并为 1s 主循环；ArkTS 服务端 keep-alive/按连接缓冲/连接生命周期 | **TCP 连接 6496 → 12/场**；NETSTACK 静默 |
| v10.1 | 节流漏洞修复；`/proc` 线程级采样器；硬解能力探测；`debug/openUrl` 诊断通道 | status ≈1/5s；拿到线程级 CPU |
| v10.4 | procperf / mcap 默认关；hidebug 采样器废弃 | 日志量减半 |
| n26/n27 | 窗口 `windowSizeChange` leading+trailing 16ms 节流，**`getWindowProperties()` 挪进节流分支** | 拖动期同步 IPC 从每帧降到 2 次/16ms |
| renderLimit | 长列表只渲染 25 条 + 滚动 +25 + 当前集兜底 | 长番剧 DOM 数大降 |
| adblock v2 | 广告卡隐藏（MutationObserver + 5s 自愈） | 首页 DOM 减少 |
| share-thumb-cleanup | `share_*.jpg` 保留 20 张（原 555 张 / 52.4MB） | 启动 IO 减 |
| share-prefetch-throttle | 同内容 30s 一次（原每 5s 重试） | 失败路径不再打 API |
| win-show-early v4 | 启动期主窗 splash 前不提前 STARTUP_SHOW | 消除冷启动白色小窗 |
| v11-nudge | 解码器僵死时 4s 先 seek 轻推，3s 无效才 reload | 卡顿恢复 10s+ → 4–6s |

---

## §3 已知结论（血泪，别推翻重来）

### 3.1 零拷贝缺失 = 设计层面的根因（**上游项**）

- `chrome://gpu` 实测：`GpuMemoryBuffers Status` **全部 Software only**（含 `YUV_420_BIPLANAR`）
  → 硬解帧无法直接进合成器，**每帧走软件拷贝/上传**（4K60 ≈ 500M 像素/s 搬运）。
- 硬件环境：GPU = HUAWEI **Maleoon 935**；面板 **120Hz**；Chromium **132.0.6834.161**；
  启动参数含 `--no-zygote --disable-gpu-watchdog --disable-features=EnableDrDc --use-gl=egl`。
- **这条在 libelectron 里，改不了** → 见 §6-H（上游问题清单）。

### 3.2 硬解确实在用（软解疑云已证伪）

`media-internals`：`kVideoDecoderName: "MediaCodecVideoDecoder"`、`kIsPlatformVideoDecoder: true`。
音频是 FFmpeg 软解（正常）。**别再去查"是不是软解"了。**

### 3.3 CPU 量级（历史实测，供对照）

- 4K 播放期**总 CPU ≈100–194%**（≈1–2 核）；动态页 ≈90–93%；播放页 ≈90%。
- 线程 Top 常年有 **`ive_libadapter2/3/4`（13–22% 一个）+ `Compositor`** —— 这是 libelectron 的适配层线程，
  **占了大头且我们碰不到**。
- **1.19 时代就是这个量级**，不是 1.20/迁移引入的回归。
- 已知污染项：**DevTools 开着时自身吃 CPU** —— 测量必须关闭。

### 3.4 窗口 IPC 不是热点（本次实测，别当主战场）

45 分钟日志内：`OnWindowSizeChange` 45 次、`OnWindowRectChange` 20 次、`OnWindowStatusChange` 34 次、
`WINDOW_SHOWN` 5 次。正常观看时窗口事件很少 → **优化窗口事件收益很小**，除非用户正在拖拽。

### 3.5 媒体桥流量很轻（别当主战场）

45 分钟：`status received` 491 次（≈1/5.5s，符合设计）、`probe` 74 次、连接开/关各 93 条
（≈6.5 请求/连接，keep-alive 基本生效）。
**唯一可挑的**：连接会被对端 `peer-close` 后重开（约 30s 一个），属小优化，优先级低。

### 3.6 历史排除项（勿重复）

- `pageTick` 每秒 hit-test + 强制布局：**实测 JS 主线程 <0.2%**，不是瓶颈（但见 §6-B，仍有纯减负空间）；
- FeatureManager 系统日志（4931 次/45min）：ArkUI 向系统模块查询失败，**非应用代码**；
- `NETSTACK` 均匀少量错误、`PERF_SERVICE` XPERF、`Ace` 系统噪音：**不要优化日志**；
- core.js 无忙等循环（当年"1ms 定时器"是正则误判）；弹幕 rAF 属前端行为；
- 主窗 60ms 手柄轮询、gRPC 定时器：B 站官方行为，动了就是改功能。

### 3.7 一个新旁证：系统 IPC 在高负载下变慢

`AVSession: SetAVPlaybackState ... timeout after err:0` **38 次/45min**（旧日志 0–1 次）。
我们已按「状态变化/跳转>5s/节流」调用，所以不是打太多，而是**系统侧在高负载下响应慢**。
→ 说明「整体负载已经高到影响系统交互」，可作为辅助指标（改完优化后应下降）。

---

## §4 这次要打的靶子（按体感分类）

| # | 用户体感 | 可能的卡点（待测确认） | 怎么量化 |
|---|---|---|---|
| **T1** | 首页**滚动/点按反应慢** | 渲染主线程 + 强制布局 + 合成（120Hz）；前端 feed 卡片多 | 交互时延埋点（§5.2）；procperf 的 `th=` 与 `top=` |
| **T2** | **点视频到出画面慢** | 窗口创建 + 页面加载 + core.js 准备 + DASH 起播 | `pointerdown` → video `playing` 的事件时延 |
| **T3** | **播放中偶发冻结**（已缓解） | OHOS 硬解桥僵死（`DequeueOutput failed`+`wait for key`） | `event=guard&...nudge=1` 频次（现为自愈指标） |
| **T4** | **拖窗/缩放不顺** | libelectron 窗口层 + 合成；120Hz 下每帧拷贝 | 拖拽 10s 期间 procperf 的 Compositor/ive_libadapter CPU |

> 优先 T1 / T2 —— 它们最影响日常"反应慢"的观感，且**都还在我们能碰的层**。

---

## §5 第一步：先开测量（**不要先改代码**）

### 5.1 打开 procperf（线程级 CPU + 丢帧）

`main/assets/media-bridge-snippet.js` 里：

```js
var PERF_DIAG = false;   // ← 改成 true
```

然后按 §1.4 重拼 preload → `patch_asar.py` → `verify_patches` → `build` → 装机。
之后每 15s/窗口会出：

```
probe event: event=procperf&id=<iid>&pid=<pid>&th=<线程数>&rss=<MB>&vis=<可见性>
   &top=[线程名:CPU%,...8]&pids=[角色:pid:CPU%,...10]&vq=WxH&drop=N&dec=M
```

读法：
- `top` = 本渲染进程线程 Top8（重点看 `CrRendererMain`（JS 主线程）、`Compositor`、`ive_libadapter*`、`Media`、`VideoFrameCompo`）；
- `pids` = 同应用其他进程（角色名当年没解出来，全成 `browser`，用 pid 对照）；
- `vq/drop/dec` → 算丢帧率。
- ⚠️ 测完记得改回 `false`（否则日志量大且耗 CPU）。

### 5.2 建议加「交互时延埋点 v13」（纯观测，不改行为）

在 preload 里加（约 40 行，全部是 passive 监听 + 计数，不改变任何逻辑）：

| 指标 | 埋点 |
|---|---|
| 输入→下一帧 | `pointerdown`/`keydown` 时间戳 → 下一个 `requestAnimationFrame` 的 delta |
| 路由切换 | `hashchange` / `popstate` → 首次 rAF 时间戳 |
| 起播 | 点视频（`pointerdown`）→ `video` 的 `playing` 事件（含 `canplay` 分段） |
| 长任务 | `PerformanceObserver` 的 `longtask`（>50ms 计数与最大值） |

输出复用现有 `probe()` 通道，例如 `event=lat&kind=in2frame&ms=…`。
**这是本对话最重要的基础设施**：没有它，你无法证明优化有效。

### 5.3 chrome:// 诊断（注意坑）

`debug/openUrl` 通道可开 `chrome://gpu` / `chrome://media-internals`（播放窗右下角"解码诊断"按钮）。
⚠️ **"Download Report"导出是 0 字节文件 → 一律截图**。

### 5.4 测量纪律

- **关闭 DevTools**（开着会污染 CPU 数据）；
- 每轮固定同一测试剧本（例如：冷启动 → 滚首页 30s → 点第 3 个视频看 2 分钟 → 拖窗 10s → 关窗）；
- 同一视频/同一网速，避免变量；
- 报告里写清 asar md5 + 测试时刻 + 日志文件名。

---

## §6 候选优化方向（按性价比排序，均需先测再动）

### A. 主窗后台活动（**高潜力**，但涉及行为，需主人同意）

历史实测：**播放窗看视频时，主窗首页 feed 的预览视频/动效仍在跑，主窗自己吃 20–50% CPU**。
→ 候选：播放窗可见/聚焦时，让主窗暂停 feed 预览（注入 JS 暂停 `video` 或 `visibilitychange` 方案）。
**代价**：主窗内容"冻结"观感；**必须先问主人**要不要这个权衡。

### B. `pageTick` 的 DOM 探测移出每秒签名（**纯减负，零行为变化**）

`fullscreenImageUrl()`（`elementsFromPoint` + 祖先 `getComputedStyle`/`getBoundingClientRect`）被算进
每秒签名 → 每秒都跑。建议：签名先用便宜字段（url/kind/id），图片 URL 走 5s 独立缓存。
（11-05 审计 P1 就提过，一直没实施。）

### C. `OnWindowRectChange` 加节流（低收益，但干净）

`windowSizeChange` 已 16ms 节流，`rectChange`/`statusChange` 还没。拖动期可能每帧多次。
收益小（§3.4），但有 bug 风险低。

### D. 进程优先级 / 后台策略（需查 API 26）

日志里有 `BackgroundManagerApiWrapper::ResetProcessPriority`。查 API 26 是否有前台提优先级接口
（`backgroundTaskManager` / `process` 相关）。**以官方 d.ts 为准**，不要凭记忆。

### E. Chromium 开关黑盒实验（一次一个，风险中）

通道现成：主进程 `parseElectronFlag()` 读 `${userData}/bilibili-flags.conf` 并 `appendSwitch`（启动时）。
- 探索向：`--vmodule=media*=2`（提媒体日志级别）、`--disable-accelerated-video-decode`（**仅诊断**，会显著加重 CPU）；
- **纪律**：一次一个开关，改完必须全量复核 + 能一键回滚（删文件即可）。
- ⚠️ 错误开关可能让应用起不来 → 先在主人有空时做。

### F. release 构建 A/B（零代码，先做）

当前按 debug 构建。`--build-mode release` 走 ArkTS 全量优化编译。
**收益预期有限**（CPU 大头在 libelectron），但**零代码改动、零风险**，值得做一次前后对比。

### G. 起播链路（T2 专项）

- `core.js`（10MB）由本地服务生成/下发，每次冷启动可能重下；查是否有缓存可复用；
- 播放窗预创建 + 预热（`win-show-early` 已做一半）；
- DASH 起播：`window.biliPlayer.getManifest()/setPreferCodec` 可控部分见旧文档 §3.2。

### H. 上游问题清单（**必须产出**，不是代码任务）

把 §3.1 的零拷贝缺失 + §3.3 的 `ive_libadapter` 占比 + 120Hz 合成 + 硬解桥僵死（`DequeueOutput failed`）
整理成一份给 `msojocs/bilibili-linux` / 华为的问题清单：**现象 + 证据（日志/截图）+ 复现步骤 + 期望**。
这是本对话对项目的长期价值。

---

## §7 不要碰

- `electron/libs/arm64-v8a/libelectron.so`（黑盒）；
- 弹幕渲染 / B 站前端核心逻辑（改行为）；
- 已排除的系统噪音（§3.6）；
- **不要为了数字降功能、降帧率、砍动画**；
- 不要与其他对话并发改同一文件（`share/README.md` 是唯一状态源，动手前后各改一次）。

---

## §8 工作流与交付

### 8.1 每轮流程

```
1) 读 share/README.md 当前状态块（谁在动 asar）
2) 备份：改 asar 前 cp 到 tools/backups/app.asar.bak-<md5前8位>
3) 改 → node --check → verify_patches（必须 52/52）
4) 构建 → verify_hap --expect-md5 <新>
5) 请主人装机 + 按 §5.4 剧本跑 → sh tools/gather-logs.sh --start/--stop 抓日志
6) 前后同一指标对比 → 写进报告
7) 更新 share/README.md 状态块 + tools/README.md 备份链 + MEMORY.md §五 + 当日日志
```

### 8.2 交付物

- 每轮一份报告：`REPORT-PERF-<日期>.md`（改了什么 / 前后数字 / 风险 / 回滚点）；
- 最终一份**上游问题清单**（§6-H）；
- 若决定长期保留 procperf/埋点，写清开关与默认值。

### 8.3 回滚

```bash
cp tools/backups/app.asar.bak-3150fb1f <构建源>/app.asar   # 回到本轮之前
python3 tools/verify_patches.py --expect-md5 3150fb1f
```
ArkTS 回滚：`tools/backups/*.ets.bak-*`。

---

## §9 参考文档（按需读，别全读）

| 文档 | 用处 |
|---|---|
| `share/README.md` | **跨线唯一状态源**，动手前必读 |
| `MEMORY.md` | 项目总索引（指针表） |
| `.workbuddy/memory/topics/性能优化交接.md` | **旧性能线终版**（v10 全过程、测量方法、黑盒通道、CPU 数据）——基线已过期，**方法有效** |
| `REPORT-STALL-2026-11-27.md` | 卡顿根因（解码器僵死）+ 已落地的 nudge 修复 |
| `REPORT-UPSTREAM-2026-11-27.md` | 上游 v1.20.0-3 迁移（理解当前基线怎么来的） |
| `REPORT-REVIEW-2026-11-27.md` | bug 对话全篇复核（系统噪音清单、已排除项） |
| `HANDOFF-DSH-2026-11-27.md` | 总交接（架构/补丁体系/纪律/SOP） |
| `tools/README.md` | 工具链 + asar 备份链 |

---

## §10 一句话总结

**这个项目"卡顿"的钱，一半在 `libelectron` 的零拷贝缺失里（改不了，要上游），另一半在渲染主线程的无效工作上（能改）。**
你的第一件事不是写优化，而是**把测量开起来**（§5）—— 没有 procperf + 交互时延埋点，后面所有结论都是猜。
第二件事是挑 T1/T2 里最大的那个坑，一次只改一处，用同一剧本前后对比。

> 交接人备注：我（dsh）负责上游跟进与统筹，你和我会在 `share/README.md` 上交替。有跨线冲突先看那一段状态块。