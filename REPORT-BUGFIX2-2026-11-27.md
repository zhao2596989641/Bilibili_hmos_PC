# 第二轮修复 / 全篇复查报告 · 冷启动白色小窗 + 日志导出

> **执行人**：bug 修复对话
> **时间**：2026-11-27 17:26–17:45
> **基线**：`4c35829f`（第一轮 49/49）→ **`8c61fd69`（50/50）**
> **产物**：HAP `codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap`
> （2026-11-27 17:38 / **314,994,320B**，包内 asar = `8c61fd69`，`verify_hap.py` 已核）
> **本机验证**：`verify_patches` **50/50**；`devecocli build` **BUILD SUCCESSFUL**；与上游原包比对**仅 7 个补丁文件不同**。

---

## §0 结论

主人报的「冷启动白色小窗」**根因已定位并修复**，不是小窗功能本身，而是两件事叠加：

1. **`fix(win-show-early)` 的 15s 启发式误判**：它把「启动 15s 后创建的隐藏窗」当成用户拉起，用
   `STARTUP_SHOW` 把预创建播放窗的**系统壳窗口**提前亮出来（白底 + 页面还没加载）。
   冷启动超过 15s 时必现 → 这就是「最近才出现」的原因。
2. **播放窗 mini 模式被持久化**：客户端把 `PLAYER_WINDOW_MODE=mini` 存在设置里；上次会话若是
   mini（或异常退出没清），冷启动预创建播放窗就按 **mini 尺寸/位置** 创建 → 白壳正好是「左上角小窗」。
   点视频用的还是这个窗，点「恢复」走客户端自己的 unmini。

**修复（两处）**：
- ArkTS `AppWindowAdapter.shouldStartupShow`（tag `fix(win-show-early v4)`）：主窗开屏就绪
  （`splashReady`）前一律 `STARTUP_HIDE`；0 尺寸窗口也不早显；开屏后用户拉起的窗口仍保留“先出壳”。
- `main/app.js` `createOrFocusPlayerWindow`（tag `fix(mini-stale v1)`）：冷启动预创建
  （`O=false` 且无 `openPlayerParams`）不沿用遗留 mini 模式，并顺手清掉持久化值；用户主动开视频/点小窗不受影响。

另外按主人要求加了 **一键日志导出脚本** `tools/gather-logs.sh`（见 §2）。

---

## §1 冷启动白色小窗 · 证据链

### 代码路径（逐层核对）

客户端 `createOrFocusPlayerWindow(O=false)`（冷启动预创建）：
- `S = storeService.getIsMiniPlayerWindow()` → 读 `PLAYER_WINDOW_MODE === 'mini'`；
- `T = S ? miniPlayerState : playerWindowState` → 决定 BrowserWindow 的 `x/y/width/height` 和最小尺寸；
- `new BrowserWindow({show:false, ...})`，并**只在 `O=true`（用户拉起）时**注册 `ready-to-show → show`；
- 所以预创建窗本该 **一直隐藏**，等用户点视频。

我们的 `AppWindowAdapter.shouldStartupShow`（11-06 的 `win-show-early v3`）：
```ts
const elapsed = Date.now() - this.adapterStartAt;   // 从适配器创建算起
if (!this.firstNonMainSeen) {
  this.firstNonMainSeen = true;
  if (elapsed < 15000) return false;                 // 15s 内：视为预创建，保持隐藏
}
return true;                                          // 15s 后：视为用户拉起，STARTUP_SHOW
```
→ 冷启动一旦超过 15s，预创建窗被 `STARTUP_SHOW`：系统先画 `startWindowBackgroundColor` 的壳
（浅色主题就是纯白），页面还没加载；如果 `mini` 状态还在，壳就是 mini 尺寸/位置（左上角）。
这正好复现主人描述的现象。

### 修复 1：开屏门禁（ArkTS）

`AppWindowAdapter.shouldStartupShow` 新增（`fix(win-show-early v4, 2026-11-27)`）：
```ts
if (AppStorage.get<boolean>('splashReady') !== true) {
  this.firstNonMainSeen = true;   // 启动期第一个非主窗（预创建/深链）
  return false;                   // 开屏前一律 STARTUP_HIDE
}
if (param.bounds.width <= 0 || param.bounds.height <= 0) return false;
```
- `splashReady` 由主窗 preload 上报 `event=splash` → `MediaSessionAdapter` 写 AppStorage
  （11-06 日志实测：主窗 22:03:22.8 置位，播放窗预创建 22:03:21.5 —— **预创建发生在开屏前**，门禁必命中）。
