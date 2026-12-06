# 顽疾「双击退出全屏，网页还原但窗口不缩」修复报告 · `fix(fs-exit v1)`

> **轮次**：bug 修复对话（2026-11-28 23:0x–23:2x）
> **输入**：主人 11-28 22:22 的日志导出（`logs/export-20261128-222224/`，95MB 全量 hilog）+ 口述现象
> **结论**：现象成立、根因链清楚（不是新 bug，是 2026-11-04 就记录在案的移植层缺口），已按「渲染层补信号 + 主进程留痕 + ArkTS 自愈」三处修复并构建。
> **产物**：asar **`d2857d34`**（77,799,199B / `verify_patches` **55/55**）、HAP **23:13 / 315,043,343B**（`verify_hap` ✅）
> **回滚**：asar → `tools/backups/app.asar.bak-3150fb1f`；ArkTS → git `728606c` 版 `AppWindowAdapter.ets`

---

## §1 先核日志身份：**这份日志里没有全屏动作**

主人说"最后应该有我双击退出全屏的时候"。实测**没有**，且抓取本身中断了：

| 项 | 实测 |
|---|---|
| 文件 | `hilog-full.txt` 582,324 行 / 95,281,179B |
| **真实覆盖** | **19:09:07 → 19:19:46**（不足 11 分钟） |
| 导出目录时间 | 22:22（`tar.gz` 5.3MB） |
| 来源 | `logs/.live/hilog-live.txt`（mtime **19:19:46**）——即 `--start/--stop` 的流式文件，**不是** 22:22 现抓 |
| 之后 3 小时 | 完全没录（应用一直用到 20:04，`haps/electron/files` 里有 20:04 的 `share_*.jpg`） |

三条硬证据说明"全屏退出"没被录到：

1. `OnWindowStatusChange` 全库只有 **7 条**（19:09:44/55/58、19:10:16×2、19:10:32、19:13:01），状态全是 `MINIMIZE`/启动 `MAXIMIZE`，**没有任何一条 `FULL_SCREEN(1)`**；
2. 关键词 `setFullScreen` / `unMaximize` / `Succeeded in setting the system bar`（= `recover()` 成功）**全为 0 命中**——而 11-27 那份日志里这 5 条都在（都是关窗流程触发的），说明这条链路在 11-28 会话里一次都没被调用；
3. `feat(winprobe)` 探针共 20 条 `winop`，通道只有 `window/catchClose` / `setPlayerVideoSize` / `forceClose`，**没有 `window/setFullScreen`**。

> 抓取为何断：HDC 的 `hilog` 子进程在 **19:19:40**（`hdcd HDC_LOG BeginRemoveTask`）后退出了，`hilog-live.txt` 停写。`--stop` 时脚本只把这份 stale 文件打包，**没有校验尾部时间戳**。
> → 已记入待办：`gather-logs.sh` 的 `--start/--stop` 要加"抓取存活自检（尾部时间戳距现在 >60s 就报警）"，否则下次还会拿假的"长时间日志"。

---

## §2 根因：**没有任何一方替窗口退全屏**

B 站 PC 客户端的"全屏"分两种，必须分清：

| 形态 | 触发 | 是否动窗口 |
|---|---|---|
| 网页全屏（CSS） | 播放器右下角"网页全屏" | ❌ 只改 CSS（`.bpx-player-container[data-screen=full]`），无 `fullscreenchange` |
| **真全屏** | **双击/按 F** | ✅ **HTML5 Fullscreen API**：`render/assets/lib/core.js` 里 `requestFullscreen()` / `exitFullscreen()` |

真全屏的链路（本次静态取证）：

```
bpx 播放器 document.documentElement/容器.requestFullscreen()
   → Chromium → libelectron(OhosToplevelWindow) → 系统窗口 FULL_SCREEN(1)   ← 黑盒，实测生效
退出：document.exitFullscreen()
   → libelectron → ???                                                    ← 实测：窗口不还原
```

而客户端主进程 `main/app.js` 里**唯一**会退窗口全屏的地方只在这几处：
`handleSetFullScreen`（IPC `window/setFullScreen`）、关窗流程（我们自己的 `fix(close-owner v3)`）、
`leaveFullScreen()`（等 `leave-full-screen` 事件，1.5s 超时兜底）、`hidePlayerFloat` 等交互路径。

**双击退出全屏这条路径一条都不走**：渲染层只调 `document.exitFullscreen()`，
`window/setFullScreen` 从未被 invoke（11-27 / 11-28 两份日志的 `winop` 探针都证实）。

2026-11-04 的日志早已记录同一结论（`fix(close-fullscreen v1)` 那轮）：
> "移植层把'全屏'实现成 `maximize(ENTER_IMMERSIVE)`，而**没有任何一方会主动退出全屏** →
> `leave-full-screen` 永不发出 … 双击'退出全屏'实际只退了网页层全屏，窗口仍 immersive。"

补充证据（11-06 日志 `This PC-1793936906`）：全屏进入时日志是
`window/oneTimeFullScreen → One Time fullscreen! → OnWindowStatusChange(FULL_SCREEN(1))`，
即**窗口全屏由 Chromium 原生路径完成**，与我们的 `AppWindow.SetFullscreen` 无关；
而 `AppWindow.SetFullscreen(false)` → `recover()` 这条链路是好的（11-27 日志 5 次
`Succeeded in setting the system bar to be invisible.` 全部对应 `recover()` 成功）。

**⇒ 缺的就是"退出网页全屏时给宿主发一枪"这个信号。**

---

## §3 改动（三处，同一 patch 标签 `fix(fs-exit v1)`）

### 3.1 渲染层 preload：补信号 + 取证（`media-bridge-snippet.js` → `bili-preload.js`）

