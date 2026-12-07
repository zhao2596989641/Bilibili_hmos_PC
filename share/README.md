# bilibili_hmos 跨线共享文档 · 跨线排队入口

> 🟥 **状态真相源已迁移到 [`docs/STATUS.md`](../docs/STATUS.md)**（2026-12-06 起）。
> 本文件的"当前状态"段保留为**镜像**，若与 `docs/STATUS.md` 冲突，**以 docs 为准**。
> 本文件其余职责不变：**跨线 asar 排队入口** + 历史交接与规则。
> 经验/环境坑/测量陷阱 → [`docs/PLAYBOOK.md`](../docs/PLAYBOOK.md)
> 上游跟进 → [`docs/UPSTREAM.md`](../docs/UPSTREAM.md)
> AI 活动流水账 → [`docs/LOGBOOK.md`](../docs/LOGBOOK.md)

## 🟥 当前状态（镜像 · 每次动手前后各改一次，只改这一段）

| 项 | 值 |
|---|---|
| **当前 asar 基线** | **`89a43971`**（77,811,559B / 2026-12-07 11:0x / verify_patches **65/65**）＝ `5e5c635d` + **`fix(guard v15)` 起播独立救场 + warm-show 延迟显示适配**（HAP 315,100,705B，`verify_hap` 已核） |
| **上一版** | `5e5c635d`（12-06 14:0x，63/63，回滚点 `tools/backups/app.asar.bak-5e5c635d`）→ `17f4565d`（62/62）→ `020ec196`（61/61） |
| **状态** | 🟢 HAP **12-07 11:0x / 315,100,705B / 440 条目 / 无 .bak**，内 asar = `89a43971`（`verify_hap` ✅）；待装机验起播卡顿与白屏自愈 |
| **本轮改了什么** | **三线索同一病因（12-07 日志 174,051 行）**：① 16:13「播放不出来」= guard 重载**成功**（`fired=1 frozen=10987`），但**新页面又从 pos=0 卡住**而 v14 的起播分支「只检查不动作」（检查完继续走主路径，又被 covers 判据挡掉）→ **v15 让起播走独立路径、满足即 nudge 并 return**，nudge 无效 15s 升 reload ② 10:41 白屏窗口 = 裸页（`params=null`、`psnap title=undefined&n=527&app=1`，与 12-03 同型），而 `warmshow=0` 未自愈：裸页创建 10:41:18、窗口 10:41:25 才显示（**隔 7s**），探测预算 5 次×1s 早耗光 → **v15 预算 5→20、间隔 1s→3s、连续确认 2→1**。新增 `startup_nudge` 探针。详见 `reports/REPORT-THREE-2026-12-07.md` |
| **已改完待构建** | 无（12-07 11:0x HAP 已含 guard v15） |
| **下一轮待办** | ① 装机验：起播卡住应出 **`startup_nudge=1`**（新探针）；白屏应出 **`warmshow hide=1`** ② 回归：正常播放/慢网不应出现 startup_nudge，正常看视频不应出现 warmshow ③ `Drain failed Illegal state:3` 黑盒（16:13 现场卡顿前后各一次）④ 裸页为何被创建并显示（只修了显示后自愈）⑤ 18:00 观测：主人称「点托盘会重新启动」但日志显示 pid 未变，实为 `boot-early-show` 提前显示 |
| **已确认不可修** | ① libelectron `Adapter` 的 GPU 清理错误 `1901005`（黑盒）② `process.execPath` 指向 `entry/` 模块 ③ 主题 `decor` 轮询、`close-scope` 合并（缺证据）④ `SetWindowType: permission denied`（libelectron/WMS 侧）⑤ 托盘 `not have subMenuItems`（系统提示，功能正常）⑥ **OHOS 硬解桥僵死**（`DequeueOutput failed`，黑盒；只能靠自愈缩短）⑦ **HTML5 全屏的窗口侧实现**（`requestFullscreen` → `OhosToplevelWindow`，黑盒）——只能从渲染层补信号 |
| **最后更新** | 2026-12-07 11:0x（**bug 修复对话**；asar `5e5c635d` → **`89a43971`**，`fix(guard v15)`；报告 `reports/REPORT-THREE-2026-12-07.md`） |