- 开屏后用户拉起的窗口：`firstNonMainSeen` 已置位，直接走原有“先出壳”逻辑，不丢体验。
- 若 `splashReady` 因异常永远不来：窗口保持隐藏，客户端自己的 `ready-to-show → show` 仍会显示
  （只是没有“提前 1s 出壳”的优化，不会坏功能）。

### 修复 2：mini 状态不跨冷启动（app.js）

`createOrFocusPlayerWindow` 预创建分支：
```js
let S = storeService.getIsMiniPlayerWindow();
/* fix(mini-stale v1) */
if (S && !O && !R) { storeService.setIsMiniPlayerWindow(false); S = false; }
const T = S ? miniPlayerState : playerWindowState;
```
- `O` = 用户拉起；`R` = `openPlayerParams`（待打开的视频参数）；预创建两者都为空 → 清掉遗留 mini。
- 用户主动点「小窗播放」仍走客户端 `miniPlayerWindow()`，功能不变；只是**不会**把上次会话的
  mini 状态带进下一次冷启动。

### 实机判据（主人走查时看这几行）

| 场景 | 期望日志 | 说明 |
|---|---|---|
| 冷启动 | `boot-early-show: splash not ready, keep window hidden, id=browser3 (t+...)` | 新门禁命中；**不应**再有 `show window early` |
| 冷启动 | `player-create: params=null ...` 之后没有 `Mini player window!` | 预创建窗保持隐藏；mini 状态被清 |
| 点视频 | 正常 `player-emit: ...` / 播放窗出现内容 | 窗口复用，页面已加载 |
| 若仍白窗 | 回传 `boot-early-show` / `player-create` / `Mini player window!` / `showWindow` 四类行 | 见 §5 日志脚本 |

---

## §2 一键日志导出（主人要的 Motrix 同款）

新增 `tools/gather-logs.sh`（参考 Motrix `scripts/gather-logs.sh`）：

```bash
# 在**用户自己的系统终端**里跑（hdc 需要用户域/USB 权限；DSH 沙箱里连不上设备）
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
sh tools/gather-logs.sh
# 输出：logs/export-<时间戳>/ + 同名 .tar.gz
```

采集：
1. `devecocli log --bundle-name com.bilibili.ohos_electron --tail 40000`（失败退回 `hdc shell hilog -x`）；
2. Electron `logs/main.log`（electron-log）+ 轮转文件；
3. `.runtime` / `bilibili-flags.conf` / `bridge_port.txt` / `logs`、`player` 目录清单；
4. 设备型号/系统版本 + 构建源 asar md5（日志“身份”第一行）；
5. 可选 `TAIL=`、`HDC=`、`DEVECO_CLI=` 覆盖。

> 复现冷启动白窗时：**看到小窗后立刻跑**（hilog 还留着启动段）。
> 若只要启动段，发 `hilog-bilibili.txt` / `hilog-full.txt` 即可。

---

## §3 全篇复查（本轮独立于主对话）

### 3.1 已确认健康 / 非缺陷

| 项 | 结论 | 依据 |
|---|---|---|
| `SetWindowType: permission denied!` | **不是我们的** | 全库 268 条，最早 10-15，**早于** `boot-early-show`（11-06）；ArkTS 全量无 `setWindowType` 调用 → libelectron/WMS 侧 |
| `JsStatusbarManager: not have subMenuItems` | 系统对**平铺**菜单项的 E 级提示 | 我们的 `transformMenuItem` 只在 `submenu.length > 0` 时才设子菜单；托盘功能实测正常，非缺陷 |
| `getCurrentInstanceKey ... Multi-instance is not supported` | 系统状态栏单实例限制 | 分身托盘只能显示一个，属系统语义（HANDOFF §9.1 已登记） |
| `uncaughtException` / `TypeError` | 11-06 12:06 后归零 | 最新日志无；C2 结案 |
| `perr`（页面资源错误） | 全库仅 3 条，全是 B2 的 `core.js?token=undefined` | 第一轮已修（APP_HASH_CODE） |
| `close-watchdog` / `live-center-skip` / `poll degraded` | 全库 0 | 正常 |
| `LoadFromTypeface` / `mouseTransform is invalid` / `PERF_SERVICE` | 系统/内核噪音 | 与 App 逻辑无关 |

### 3.2 复查发现、但本轮**未改**的项（附风险/建议）