```js
// 退出网页全屏 → invoke('window/setFullScreen', false)
document.addEventListener('fullscreenchange', onFsChange, true);
document.addEventListener('webkitfullscreenchange', onFsChange, true);
```

- 只在**真全屏**进出时触发（CSS 网页全屏不产生该事件，不会误伤）；
- 退出后 400ms / 1200ms 回读 `window/isFullScreen`，上报 `probe(fsexit&tag=exit|after400|after1200&page=…&win=…)`
  → 下一份日志一眼判定"信号有没有到、移植层有没有转发"；
- 进入时只打 `probe(fsexit&tag=enter)`，不干预原生进入路径（避免双触发动画）。

### 3.2 主进程：`window/setFullScreen` 前后留痕（`main/app.js`）

`handleSetFullScreen` 改为：调前记 `fs/max` → `setFullScreen(bool)` → 若为 false，400ms 后回读 `fs/max`。
一行日志即可区分三种情况：移植层转发了（状态翻转）/ 没转发（状态不动）/ 窗口已销毁。

### 3.3 ArkTS：`recover()` 加自愈校验 + `setBounds` 还原意图识别（`AppWindowAdapter.ets`）

| 位置 | 原实现 | 现实现 |
|---|---|---|
| `unMaximize` | 只调 `recover()` 一发了事 | `recover()` → **350ms 后验状态** → 仍 FULL_SCREEN/MAXIMIZE 就**再 recover**（最多 2 轮）→ 打 `fs-exit-ok` / `fs-exit-retry` / `fs-exit-stuck` |
| `setBounds` | 状态为 MAXIMIZE/FULL_SCREEN 时**整段跳过** move/resize | 若请求宽或高 **≤ 当前窗口 85%**（明显要变小）判为"上层在还原窗口" → 先 `unMaximize`，等 350ms 状态真回落再落地矩形；其余情况仍跳过，并记 `setBounds skipped (status=…, shrink=…)` |
| 新增 | — | `fsExitOnce(id)` 1.2s 去抖（防客户端连发 setBounds 把 recover 打成 1300001 风暴）、`pushWindowBounds()` 抽出复用 |

> `setBounds` 那条是**兜底的关键**：如果移植层退全屏时其实是想"把窗口设回原矩形"（Electron 的常见实现），
> 那么原状态守卫会把这唯一一次还原请求整段丢掉——这本身就是"窗口不缩"的合理解释之一。

---

## §4 验证方式（装机后）

1. **现象**：播放页双击进全屏 → 再双击退出 → **窗口应回到进全屏前的尺寸/位置**（不是整屏、也不是被缩到最小）。
2. **日志（推荐 `sh tools/gather-logs.sh --start` → 操作 → `--stop`，先看尾部时间是否对得上）**：
   - 应出现 `probe event=fsexit&tag=exit` + `tag=after400`（`win=0` 表示移植层已认为退出）
   - 应出现 `tag: AppWindow --> Succeeded in setting the system bar to be invisible.`+`fs-exit-ok: … after=<非全屏>`；
   - 若出现 **`fs-exit-stuck`** / `fs-exit-by-bounds: still=…` → 把这几行连同时刻一起发回，即可判定是
     `recover()` 无效（系统层拒绝）还是 client 又把它拉回全屏（`WinStateKeeper`）。
3. **回归面**：关窗、小窗、直播窗、最大化/还原都走 `unMaximize`/`setBounds`，需顺手扫一眼
   `fs-exit-by-bounds` 是否在**非全屏场景**误触发（判据 85% + 1.2s 去抖，正常不会）。

---

## §5 本轮其它发现（记录，不改）

| 项 | 说明 |
|---|---|
| 日志抓取断线 | 见 §1；`gather-logs.sh` 需加存活自检（下轮） |
| 构建源混入 `.bak` | `patch_asar.py` 的自动备份落在 `resources/`（构建源），首次构建把两份 asar（155MB）打进 HAP → 470MB。已移到 `tools/backups/`，重建后 440 条目 / 0 个 `.bak` / 315MB。**以后 patch 完必须先把 `app.asar.bak-*` 移出构建源再 build** |
| `main.log` 仍拉不到 | 11-28 导出里 `main.log`/`renderer.log` 全是 `Permission denied`（`gather-logs.sh` 的 `-b` 分支对 `files/logs/` 目录没生效），Electron 侧日志依旧缺 |
| 分身侧无独立日志 | 本次导出只拉了 `com.bilibili.ohos_electron`（主包）的私有目录，主人口述问题在**分身**（`com.bilibili.ohos_electron1`）；下次抓日志要补分身数据目录 |

---

## §6 自检

| 检查 | 结果 |
|---|---|
| `node --check` snippet / 拼装后的 `bili-preload.js` | ✅ |
| `verify_patches.py --expect-md5 d2857d34 --base 上游原始包` | ✅ **55/55**；与上游原包比对仍**只有 7 个文件不同** |
| preload 构建链（header 精确前缀 / snippet==尾部 / 可还原 / 磁盘副本一致） | ✅ 61,267 + 108,952 = **170,219B** |
| `verify_hap.py --expect-md5 d2857d34` | ✅ HAP 内 asar = 构建源 = 期望 |
| HAP 内容 | 440 条目 / 313,525,751B 解压 / **0 个 `.bak`** |
| HAP `ets/modules.abc` | 含 `fs-exit-by-bounds` ×2、`fs-exit-retry` ×3 |
| HAP 内 asar | `main/app.js` 含 `fix(fs-exit v1)` ×2；preload 含 `probe('fsexit'` |
| 构建 | `devecocli build` SUCCESSFUL（1m24s） |