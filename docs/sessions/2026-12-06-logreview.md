# 2026-12-06 · 日志复盘（`export-20261206-135801`）

> **执行**：上游跟进对话
> **输入**：`logs/export-20261206-135801/`
> **纪律**：本轮**只记录，不改代码**。所有结论待与 bug 线商议后再决定是否动手。
> **日志身份**：`asar-md5.txt` 记录的是 **`17f4565d`**（12-06 00:0x 构建）。
> ⚠️ 当前基线已是 `5e5c635d`（14:04 构建，含 `fix(guard v14)`），**这份日志测的是 v14 之前的版本**。

---

## §1 样本概况

| 项 | 值 |
|---|---|
| 应用行（`hilog-app.txt`） | 55,248 行 |
| 全量行（`hilog-full.txt`） | 228 MB / 约 133 万行 |
| 时间覆盖 | 12-06 **11:21:42 → 13:57:56**（约 2 小时 36 分）**完整，无截断** |
| 设备 | HUAWEI MOR-M1 / HarmonyOS 7.0.0.130(SP9C00E101R10P1) / API 26 |
| 日志级别分布 | E 2,971 / W 45,353 / I 6,847 / D 77 |

> ✅ 这份日志抓得很完整（流式抓取正常工作），不像 11-28 那次"看着长其实早断"。

---

## §2 🔴 本轮最重要的发现：**渲染子进程日志被过滤器整体丢弃**

> **2026-12-06 补记**：本节数字最初写成 115，后来复核发现 **115 = 101 条 `DequeueOutput failed`（E 级，真故障）
> + 14 条 `DequeueOutputBuffer ... End of stream`（W 级，正常收尾）**。
> `DequeueOutput failed` 正确次数是 **101**。教训：统计故障时**必须带完整词 `DequeueOutput failed`**，
> 只 grep `DequeueOutput` 会把正常的流结束也算进去。

### 现象

| 观察 | 数值 |
|---|---|
| `hilog-app.txt` 里 `os_electron:Native_libadapter*` 的行数 | **322** |
| `hilog-full.txt` 里同一前缀的行数 | **229,813 + 815 = 230,628** |
| `hilog-app.txt` 里渲染进程的 E 级 | **0** |
| `hilog-full.txt` 里渲染进程的 E 级 | **约 261,528** |

### 根因（已定位到代码行）

`tools/gather-logs.sh:139`：

```bash
grep -E "bilibili|WebEngine|MediaSession|AppWindow|PlayerService|\[Index\]|statusBar|ShareMeta|Electron|JsEnv" \
  "$OUT/hilog-full.txt" >"$OUT/hilog-app.txt"
```

渲染子进程的**进程名是 `os_electron:Native_libadapter1`**，行首是
`E A00000/os_electron:Native_libadapter1/chromium:`，
**不含 "bilibili"、也不含 "Electron"（大小写不同，且是 `os_electron` 斜杠前截断）**，所以一个都没匹配上。

### 实测验证

```bash
# 原模式
grep -cE "<原10个关键词>" hilog-full.txt   → 55,248  行
# 加上 os_electron
grep -cE "<原10个关键词>|os_electron" hilog-full.txt → 547,696 行
```

**⇒ 十倍的应用日志（含全部解码器错误）此前一直被丢。**

### 后果（必须让所有线知道）

1. **"OHOS 硬解僵死"在 app 日志里永远看不到**：
   - `DequeueOutput failed` 在 app 日志 **0 条**，在 full 日志 **101 条**；
   - `wait for key` 在 app 日志 **0 条**，在 full 日志 **17 条**。
2. **卡顿排查的结论可能失真**：过去几轮"没有 nudge/fired"可能部分是因为真的没卡，
   也可能是卡了但证据被过滤掉（虽然 `probe=guard` 走的是主进程 tag，不受影响，
   但**解码器侧的直接证据一直缺失**）。