> ⚠️ 任何线动 asar 前：① 读这一段；② `md5sum` 对账；③ 跑 `verify_patches --expect-md5 89a43971`；
> ④ 改完再跑一次必须仍 **65/65**；⑤ 回来改这一段。
> **git 已初始化并推送两端（2026-11-28）**：`github` = `git@github.com:zhao2596989641/Bilibili_hmos_PC.git`、
> `gitcode` = `git@gitcode.com:zhao2596989641/Bilibili_hmos_PC.git`，初始 commit `a09e388`（1254 文件）。
> `app.asar` / `libelectron.so` 走 **Git LFS**；`logs/`、`tools/backups/`、`resources/`、构建产物不入库。
> **每轮改完记得 `git add -A && git commit && git push github main && git push gitcode main`。**
> ⚠️ 2026-12-03：`github` 的 22 端口从本机不通（`ls-remote` 也超时），提交只能先推 `gitcode`；恢复后补推 `github`。
> **日志先验身份**：每份日志的结论第一行必须写「该日志对应的 HAP 里 asar 是哪个 md5」。
> 用 `python3 tools/verify_hap.py <hap> --expect-md5 <基线>` 一键读，别再手算。
> 判据：有 `closefs` 日志 = `fa9762bc` 或更早（含 preload close-fullscreen 探针）；
> 有 `close-fs:`/`close-watchdog:` = `4ec6b1e2` 及之后。

---

# bilibili_hmos 性能优化 · 交替工作共享文档

> **参与者**：Fairy（WorkBuddy 对话，本作者）+ dsh。一人一轮，交替进行。
> **本文件作用**：跨线 asar 排队入口 + 历史记录。
> ⚠️ **状态真相源已迁至 [`../docs/STATUS.md`](../docs/STATUS.md)**（2026-12-06），本文件不再是唯一来源。
> 更深入的过程记录：`.workbuddy/memory/topics/性能优化交接.md`（Fairy 侧交接）、每日日志。
> **创建时间**：2026-10-13（Fairy · perf-v10 轮后）。

---

## 🔴 铁律（每轮动手前必读，勿违）

1. **一切 API 用法以华为 API 26 官方文档为准**（developer.huawei.com / 本地 SDK d.ts：
   `/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/*.d.ts` 与 `ets/kits/*.d.ts`）。
   **禁止凭记忆写 API**——拿不准就查，官网与社区说法冲突时以官网为准并实测。
2. **性能优化只减开销、不减功能**；禁止"降帧率/砍特性/隐藏问题"式的花招。
3. **改任何文件前先备份**（asar → `.workbuddy/tmp/asar_pre_*.bak`；.ets → `.workbuddy/tmp/`）。
4. **asar 重建铁律**：备份 → 替换 → 重排 offset + 重算 integrity → **7839 文件全量回读校验**，
   不通过绝不写回。脚本模板：`.workbuddy/tmp/v4/patch_v40.py`。
   坑：data 起点 = `16 + jsonLen + pad`（必须显式 seek）；0 字节文件 integrity `blocks=[]`。
5. **改 .js 必过语法校验**：`~/.harmonybrew/bin/node --check <file>`（旧路径 `/data/storage/el1/.../node` 已不存在）。
6. **两人不并发改同一文件**；动之前先看本文档最后一轮记录，避免踩掉对方未交接的改动。
7. 注释规范：每处修改带 `// fix(tag): 原因/现象`（tag 用 `perf-vNN` 编号递增，便于溯源）。
8. 日志纪律：读日志先 `wc -l` + 核对首尾时间戳（**首尾 ≠ 会话起止**，导出常截断）；逐词 grep。
9. `libelectron.so`（163MB C++ 黑盒）**不可改**——瓶颈在它则记为"需上游配合"。

---