| 项 | 风险 | 建议 |
|---|---|---|
| `ShareMetaService.prefetch` 失败无退避 | 页面 5s 心跳会每 5s 重试失败的 view/card/live 接口（审计 §P1） | 加 per-key 30s 负缓存；下轮做（本轮未改，避免扩大验证面） |
| `fix(live-mini)` 的 `workArea` 取不到时硬编码 `3120×1961` | 仅极端情况（屏幕 API 失败）位置偏 | 可改为 `display.getDefaultDisplaySync()` 兜底 |
| `ShareMetaService.winRects` 只增不减 | 窗口 id 数量级小，长会话才显现 | 与 B7 同类，后续顺手加窗口销毁清理 |
| `fix(boot-smooth)` 15s 几何锁 | 启动期主窗 setBounds 被丢弃（主人已接受） | 保留 |
| 托盘菜单仍靠中文 label | 上游改文案会失效（B9 已改成 error 级可见） | 根治需 ArkTS 按语义构造，工作量大 |
| `win-show-early` 的“15s”本身 | 本轮加了 `splashReady` 门禁，15s 只作兜底 | 保留 |

### 3.3 第一轮 B1–B9 状态（供对照）

B1 托盘 ≤24vp ✅、B2 APP_HASH_CODE/撤绕行 ✅、B3 下载通知端口+keepalive ✅、B4 端口文件 IPC ✅、
B5 空 URI 日志 ✅、B6 不改（libelectron）⏸、B7 资源表封顶 ✅、B8 close-scope 兜底 ✅、B9 托盘失效 error ✅。
本轮新增：`win-show-early v4`、`mini-stale v1`、`gather-logs.sh`。

---

## §4 本机验证

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
unset NODE_OPTIONS
python3 tools/verify_patches.py --expect-md5 8c61fd69      # ✅ 50/50
python3 tools/verify_hap.py --expect-md5 8c61fd69          # ✅ 一致
```

| 项 | 值 |
|---|---|
| asar | `8c61fd6914d08d6cbc5c10cf92aa9b39` / 77,790,779B |
| preload | 164,386B（header 61,267 + snippet 103,119；本轮未动） |
| `verify_patches` | **50/50**（49 + mini-stale） |
| 构建 | `devecocli build --product default --build-mode debug` → **BUILD SUCCESSFUL**，0 ERROR |
| HAP | 17:38 / 314,994,320B；包内 asar 一致；`fix(mini-stale v1)` 已回读确认 |
| 上游比对 | 仅 7 个补丁文件不同（index.js / main/app.js / preload / render 4） |
| 备份 | 改前 `bak-4c35829f`；第一轮 `bak-005f9656`；`AppWindowAdapter.ets.bak-20261127b` |

---

## §5 实机走查

> 前提：`python3 tools/verify_hap.py --expect-md5 8c61fd69` 确认装的是这份 HAP。

| # | 操作 | 通过判据 |
|---|---|---|
| V0 | **冷启动**（最好先用过 mini 播放再冷启） | **不再**出现左上角白色小窗；日志有 `boot-early-show: splash not ready...`；无 `show window early`；无启动期 `Mini player window!` |
| V1 | 点任意视频 | 正常在播放窗播放（普通尺寸，不是 mini）；日志 `player-emit` 正常 |
| V2 | 手动点「小窗播放」 | mini 功能仍正常；点「恢复」回到普通窗 |
| V3 | 托盘 | 图标不再有 `E JsStatusbarManager: size ... exceeds`；菜单 10 项 + 2 分隔线正常 |
| V4 | 下载 / 分身下载 | 通知正常；分身日志 `probe=bridgeport src=ipc` 端口不同 |
| V5 | 关窗 / 全屏关窗 | 与之前一致（本轮未动 close-owner，仅 B8 兜底） |
| V6 | 若 V0 仍白窗 | 立刻跑 `sh tools/gather-logs.sh`，把 tar.gz 发回 |

---

## §6 回滚

```bash
# 冷启动修复前（第一轮定稿 4c35829f）
cp tools/backups/app.asar.bak-4c35829f \
   codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar
# ArkTS（v4 门禁之前）
cp tools/backups/AppWindowAdapter.ets.bak-20261127b \
   codes/bilibili-electron-HarmonyOS/web_engine/src/main/ets/adapter/AppWindowAdapter.ets