3. **`../../share/REPORT-STALL-2026-11-27.md` 的结论需要重新审视**——那份报告用的日志是否也是被过滤的 app 日志？

### `DequeueOutput failed` 本次实际分布（从 full 日志挖出）

| 分钟 | 11:24 | 11:49 | 12:53 | 12:55 | 13:07 | 13:08 | 13:21 | 13:22 | 13:33 | 13:36 | 13:54 | 13:56 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 次数 | 5 | 6 | **15** | 8 | **15** | 4 | **14** | 6 | **11** | 6 | **14** | **11** |

**⇒ 12 个分钟簇、共 101 次，说明解码器僵死在这 2.5 小时里至少发生了 12 轮**，
而 app 日志里**一次都看不到**。

### 建议修复（**本轮不动，待商议**）

```bash
# gather-logs.sh:139 改成（关键：加 os_electron，并用 -a/-I 防二进制误判）
grep -aE "bilibili|WebEngine|MediaSession|AppWindow|PlayerService|\[Index\]|statusBar|ShareMeta|Electron|JsEnv|os_electron" \
  "$OUT/hilog-full.txt" >"$OUT/hilog-app.txt"
```

另外建议**单独出一份 `hilog-render.txt`** 只装 `os_electron:Native_libadapter*`，
因为解码器日志量极大（23 万行），混进 app 日志会淹没主进程的关键信息。

---

## §3 其它发现（按严重度）

### 🟡 D-01：状态栏 pixelmap 超限 26 次（此前只记过托盘路径）

```
13:34:09.075  statusBar --> menu refreshed for player state: hasPlayer=false, groups=2
13:34:09.0xx  E StatusbarManager: The size of the pixelmap exceeds the limit.
```

| 项 | 值 |
|---|---|
| 次数 | **26**（`hilog-app.txt`） |
| 时间分布 | 11:21（启动 5 次）、11:30/31、11:49、11:52、12:43、12:44（3）、13:22（2）、13:33、13:34（3）、13:35、13:36、13:54（2）、13:56（2）、13:57 |
| 触发规律 | **几乎每次 `menu refreshed for player state` 都紧跟一次**（关播放窗 / 开播放窗时） |
| 与历史的关系 | 12-03 记录的是「托盘 pixelmap 超限」，本次是 **`StatusbarManager`（状态栏）**，**不是同一条路径** |

**归因**：`JsStatusbarManager` 给状态栏投递的图标 pixelmap 尺寸超过系统上限。
应用侧（我们自己的 `statusBar` 模块）调用，**不是 libelectron 黑盒**，理论上可修。

**待确认**：托盘图标 v2/v3 的修复（`desiredSize` + `sourceDensity` + 48px）是否只改了托盘、
没改状态栏路径？需看 `statusBar` 模块代码。

### 🟡 D-02：`GetBrowserCloseResponse timeout after 250 cycles`（关窗握手超时）

```
13:34:00.660  Start close window:  universalWindow
13:34:00.779  Window closed:  universalWindow
13:34:03.384  E WebAbility: GetBrowserCloseResponse timeout after 250 cycles, widget_id: browser4
```

| 项 | 值 |
|---|---|
| 次数 | **1**（13:34:03） |
| 含义 | 关窗后 2.7 秒内没收到页面侧的关闭应答，**250 次轮询全部落空** |
| 可能后果 | 该 widget 的销毁流程走超时兜底路径，可能残留资源 |
| 历史 | 文档里提到 `WebAbility.ets:730-762` 的 `onDestroy` 250×10ms 轮询（上游设计 + 我方 `fix(s1)` 加上限），**这行日志可能就是它打出来的** |

**待确认**：这 250 cycles 是**超时兜底的正常行为**还是**异常**？需对照 `fix(s1)` 的原始意图。

### 🟡 D-03：`Failed to move the window. Cause:{"code":1300010} window status:3`

```
12:43:59.866  E AppWindow: Failed to move the window. Cause:{"code":1300010} window status:3
```