## 一、已完成的工作（Fairy · perf-v10 · 2026-10-13）

### 1.1 基线量化（36 分钟实测日志，26853 行）

| 病灶 | 实测 | 占比 |
|---|---|---|
| TCP churn（每请求一条 TCP 连接） | 6496 次连接 + 6496 条 close-by-peer + 3702 条 netstack 报错 | **62% 日志** |
| AVSession 1/s 全量调用 | setAVPlaybackState 2091 次 + 系统超时 170 次 | ~16% |
| 桥自身高频开销 | report 每 ~5/s 做 DOM 探测+强制样式计算；ensureHook 每 2s 全 DOM 深扫；5 条独立定时器 | — |
| FeatureManager 日志 5092 条（19%） | 已查证：ArkUI 框架向系统模块查询失败告警，仅交互期出现 | **已排除**（应用不可控） |

### 1.2 perf-v10 改动（全部落盘，待主人构建实测）

| 改动 | 位置 | 效果 |
|---|---|---|
| HTTP keep-alive 双端（自研 Agent + 服务端连接复用） | preload v4 + MediaSessionAdapter v4 | TCP churn 6496 → ≈0 |
| 命令长轮询（wait=25s 挂起，命令到达即推送；旧 server 自动降级） | 同上 | 请求量 -96%，命令延迟 ≤1s→~0ms |
| 状态上报节流（播放 5s / 暂停 30s / 事件即时） | preload v4 | POST -80%，播控响应性不变 |
| report() 先去重后探测；封面 DOM/getComputedStyle 探测 10s 节流；移除 timeupdate | preload v4 | 消除高频强制样式计算 |
| ensureHook 分级（轻量 video 查询常态；深扫 未挂2s·已挂10s） | preload v4 | 扫描成本 -80% |
| 5 定时器合并为单一 1s 主循环 | preload v4 | 空闲唤醒 -80% |
| 服务端按连接缓冲组包（修 TCP 分片丢 POST 隐患）+ 连接生命周期管理 | Adapter v4 | 健壮性 |
| **hidebug 性能采样器**（每 15s 一行 `perf: cpu=X% pss=YMB top3=[tid:usage]`） | Adapter v4 | **鸿蒙侧首次有资源数据** |

- 产物：`app.asar` md5 `6b43de21`（当时的校验口径，文件数实为 7839）+ `MediaSessionAdapter.ets` v4。
- 兼容性：新 client + 旧 server 自动降级 1s 轮询（日志现 `poll degraded` 即错配）。
- 源码/备份：`.workbuddy/tmp/v4/`（media-bridge-v4.js、bili-preload-v4.js、patch_v40.py、快照）、
  `.workbuddy/tmp/asar_pre_perfv10.bak`（回滚点）。

### 1.3 第二轮全域扫描（2026-10-13 深夜）结论

已确认**干净、无需动**的部分（勿重复劳动）：
- **core.js（9.9MB）**：无忙等循环（"1ms 定时器"是 `1e3` 的正则误判）；剩余定时器为播放器正常内部件
  （心跳 15s、DASH 统计、缓冲检查）；弹幕走 rAF（显示驱动），动它=改行为 → 排除。
- **bili-bridge.js / bili-helper.js / bili-inject.js**：无定时器、无桥轮询。
- **主窗 render js**：仅 1 个 60ms 手柄轮询（官方功能），2 rAF。
- **ArkTS 全模块**：无流氓 setInterval；WebAbility 的 setTimeout 均为有意节流。
- **前端 [Nest] 日志**：42 条/36min，可忽略。
- 主进程 index.js 的 setInterval 均为 gRPC 基础设施（与官方 Windows 版一致）。

---

## 二、当前状态 & 下一步

> ⛔ **本节已过期（截至 2026-11-05，性能线历史快照）。**
> 当前基线见 [`../docs/STATUS.md`](../docs/STATUS.md)（2026-12-06 为 `5e5c635d` / **63/63**）。
> 下面内容仅作性能线历史参考，**不要按 `3e16c9f9` 动手**。