# 完全回到第一轮之前
cp tools/backups/app.asar.bak-005f9656 ...
```

> 回滚后重跑 `verify_patches --expect-md5 4c35829f`（49/49）并重建 HAP。

---

## §7 文档更新

- `tools/README.md`：新增 `gather-logs.sh` 段；当前基线/项数更新为 `8c61fd69` / 50。
- `share/README.md`：当前状态块 → `8c61fd69` / HAP 17:38 / 50/50；待办写入冷启动走查。
- `.workbuddy/memory/MEMORY.md` §五：基线 + 本轮修复。
- `.workbuddy/memory/2026-11-27.md`：追加本轮日志。
- 交接文档顶部横幅更新为 `8c61fd69`。
---

## §8 19:45 日志复核（主人导出 `logs/export-20261127-194446`）

### 8.1 身份与状态

- `asar-md5.txt` = **`8c61fd69`** → 主人装的是本轮 HAP，身份正确。
- `bridge_port.txt` = `23333 / 0` → 主应用端口发现正常（B4）。
- `player/core.js` = 10,097,253B（19:28）→ 实验播放器存在，B2 的官方 URL 分支有素材。
- `device-info`：MOR-M1 / OpenHarmony 7.0.0.109 / API 26。
- `hilog-bilibili.txt` 只有 16 行 W/E 系统日志（NETSTACK/WMSEvent/Ace/JsEnv），
  **没有应用 info 级启动日志**；`main.log` 因沙箱权限 `Permission denied` 没拉到。
  → 这份日志无法用于证明冷启动修复，但也没有任何应用级错误（无 `uncaughtException`、无 B1 图标超限、无 SetWindowType）。
  原因与修法见 8.3。

### 8.2 新发现：分享缩略图 555 个 / 52.4MB 从不清理（已修）

导出 manifest 里 `haps/electron/files/` 有 **555 个 `share_*.jpg`，合计 54,988,310B ≈ 52.4MB**
（最早 10-18，最近 11-26）——`ShareMetaService.downloadThumb` 落盘后从不删除。

**修复**（`ShareMetaService.ets`，tag `fix(share-thumb-cleanup v1)`）：
- 新增 `cleanupThumbs()`：只认 `filesDir/share_*.jpg`，按 mtime 保留最新 **20 张**，其余 `unlinkSync`；
- `init()` 延迟 2s 清一次（下次启动自动把 555 张清到 20 张）；每次新缩略图落盘后再清一次；
- 只删自己命名的文件，异常只 warn，不影响分享主流程。

### 8.3 日志脚本 v1 的缺陷（已修）

v1 的 `devecocli log` 没加 `--level`，只拿到最后 16 行 W/E 系统日志，应用 `I` 级启动日志全丢；
且 devecocli 有非空输出时不会跑 `hdc shell hilog -x` 全量兜底。

**修复**（`tools/gather-logs.sh` v2）：
- 先无条件 `hdc shell "hilog -x"` → `hilog-full.txt`（全量安全网）；
- `devecocli log --bundle-name ... --level D --tail ...` → `hilog-bilibili.txt`；
- 若过滤结果里没有 `WebEngine/PlayerService/[Index]/MediaSession`，显式 warn 提示看 full。

### 8.4 本轮新增 HAP

- **19:48 / 314,996,145B**（asar 仍 `8c61fd69`，`verify_patches` 50/50，`verify_hap` 一致）。
- 包含：冷启动修复（17:38 那版）+ **缩略图清理**（19:48 新增）。
- 主人下次安装后：启动 2s 会自动清掉 555 张旧图（保留 20 张），可在 `haps/electron/files` 目录核对。
- 若还想要“冷启动证明”：装 19:48 版 → 冷启动 → 立刻 `sh tools/gather-logs.sh`（v2 会带 full hilog + info 级）。

### 8.5 给上游更新对话的交接

- 基线：**asar `8c61fd69`** / HAP 19:48 / `verify_patches` **50/50**；上游原始包比对仅 7 个补丁文件。
- 补丁：B1–B9（第一轮）+ `win-show-early v4` / `mini-stale v1`（冷启动）+ `share-thumb-cleanup v1`（本轮）。
- 剩余 P2（未改）：`ShareMetaService.prefetch` 失败退避、`live-mini` 的 3120×1961 兜底、`winRects` 清理、
  `boot-smooth` 15s 几何锁、托盘中文 label 依赖。
- 工具：`tools/gather-logs.sh`（v2，用户系统终端跑）、`tools/verify_patches.py`（50 项）、`tools/verify_hap.py`。
