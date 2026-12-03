# 「打开软件/从托盘恢复时蹦出白屏播放窗」修复报告 · `fix(warm-show v1)`

> **轮次**：bug 修复对话（2026-12-03 17:2x–17:5x）
> **输入**：主人事后抓取日志 `logs/export-20261203-160058/`（未用 `--start/--stop`）+ 主人口述「从托盘启动、主页面挂掉了、点了托盘后重新加载、先出白屏播放页」
> **产物**：asar **`f6022c8c`**（77,805,757B / `verify_patches` **58/58**）、HAP（本次构建，`verify_hap` 已核一致）
> **回滚**：asar → `tools/backups/app.asar.bak-d2857d34`（改前基线）/ `app.asar.bak-bb5d6749`（中间态）；
> snippet → `tools/backups/media-bridge-snippet.js.bak-pre-warpshow`；preload → `tools/backups/bili-preload.js.bak-pre-warpshopre`；
> build-profile → `tools/backups/build-profile.json5.bak-pre-sdk261`

---

## §0 先纠正上一份报告的推断

`REPORT-BOOTSTALE-2026-12-03.md` 里写「页面已死（0 video / title=undefined）」——**不准确**。
本次把它拆开核对（snippet 语义 + 日志 + 客户端代码）：

| 事实 | 依据 |
|---|---|
| 那个窗口里的页面**是活的** | `psnap`（`t10` = 页面加载后 10s 的定时快照）在 16:00:06.531 正常打出；`diag` 在 16:00:12 也正常打；两者都来自该页面的 preload |
| 页面是**裸播放页**（无播放参数） | `n=527&sc=11&app=1`（Vue 已挂载、渲染了空状态）、`video=0`、`title=undefined`、URL=`player.html?isWindowNewOpen=true`（无 bvid/type） |
| 所以 **reload 无用** | 裸页 reload 之后还是裸页 —— 这正是 2026-11-06 `fix(player-nav v1)` 记录过的「小电视空状态」白屏形态 |

**⇒ 原先计划的「ping + 无响应 reload」方案（fix A）在本场景不成立**：页面活着，ping 必通，reload 只会再得到一张空白页。本轮改为「裸页被显示 → 自动关窗」的自愈。

## §1 根因（已确证到可行动粒度）

```
客户端「关窗 = hide 不销毁」+ 播放窗「预热」设计
        ↓
播放窗对象一直活着，里面是裸 player.html（客户端 createOrFocusPlayerWindow(false) 预创建，
     URL 只有 isWindowNewOpen=true；正常应当永远隐藏，等用户点视频时再导航/喂参数）
        ↓
应用退后台/Tray 后，系统在"恢复应用窗口"时把这个隐藏播放窗也端了出来
        ↓
用户看到白屏播放窗（随后主窗才被恢复/加载）
```

**关键取证（逐条可复现）**：

1. **不是冷启动**：`bridge_port.txt` / `userData/player/core.js` mtime = **12-03 12:52**，share 缩略图到 13:04 还在落盘 ⇒ 进程 12:52 启动、13:04 后进后台，16:00 没有重启。
2. **不是我们的 show 路径**：整份日志（7865 行）里 `showAbility success` / `showWindow` **0 命中**；
   而用户点 X 关窗时 `hideAbility success` 有 1 条 —— 说明 hide 走我们的 Adapter，show 没走 ⇒ 窗口是**系统（WMS 场景会话激活）直接显示的**。
   对应日志：`Request scene container session activation ... persistentId: 304 ... isNewActive: false, isPersist: true`（16:00:06.668）
   → `OnWindowEvent WINDOW_SHOWN`（16:00:06.670）。主窗会话 303 直到 16:00:09.417 才激活/显示。
3. **页面是裸页**：`psnap t10`（16:00:06.531，页面加载完成时）`rs=complete&app=1&n=527&sc=11&title=undefined&frames=0`；
   `diag`（16:00:12.453）`total=527&canvas=4&bpx=26&video=0&ff=0`。该 diag 探针**只在未挂钩 video 时**每 30s 发一次 ⇒ 页面确实从头到尾没有视频。
4. **窗口"生而隐藏、后天才被 show"**：16:00:06.670 的窗口事件里**没有** `OnWindowStatusChange`（若从 MINIMIZE 恢复会有）；
   而用户关窗后 16:00:07.961 才有 `MINIMIZE(3)` ⇒ 被显示前该窗口处于 NORMAL 状态但不可见（`show:false` 创建）。
5. **排除项**：crash / faultlog / cppcrash / tombstone = 0；OOM/kill = 0；`boot-early-show`/`show window early` = 0（不是 win-show-early 逻辑）；
   mini 残留已排除（尺寸 2080×1271 是普通播放窗）；分身进程 36368 全程正常播控。

**未能确证的一环（如实记录）**：15:59:56 左右「谁创建/加载了这个裸播放窗」——
事后抓取的 hilog 环形缓冲只保留 **53 秒**（16:00:06.531–16:00:59.055），创建发生在缓冲起点之前 10 秒，日志已丢。
> 已知代码里能创建裸播放窗的路径有：①冷启动 `createOrFocusPlayerWindow(false)` 预热；
> ②播放窗关闭后 `handlePlayerWindowClose` → 重建预热（`Remove expired player`/关闭分支）；
> ③`reopenSurfaces`（窗口模式切换，本次无 `Window mode switched` 日志）；
> ④休眠唤醒 `wakeUpBiliApp → createDefaultWindows`（本次主窗 16:00:09 才加载页面，时序不符）。
> 本次新增的 `warmshow` probe + 客户端既有 `player-create: params=…` / `player-emit: ready=…` 日志，
> **下次复现即可直接定位触发源**（这三条会带 params/URL/时间，一看便知）。