| 项 | 值 |
|---|---|
| 次数 | 1（12:43:59，**紧跟在一次全屏退出之后**：`12:43:58.273 t+700ms fs=false`） |
| 含义 | 退全屏后想把窗口移回原位，被系统拒绝（`status:3` 可能是 MAXIMIZE 或 FULL_SCREEN） |
| 关联 | 同一秒有 `WMSLayout MoveToAsync: window should not move, winId:360, mode:1` |
| 影响 | 与"退全屏窗口不缩"顽疾**直接相关**——`fix(fs-exit)` 系列要处理的正是这个 |

> ⚠️ 注意：本次日志的 fs-exit **8/8 全成功**（bug 线已核），说明这条 `Failed to move` 是**残留的边角**，
> 不影响主流程，但值得知道它的确切错误码（历史文档只有"缩不回去"的现象描述，没有错误码）。

### 🟢 D-04：`boot-early-show` 计时器未复位

```
11:21:47.654  boot-early-show: show window early, id=browser2 (t+2633ms)     ← 首次启动，正常
13:33:54.895  boot-early-show: show window early, id=browser4 (t+7929873ms)  ← 2 小时 12 分后！
```

**含义**：`t+` 是从进程启动算起的毫秒数，2h12m 后开第二个窗口，仍然走 "early show" 分支。
**说明这个优化在新窗口上也生效（可能是好事），但计时基准的含义需要确认**——
如果 `boot-smooth` 的 15s 几何锁也按这个时钟判断，会不会在开新窗时误判"还在启动期"？

### 🟢 D-05：AceXcomponent 单毫秒 260 条 E

```
11:22:06.904  同一毫秒内 260 条：
  mouseTransform is invalid (122)
  mode is invalid (90)
  inputMode is invalid (48)
```

**归因**：Ace 框架层的 XComponent 参数校验，**系统侧噪音**。启动瞬间集中爆发，之后不再出现。
**判定**：不影响功能，但可以在启动阶段造成 260 次无效调用。

### 🟢 D-06：音频渲染错误 58 次

```
11:24:34  E chromium: [ERROR:ohos_audio_output_stream.cc(302)] ohos audio render error happened
```

- 58 次，与 `PumpSamples failed` 一一配对；
- 分散在 34 个分钟点，**没有集中爆发**；
- 归因：libelectron 音频输出层（黑盒）；
- **判定**：用户不一定感知（除非听到爆音/断音），**记录不追**。

### 🟢 D-07：`not have subMenuItems` 固定脉冲

- 204 次，**13 个秒点、每点固定 10 条**；
- 历史已确认：系统提示，功能正常，**记录不追**。

---

## §4 好消息（确认正常 / 已修复）

| 项 | 证据 |
|---|---|
| **无 crash / ANR / render process gone** | 全 0 命中 |
| **无 `ECONNREFUSED`** | 全 0，媒体桥连接正常 |
| **`DequeueOutput` 在 app 层 0 次**（实际在 full 层 101 次，见 §2） | — |
| **`1901005` GPU 清理错误本轮归零** | 两份日志均 0 命中（历史记为"黑盒不可修"，但本次没复现） |
| **`warm-show` / `boot-stale` 本轮未复现** | 0 次触发，即 `fix(warm-show v1)` 无误伤 |
| **媒体桥连接健康** | `conn opened` 275 次 / `conn closed` 270 次，全部 `(peer-close)`，无 error/timeout |
| **分享功能正常** | `ShareMeta` 63 次，缩略图按 20 条上限滚动清理 11 次 |
| **窗口状态无异常** | `OnWindowStatusChange` 58 次，**无 `STILL`** |
| **fs-exit 8/8 一级成功** | bug 线已核（`../../share/reports/REPORT-VERIFY-2026-12-06.md` §2） |

---

## §5 ✅ 已确认的历史结论（本次复核仍然成立，勿重复劳动）