- ~~当前基线 `3e16c9f9`（2026-11-05 19:54）~~ → 历史值，已过 **20+ 版**。
- **2026-11-05 18:35**：hidebug 采样器默认关闭（`PERF_SAMPLE_ENABLED=false`，源码已改、待构建）
  → 日志不再有 `perf:` 行；真正的 CPU 数据看 `probe=procperf` 的 `top=[name:cpu%]`。
- **pageTick 实测无 CPU 影响**：procperf Top8 无 `CrRendererMain`，JS 主线程 <0.2%
  → 维持现状，不改。
- **A/B 已取消**（2026-11-05 18:41 主人：华为新版本系统风扇已明显改善，不必测）；
  `procperf`/`mcap` 也默认关闭（`PERF_DIAG=false`），性能线转屎山清理。
- 关键验证词：`media bridge conn opened`（应 ≤12）、`connection closed by peer`（应≈0）、
  `procperf`（每窗口 15s 一条）、`status received`（应 ≈1/5s）、`poll degraded`（不应出现）。
  ⚠️ 2026-12-06 补充：`status received` 播放中**本来就是 5 秒节流上报**，不能用它的间隔判断卡顿。

---

## 三、还可以优化的地方（候选清单 · 按优先级）

1. **渲染线归因（第一优先，等 v10 测量数据）**
   用 `procperf` 的 `top=[name:cpu%]` 对比 [浏览] / [播放] / [暂停] 三场景，把播放期"大头"定位到
   解码 / 弹幕 / 合成 / JS 主线程，再定点优化。**没有数据之前不要动 core.js 和 libelectron。**
2. **`bilibili-flags.conf` 通道（已发现的官方机制，待定点实验）**
   B 站主进程启动时读 `${userData}/bilibili-flags.conf` 并 `app.commandLine.appendSwitch`
   （asar `index.js` 内 `parseElectronFlag()`，在 `whenReady` 前执行）。
   → 可注入 Chromium 开关而**不改任何代码**。属黑盒实验：必须（a）有测量数据指向具体 Chromium 问题、
   （b）一次一个开关、（c）每次改完全量验证。风险：错误开关可致应用无法启动。
3. **`electronRelaunchArgs` 通道**
   `WebBaseAbility.initParameters` → `buildArgs` → `runBrowser` 可向 libelectron 传启动参数（当前为空）。
   与 #2 同类，属黑盒实验，证据不足勿用。
4. **主窗后台活动验证**
   在播放窗看视频时，主窗 B 站首页（feed 流视频预览/动效）是否仍在跑？Chromium 遮挡节流在 libelectron
   下是否生效未知。→ 用测量数据验证；若主窗后台仍烧 CPU，可评估"播放窗打开时主窗暂停预览"方案。
5. **Release 模式构建**（主人侧选项）
   当前按 debug 构建；release 模式 ArkTS 全量优化编译。收益有限（CPU 大头在 libelectron），但零代码改动。
6. **已排除（勿碰）**：FeatureManager 日志（系统侧，应用不可控，无风扇贡献）；NETSTACK 日志
   （v10 随 keep-alive 自然消失）；core.js 弹幕/rAF（改行为）；gRPC 基础设施定时器（与官方一致）。

---

## 四、技术要点备忘（坑位速查）

- **preload 拼装**：成品 = 官方 preload（39011B）+ 桥梁段；桥梁段源码改完要重新拼装再补丁 asar。
- **preload 环境无全局 Buffer**（隔离环境）——用 TextEncoder 算字节长度。
- **ArkTS 服务端 HTTP**：`socket.constructTCPSocketServerInstance()`；`client.on('message'/'close')`；
  按连接缓冲字节组包（\r\n\r\n + Content-Length）；`Connection: close` 请求要响应后关闭。
- **ArkTS 编译风险清单**（API 26 实测）：可空联合 `T | undefined` ✅；`setInterval` ✅；`Map` ✅；
  `Number(bigint)` ✅；**避免** `arr.sort(回调)` / `TypedArray.slice` / `Map.forEach`（改手写循环）；
  **勿依赖 socket `clientId` 唯一性**（自己自增编号）。完整清单见用户级 skill `harmonyos-perf-measurement`。