## §2 修复：`fix(warm-show v1)`（preload 侧自愈，单文件）

位置：`media-bridge-snippet.js` 末尾新增一段；主循环挂一行 `warmShowTick()`（**不加定时器**）。
行为：播放页判定自己是「裸页」且**窗口真的可见**时，按**用户点 X 的同一路径**关窗
（`invoke('window/forceClose')` → 客户端 `forceCloseWindow` → `BrowserWindow.close()` →
`close-owner v3` → `hideAbility`），并上报 `probe event=warmshow`。

**判据（全部满足才动手，收得极窄）**：

| # | 判据 | 为什么 |
|---|---|---|
| ① | `location.href` 含 `player.html`，且 URL **不含** `bvid/aid/type/seasonId/epId/mediaList` | 正常打开视频的参数在 URL 上；裸页没有 |
| ② | 从未收到 `events/playerParamsChange`（preload `ipcRenderer.on` 监听） | 「客户端要求这个页面播视频」的最早信号，**收到即永久豁免本页** |
| ③ | 页面里没有任何带 `src/currentSrc` 的 `<video>` | 已在播/已加载的画面不算裸页（含 v11 哨兵重载场景：URL 带参数 ⇒ ① 已排除） |
| ④ | 页面已存在 >5s | 排除刚创建、参数还在路上的正常打开 |
| ⑤ | 页面 `visibilityState !== 'hidden'` **且** `window/isVisible`（sendSync 问主进程）连续 2 次为真 | 双保险，防"页自认可见但窗口其实藏着" |
| ⑥ | 单窗模式（`config/getWindowModeInfo.mode === 'single'`）→ 整个跳过 | 单窗模式下播放器嵌在主窗里，关窗会误伤主窗 |

**性能/误伤防护**：

- 隐藏期**不探测**（`visibilityState==='hidden'` 直接返回，零 IPC）；
- 只有「不可见→可见」跳变才开探测预算，**每次最多 5 次 sendSync**（≈5 次/次唤醒），杜绝长期空转；
- 每次自愈后 30s 冷却，防系统反复恢复导致抖动；
- 未加任何新定时器，复用既有 1s 主循环。

## §3 构建与验收

| 项 | 结果 |
|---|---|
| `node --check` snippet / 拼装后的 `bili-preload.js` | ✅ |
| preload 构建链 | header 61,267 + snippet 115,510 = **176,777B**；`header` 是精确前缀、可还原、磁盘副本一致 ✅ |
| `verify_patches.py --expect-md5 f6022c8c` | ✅ **58/58**（55 → 58：+3 条 warm-show 断言） |
| asar | `f6022c8c628a9fc4f666af0186a259d1` / 77,805,757B |
| HAP | 本次构建，440 条目 / 无 `.bak` 混入 / 内 asar = 构建源（`verify_hap` ✅） |
| 装机后看什么 | ① 从托盘恢复：白屏播放窗应在 ~2s 内自动消失、主窗出现；② 日志出现 `warmshow hide=1&why=visible&age=…`；③ **正常看视频全程不应出现 `warmshow` 行**（出现即误伤，立刻回滚） |

## §4 本轮环境变更（**需主人知晓**）

设备侧 DSH/工具链在 11-29 升级过：DevEco CLI 现在报 **26.0.1**，而项目 `build-profile.json5` 里
`compileSdkVersion: "26.0.0"` 导致 `hvigor ERROR: 00303313 compileSdkVersion is incompatible`，**构建直接失败**。
处理：`compileSdkVersion` 26.0.0 → **26.0.1**（`targetSdkVersion` 保持 26.0.0 不变，API 级别仍 26）。
这是**构建配置**改动，不涉及应用版本号（`AppScope/app.json5` 的 `1.20.0.2101` 未动）。

## §5 顺带发现（记录，未修）

1. **托盘 pixelmap 超限复发**：16:00:07.926 `JsStatusbarManager: The size of the pixelmap exceeds the limit.`
   出现在「关播放窗 → 菜单刷新（hasPlayer=false, groups=2）」路径。11-27 v2/v3 修复应在包内，
   下轮用 `--start/--stop` 抓启动+关播放窗，核对 `tray icon decoded ...NxN` 找出漏网路径。
2. `.runtime` 的 `hashCode` 每次启动随机（三份导出三个值）——**不能当包版本指纹**。
3. 事后抓取这次恰好够用（缓冲 29h 没满），但**不是设计**：播放/全屏/下载场景噪音大，10 秒就能冲掉。
   抓取纪律不变：能 `--start/--stop` 就流式抓。
4. toybox `grep` 的 `a\|b` 交替会**静默漏报**（本轮又踩一次）；多关键词一律逐词 `grep -c` 或 Python。

## §6 自检清单

- [x] 日志身份：行为指纹（psnap/diag/found 探针、skip-avsession、forceClose 栈）与 `d2857d34` 体系吻合
- [x] 时间线逐行核对（应用行 214 条全读，16:00:06–16:00:57）
- [x] 探针语义回源 snippet；`showAbility`/`showWindow` 全文 0 命中 → 系统显示结论成立
- [x] 修复实现 + 语法校验 + preload 构建链 + `verify_patches` 58/58 + HAP 构建 + `verify_hap`
- [ ] **实机验证**（等主人装机）：白窗自愈 + 正常播放不误伤 + 托盘恢复后主窗正常
- [ ] 触发源定位（下次复现看 `warmshow`/`player-create`/`player-emit` 三条日志）