| 项 | 本次复核 |
|---|---|
| `SetWindowType: permission denied` | **6 次**（libelectron/WMS 侧，与历史一致） |
| `cert_verify_proc_ohos` 自签证书失败 | 11 次，系统侧噪音 |
| `ET_UNKNOWN not handle:3` | 112 次，libelectron 事件类型不认识，系统侧 |
| `Ace` / `FeatureManager` 大量 W | 45,353 行，系统侧噪音 |
| `AVSession` timeout | 143 次，系统侧 |

---

## §5.5 🔴 第二个重要发现：**报告里的 7 个探针名根本不存在**

排查时若拿"探针 0 次"当证据，会得出完全错误的结论。本次逐一核对了源码 `probe()` 调用，
实际存在的探针名是（**只有这 27 个**）：

```
adblock  bridgeport  caps  csshide  ctrlvis  cvr  diag  exec  found  fsexit  guard
hidepause  hooked  httperr  mcap  paths  perr  procfs  procperf  procpid  psnap
send  splash  theme  unload  warmshow  winop
```

### ❌ 根本不存在的探针名（只出现在报告/注释里，**不能当"失效证据"**）

| 曾被当作探针的写法 | 实际情况 |
|---|---|
| `probe event=stall` / `v11` / `v12` | 源码只有 `fix(v11)` / `fix(v12)` / `T-GUARD` **注释**，没有 `probe()` 调用 |
| `probe event=share` | 不存在；分享走 `tag: ContinuationShare` 37 行 |
| `probe event=pad-pause` | 只有注释块（PC 形态本就不启用平板逻辑） |
| `probe event=boot-stale` | 不存在；同类是 `tag: boot-early-show` 2 次 + `boot-geo` 1 次 |
| `probe event=renderlimit` | 只有注释 |
| `player-info` / `currentTime` / `buffered` / `paused=` | 只是 pageTick / CSS 里的字符串，不是探针 |

### ⚠️ 存在但被开关关掉（0 次 ≠ 没执行）

| 探针 | 开关 | 位置 |
|---|---|---|
| `event=dlnotify` | `DL_PROBE=false` | preload（关掉可省 48.8% 行数） |
| `unMaximize` 的 `@LogMethod` | `METHOD_LOG_ENABLED=false` | ArkTS（性能优化关的）——这就是 12-05 晚上误判"ArkTS 通道没通"的原因 |
| `procperf` / `mcap` | `PERF_DIAG=false` | preload |
| `perf:` 采样器 | `PERF_SAMPLE_ENABLED=false` | ArkTS |

### ✅ 存在且条件未满足（0 次 = 真的健康）

`guard`（nudge/fired/giveup）、`perr`、`fs-exit-retry/stuck/by-bounds`、`warmshow`。

### ⚠️ 有代码但**完全没有日志埋点**（出事故无法取证）

| 模块 | 问题 |
|---|---|
| `close-watchdog`（`__closeWd` 300ms 看门狗） | 代码在，但接管时**一行日志都不打**。若关窗看门狗误接管，事后完全查不到 |
| `quickBar` 清理失败 | 有 `clear failed (subsequent suppressed) code=1020210011` 1 次，但"subsequent suppressed"说明后续被静音了 |

**建议**：给 `close-watchdog` 补一行埋点（数量极少，不影响性能）。

## §5.6 功能面健康度（逐项）