- **Node 坑**：`req.destroy()` 不派发 error 事件——链式轮询必须加 settle 守卫（end/error/timeout 三路竞争一次生效）。
- **测量**：hidebug 采样器日志 `perf:` 行；hidebug API 在调试期可用（-1 = 被拒则退回 DevEco Profiler/hdc）。
- git：`export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH`。
- 官方反混淆源码（对照用）：`.workbuddy/tmp/win_official/biliapp_unobfuscated.js`；
  官方 Windows 包解出物：`.workbuddy/tmp/win_extract/`。

## 五、轮次记录

| 轮次 | 执行者 | 日期 | 内容 | 状态 |
|---|---|---|---|---|
| R1 | Fairy | 2026-10-13 | perf-v10：keep-alive+长轮询+节流+测量采样器；全域扫描 | ✅ 已实测（conn 6496→12 ✓） |
| R1.5 | Fairy | 2026-10-14 | perf-v10.1：节流漏洞修复 + /proc 线程采样器 + 硬解能力探测 + chrome:// 诊断通道（4K 风扇排查） | ⏳ 待构建实测 |
| R1.6 | Fairy | 2026-10-16 | 性能线交接产出（`topics/性能优化交接.md` **本对话终版**，自包含）；v10→v10.3 全滚动进基线 `d6545728`；**A/B 后于 11-05 取消** | ⛔ A/B 取消 |
| R1.7 | Fairy | 2026-11-05 | hidebug 默认关；pageTick 实测无 CPU 影响；ShareMeta 0.6-2.1s；procperf/mcap 默认关（`PERF_DIAG=false`），asar `68e751ae → e1b59324` | ⏳ 待构建 |
| R1.8 | Fairy | 2026-11-05 | 验收 bug 线 `3e16c9f9`：30/30 + asar↔磁盘逐字节一致 + preload/app.js 未变；**发现 `LIVE_CENTER_MAX_FIX=2` 偏小**（11-04 日志同窗 4 次真实校正），建议改 4 | ⏳ 待回修 |
| R2 | （待 dsh） | — | — | — |

### R1.5 说明（2026-10-14）
- 触发：主人播 4K HEVC 风扇失控，怀疑软解码 → 需要"软/硬解"的裁决证据 + 真实 CPU 数据。
- **★ 裁决完成（14 日 14 时）**：**硬解确认在用**（media-internals：`MediaCodecVideoDecoder` +
  `kIsPlatformVideoDecoder=true`，hevc main 3840x2160）；gpu 页 hevc 硬解支持到 8192²。
  **风扇新主嫌（高置信）**：`GpuMemoryBuffers 全部 Software only`（零拷贝缺失 → 每帧软件拷贝/上传）
  + **120Hz 面板**合成 + 验证式 GL 命令解码器。属 libelectron 移植层 → 上游项候选，
  待 procperf 线程/进程数据终审（fix1+2+3 asar 已就绪 md5 `da275eb7`）。
- 关键发现：**hidebug 采样器在发布态返回垃圾值** → 已改用 **/proc 直读**（preload 侧：线程名+CPU%、
  RSS、子进程、丢帧）；新增 `mcap` 能力探测；「解码诊断」按钮 → chrome://media-internals / gpu
  （含 0 字节导出教训：诊断导出一律截图；菜单栏点击会崩 → fix2 已剥离窗口菜单）。
- v10 首测确认：TCP 连接 6496→12、长轮询挂起正常；"节流漏洞"（播放中仍 1/s POST）已修。
- 注意：**昨晚（10-13）的"1/s 秒开秒关连接"之谜 = 小构思对话的 dlnotify 下载上报流量**（非缺陷）；
  且当前 asar 已含该对话的补丁（app.js dlnotify、index/player winbtn）——**改动 asar 必须以此为基**。