| 功能 | 关键指标 | 判定 |
|---|---|---|
| 媒体桥 | `hello` 5 / `bridgeport` 5（全 `port=23333&aidx=0`）/ `paths` 5 | ✅ |
| 播控上报 | `status received` 1,474 次，playing 1,242 / paused 232，节流 5s(674)+6s(509)=95% | ✅ |
| **全屏退出** | `fsexit` 32 次 = enter 8 / exit 8 / after400 8 / after1200 8，**8/8 完整闭环**；`fs-exit-ok` 7 次全 `round=1`；`retry/stuck/by-bounds/STILL` **全 0** | ✅ **本次最硬证据** |
| 窗口状态 | `OnWindowStatusChange` 58 次：FLOATING 28 / FULL_SCREEN 16 / MINIMIZE 11 / MAXIMIZE 3（`NORMAL 0` 属正常，鸿蒙还原态报 FLOATING） | ✅ |
| 广告屏蔽 | `adblock` 5 次，`hidden=1..5` 递增 | ✅ |
| 隐藏即暂停 | `hidepause` 4 次，全 `reason=willClose` | ✅ |
| 关窗退全屏 | `close-fs` 6 次，全 `was fullscreen, leave sent` | ✅ |
| 分享/接续 | `ContinuationShare` 37 行（注册 8 / 注销 8） | ✅ |
| 播放自愈 | `guard` **0 次**（源码有 5 处埋点，12-05 日志有命中 ⇒ 通道完好） | ✅ 未触发=无真卡顿 |
| 预热窗 | 11:21:50 创建 `isWindowNewOpen=true`、`video=0` 的裸页，11:24:33 用户点视频后 `found`+`hooked` 正常加载 | ✅ **官方预热设计，非 bug** |

---

## §6 待与 bug 线商议的事项（**未改任何代码**）

| # | 事项 | 需要 bug 线回答 |
|---|---|---|
| **1** | **`gather-logs.sh` 过滤器漏掉渲染子进程**（app 日志 55,248 行 → 加上 `os_electron` 后 547,696 行） | 是否同意修？改 `hilog-app.txt` 的模式，还是另出 `hilog-render.txt`？（**这条优先级最高，影响所有后续排查**） |
| 2 | `../../share/REPORT-STALL-2026-11-27.md` 的结论是否建立在被过滤的日志上 | 若需要，重新用 full 日志复核一遍（本次 full 日志里 `DequeueOutput failed` 有 101 次，app 日志 0 次） |
| 3 | 状态栏 pixelmap 超限 26 次 | 托盘图标 v2/v3 是否覆盖了 `StatusbarManager` 路径？要不要修？ |
| 4 | `GetBrowserCloseResponse timeout` 1 次 | 是 `fix(s1)` 的正常兜底，还是异常？ |
| 5 | `Failed to move the window code 1300010` 1 次 | 是否需要在 `fs-exit` 系列里处理这个具体错误码？ |
| 6 | `boot-early-show` 计时基准 `t+7929873ms` | `boot-smooth` 15s 几何锁是否会被 2h12m 的 `t+` 影响？ |
| 7 | `1901005` 本轮归零 | 是真修好了还是只是没触发？要不要从"不可修清单"移除？ |
| **8** | **报告口径污染：7 个探针名根本不存在**（见 §5.5） | 要不要在 `verify_patches.py` 或文档里固化"合法探针名清单"？ |
| **9** | **`close-watchdog` 无任何日志埋点** | 是否补一行？（看门狗误接管时目前无证可取） |

---

## §7 复现命令（供下一轮直接跑）

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos/logs/export-20261206-135801

# 渲染子进程日志（app 日志里没有！）
timeout 200 grep -m 20 'os_electron:Native_libadapter' hilog-full.txt

# 解码器僵死
timeout 180 grep 'DequeueOutput' hilog-full.txt | awk '{print $2}' | cut -c1-5 | sort | uniq -c

# 状态栏 pixelmap
grep 'pixelmap exceeds' hilog-app.txt | wc -l
grep 'pixelmap exceeds' hilog-app.txt | awk '{print $2}' | cut -c1-5 | sort | uniq -c

# 关窗超时
grep -n 'GetBrowserCloseResponse timeout' hilog-app.txt

# 窗口移动失败
grep 'Failed to move the window' hilog-app.txt

# boot 计时
grep 'boot-early-show' hilog-app.txt
```

> ⚠️ `hilog-full.txt` 有 228MB，每次 grep 要十几秒到两分钟，**不要并发跑多个**。
