# 交接 · 第一轮 bug 排查结果 → 修复对话

> 🟥 **历史快照（截至 2026-11-27（基线 8c61fd69 / 50 项））**
> 本文件**不再是状态源**，其中的基线 md5 / verify 项数 / 文件大小**全部过期**。
> 当前状态 → [`../docs/STATUS.md`](../docs/STATUS.md)　经验与坑 → [`../docs/PLAYBOOK.md`](../docs/PLAYBOOK.md)
> 架构、根因分析、SOP **仍然有效**，可当一手证据使用。

> **执行结果（2026-11-27 19:55，bugfix 对话）**：B1–B9 已按本文件修完；asar 从 `005f9656` → **`4c35829f`**（49/49），HAP 16:29 已重建并核验。**17:38 第二轮**修了主人实报的「冷启动白色小窗」（`win-show-early v4` + `mini-stale v1`，基线 **`8c61fd69` / 50/50**），新增 `tools/gather-logs.sh`；**19:48** 又按主人导出日志补了 `share-thumb-cleanup v1`（555 张/52.4MB → 20 张）与日志脚本 v2。HAP 19:48 / 314,996,145B。详见 `REPORT-BUGFIX2-2026-11-27.md`（含 §8 日志复核与上游交接要点）。本文件保留为“修复前排查快照”，其中 B1 的“72×72”建议已在本机证伪（density 1.8 下仍超 24vp，实际取 42px）。

> **交付人**：dsh（主对话 / 统筹线，负责上游跟进与全局协调）
> **接任人**：bug 修复对话（新建）
> **时间**：2026-11-27 16:4x
> **本轮性质**：**只读排查，未改一行代码、未动 asar**。
> **基线**：asar `005f9656`（77,784,867B / 7839 文件 / 11-11 12:21）；`verify_patches` **46/46**；HAP 内 asar 与构建源一致。
> **排查依据**：`logs/` 全量 130 份 hilog（260MB）+ 7 个补丁文件与 ArkTS 源码精读。**所有结论都有日志行号或代码位置，不猜。**

---

## §0 主人的两条硬指令（优先级最高，先读）

1. 🔴 **上游修过的，优先用上游方案；上游没有对应方案的，才自己打补丁。**
   原话大意：看到上游有针对我们 bug 的修复，之前是打补丁，现在上游修复了的话，如果合适就用上游的方案，上游没有对应方案的话再自行打补丁。
   → 落到本轮的 B2（播放器 core.js）：**上游 v1.20.0-2 已经修了根因**，能迁就迁，不要在旧绕行方案上继续加码。
2. 🔴 **这一轮是稳定性优先，不为了功能性追上游。** 上游跟进由主对话统一负责，**你不要自行升级 asar 基线 / 换上游包**。

---

## §1 你接手后的任务顺序

| 步 | 做什么 | 产出 |
|---|---|---|
| 1 | 读 §2「已结案」——**这 4 项不要再查**，否则浪费一轮 | — |
| 2 | 按 §3 的 B1→B9 修（P1 先做） | 改 asar / ArkTS |
| 3 | 每改一项：备份 → `verify_patches`（改前 46/46，改后必须仍 46/46）→ `node --check` → 同步磁盘副本 | — |
| 4 | 请主人构建 + `verify_hap.py` 核验 + 实机走查（**本机沙箱内无 hdc，装机和抓日志只能主人做**） | HAP + hilog |
| 5 | 你的第二轮：自己再全面查一遍（重点补 §4「拿不到证据」的 8 项），再修 | 第二轮报告 |

> 没有任何一项能在沙箱里「装上去验」。凡是需要实机结论的，**写清爽查清单交给主人**，别假装验过。

---

## §2 已结案 · 不要重复排查

| # | 项 | 结论 | 证据 |
|---|---|---|---|
| C1 | **「上一个/下一集」按键注入** | ✅ **已实测通过**。10-18、11-06 各一份日志共 36 次 `via=keyinj`；11-06 10:30:49→51→54 连续 `page=6 cmd=next` → `page=7 cmd=prev` → `page=6 cmd=next`，**上一集真的切回去了** | `logs/This PC-1793932741-hilog.txt` 10:30:49.338 / 10:30:51.907 / 10:30:54.291 |
| C2 | 主进程 `uncaughtException` 三连 | ✅ **已修，11-06 12:05 后全库归零**。① `workingSetSize`（`perf(metric-null-guard)`）② `spawn .../resfile/electron ENOENT`（`fix(sysfp-fork-err)`，现在只打 `system-fp fork failed, ignored`，13 次）③ `Object has been destroyed`（11-04 后无） | 最后一条异常 `This PC-1793938067-hilog.txt` 12:05:05 / 12:06:37；修复生效见 `This PC-1793954852-hilog.txt` 16:45:52.945 |
| C3 | `boot-early-show ... (t+8371687ms)` | ❌ **不是 bug**。`shouldStartupShow` 语义是「启动后的**第一个**非主窗」：2.3h 后用户点开窗口 → elapsed≥15s → 正常走 `STARTUP_SHOW`。时间值只是「距适配器创建」，不是启动期误判 | `AppWindowAdapter.ets:67-86` + 日志 14:52:21 |
| C4 | 托盘「投稿」点击崩溃 | ✅ **已被 `fix(tray-menu2)` 绕开**。11-06 12:06:37 `menuCode: 38` 点击 → `TypeError: this.openUploadWindow is not a function`（栈 `at click app.js:1:387995`）；12:25 改版后现役托盘模板 **10 项**里已无该调用 | `This PC-1793938067-hilog.txt` 12:06:37 |

> 顺带纠正三处**文档错误**（主对话已修）：`upstream-handoff.md` 曾写「上游最新 v1.20.0-1、已追平」与 preload 尺寸 55,695+78,079；交接文档曾写「`keyinj` 全库 0 次」。**以本节为准。**

---

## §3 要修的 bug 清单（按优先级）

### B1 [P1 · 视觉] 托盘图标 96×96 超出系统上限，被拒收

**现象**：每次会话 3-5 条 `E JsStatusbarManager: The size of the pixelmap exceeds the limit.`，紧跟在 `tray icon loaded: tray_white 96x96` 之后。

**证据**：
```
11-06 22:03:17.266  statusBar --> tray icon loaded: tray_white 96x96
11-06 22:03:17.268  statusBar --> tray icon loaded: tray_black 96x96
11-06 22:03:17.269  statusBar --> tray hd icon ready (96x96 white+black)
11-06 22:03:17.269  A05107/usbarManager E  JsStatusbarManager: The size of the pixelmap exceeds the limit.
```
（`logs/This PC-1793973878-hilog.txt`；11-05 起每份日志都有）

**官方依据**（本地离线文档，API 26）：`StatusBarIcon.white/black` —— **「建议使用 24vp * 24vp 的图片」**。
docId：`API参考/基础功能/Desktop_Extension_Kit_桌面拓展服务/ArkTS_API/statusBarManager_状态栏管理服务/statusbar-extension-manager`

**代码位置**：`web_engine/src/main/ets/adapter/StatusBarManager.ets`
- `loadTrayIcon()` L96-123：直接把 `resources/icons` 烘好的 96×96 PNG 解码成 PixelMap
- `SetImage()` L126-169：优先用这张高清图
- 资源：`$r('app.media.tray_white')` / `tray_black`（由 `tools/png2tray.py` 生成）

**修法建议**（二选一，别都做）：
1. 保留高清源，加载后 `pm.scale()` 到 24vp×当前 density（2in1 常见 3.25x ≈ 78px，保守取 72×72）；
2. 直接重烘 72×72（`tools/png2tray.py` 改目标尺寸），系统还会再缩到 24vp。
> 注意：`tray_white` 是**纯白单色遮罩**，缩放丢 alpha 会出锯齿；用 `image.PixelMap` 的 `scale` 比重新编码安全。

**验收**：日志中 `The size of the pixelmap exceeds the limit` **归零**，且托盘图标观感不发糊。

---

### B2 [P1 · 功能性 · 走上游方案] 播放器 `core.js` 根因：`token=undefined`

**现象（日志铁证）**：
```
11-06 17:16:23.553  probe event: event=perr ... 
   res=SCRIPT:http://localhost:22331/player/core.js?id=17&token=undefined
```
（`logs/This PC-1793956642-hilog.txt`；11-06 17:16 三次）

**这意味着**：客户端拼出来的播放器内核地址带 `token=undefined` → `core.js` 加载失败 → 播放页白屏。我们的 `fix(player-core-url)`（`main/app.js`）是**绕行**：拦掉坏 URL，固定返回内置 `./assets/lib/core.js?v=BUILD_CODE`。日志里 17:22 之后全是 `player-info: use bundled core.js (skip broken local url)`，说明**补丁一直在生效**。

**上游状态**：`msojocs/bilibili-linux` **v1.20.0-2 已修根因**：
`5dbaed5d fix: 设置 global.APP_HASH_CODE，修复播放器黑屏 (core.js token=undefined)`（2026-11-04）
改动文件：`src/inject/common/electron-tool.ts`(+20) / `src/globals.d.ts`(+9)。我们停在 v1.20.0-1，**没有这段**。

**按主人指令处理**：
- ✅ **优先**：把上游那段 `APP_HASH_CODE` 赋值（含 `globals.d.ts` 的声明）**backport 到我们的 `index.js`**（该逻辑最终落在 asar `index.js`/主进程注入层），验证 `player/core.js?id=..&token=<hash>` 正常后，**撤掉 `fix(player-core-url)`**。
  - 撤前必须确认：撤掉后播放页**不白屏**（这正是当年白屏的根因）。
  - `verify_patches.py` 里 `player-core-url 固定内置内核` 那条断言要同步删掉/改判据，别只删代码让自检红。
- ❌ 不要在旧绕行上继续加码（比如再堵一个 URL 变体）。

**取上游代码**：`curl -s "https://api.github.com/repos/msojocs/bilibili-linux/compare/v1.20.0-1...v1.20.0-3"`；或直接下 `bilibili-asar-v1.20.0-3.tar.gz` 看编译产物（59.8MiB）。**只读参考，不要换我们的基线包**（那是主对话的事）。

---

### B3 [P1 · 分部功能] 下载通知在「应用分身」下端口错位 + 每 500ms 新建 TCP

**两个问题，同一段代码**：`main/app.js` 的 `emitDownloadProgressChange`（`feat(dlnotify-v2)` 块，搜索 `__dlNtAtMap`）：

```js
var _dq = _dh.request({"host":"127.0.0.1","port":23333,   // ← 硬编码
                       "path":"/download/progress","method":"POST",
                       "agent":false, ...});              // ← 每包新建 TCP
```

**问题 1（分身串台）**：ArkTS 服务端端口是 **`23333 + appIndex * 10`**
（`MediaSessionAdapter.ets:79-81, 1182`：`APPCLONE_PORT_STEP=10`、`basePort = LISTEN_PORT + appIndex*STEP`）。
preload 侧做了四级端口发现（env → 文件 → /proc → 默认），**但主进程这段没做**。
→ 分身（appIndex≥1）的下载进度会打到 **23333（主实例）**：主实例收到别人的进度，或者主实例没开就石沉大海。

**问题 2（性能）**：`agent:false` = 每个进度包一条新 TCP（500ms/任务节流），与 perf-v10 辛苦做的 keep-alive **方向相反**。审计 11-05 已提（`补丁审计-2026-11-05.md` §7），至今未改。

**修法建议**：
- 端口：主进程复用和 preload 一样的发现链，**最省事的是读同一份落盘文件**（见 B4 的路径问题，先修 B4）。
- 连接：改用共享 `http.Agent({keepAlive:true})`（主进程里建一个模块级 Agent 即可），或直接复用现有 23333 连接池。
- 顺手：`console.log("[dlnotify] http sent ...")` 每次进度都打，建议降级到 debug 或加开关（现在 `DL_PROBE=false` 只关了 ArkTS 侧探针）。

**验收**：分身下载 → 只有该分身弹通知；主进程日志里 `[dlnotify] http sent` 显著减少（或关掉）。

---

### B4 [P2 · 分部功能] preload 的端口发现「文件」那级可能永远读不到

**事实对照**：
| 侧 | 写/读的路径 |
|---|---|
| ArkTS（写） | `context.filesDir + '/bridge_port.txt'`（`MediaSessionAdapter.ets:81, 1233-1238`，内容 = 端口 + appIndex 两行） |
| preload（读） | `app.getPath('userData') + '/bridge_port.txt'`，其次 `app.getPath('temp')`（`media-bridge-snippet.js` 的 `PORT_INFO` S2 段） |

`filesDir` 与 Electron 的 `userData` **是不是同一目录，没有任何证据**。若不是，S2 恒失效，只能靠 S3（`/proc/self/cmdline|cgroup|maps` 里正则 `/appclone[_-]?(\d+)/`、`/\/base\/[^\/]+\/(\d+)\//`）——而 S3 是否命中也没验过。

**风险**：两个分身都回退到 23333 → **播控/碰一碰串台**（这是 appclone 设计时明确要防的事）。

**修法建议**：把落盘路径统一。最小改动是让 ArkTS 额外写一份到 preload 真能读到的地方（或让 preload 读 `filesDir` 的绝对路径，通过 `BILI_BRIDGE_PORT_FILE` 环境变量/启动参数注入最稳）。

**怎么验（实机）**：日志里 `probe event: event=bridgeport` 应出现，且两个分身的 `port` 不同、`src=file`；同时 ArkTS 侧有 `bridge port persisted: <path> -> <port>` 与 `app clone: index=N basePort=M`。**对照这两行就能一眼看出 S2 是否命中。**

---

### B5 [P2 · 噪音] `No URI required to act` 刷 E 级日志

44 次 / 11-06 会话：`tag: PermissionManagerAdapter --> No URI required to act`（E 级）。
多半是上游某些权限调用本就不带 URI，我方适配器把它当错误打。
**修法**：确认是预期分支后降为 `warn/debug`，或加去重（同 code 只打首条）。

---

### B6 [P2 · 归属待定] `SetWindowType: permission denied!`

59 次 / 会话（`C04200/.../WMS E`）。系统 WMS 侧拒绝，**不是我们直接调用的 API**，怀疑与 `STARTUP_SHOW` 建窗时的窗口类型有关。
**先定性再动手**：对比「有/无 `boot-early-show` 的会话」次数是否变化；不要因为一条系统日志就改窗口类型逻辑。
（据「不画蛇添足」：没有证据不改。）

---

### B7 [P2 · 长期] 资源表只增不减（11-05 审计 §14 至今未修）

`MediaSessionAdapter.ets`：`dlNotifyIds / dlLastPct / dlFinished`；
`ShareMetaService.ets`：`shortLinks`；
`AppWindowAdapter.ets`：`framelessWindows / windowCreatedAt / lastShowAt / pageReady_*`。
量级小（窗口数/下载数/页面数），长会话 + 多窗口才显现。
**修法**：给每张表加个上限或按时间淘汰（窗口销毁时顺手删）。

---

### B8 [P2 · 健壮性] `close-scope` 取消系统终止但没有超时兜底（审计 §13 未修）

`WebAbility.ets:705-724`：非主窗一律 `return true` 取消系统级终止，把关闭交给 Electron。
若渲染进程卡死、没人处理 `window/willClose` → 窗口既关不掉也点不动。
**修法**：返回 true 后起 3-5s 兜底，超时走 `terminateSelf`。

---

### B9 [P2 · 可维护性] 托盘补丁靠中文 label 猜位置（审计 §10 未修）

`index.js` 的 `Menu.buildFromTemplate` 包装里靠 `"设置"` / `"退出应用"` 字面量识别。
语言切换 / 上游改文案 → **静默失效**。现在只有 `fix(tray-warn v1)` 打一行告警。
**建议**：至少把「未命中托盘菜单」的 warn 从每会话一次改成显式错误；根治需要状态栏菜单改由 ArkTS 侧按语义构造（工作量大，单独排期）。

**顺带一个文档对不上**：交接文档写「托盘 12 项菜单」，现役 `main/app.js` 模板实测是 **10 项 + 2 个 separator**（播放/暂停、小窗播放、静音、首页、动态、历史记录、稍后再看、个人主页、设置、官网）。修的时候顺手把文档改准。

---

## §4 拿不到证据的部分（你第二轮的重点）

⚠️ **`logs/` 里最新日志只到 11-06 22:04。11-08/11-09/11-11 落盘的东西（灰罩、分身、广告屏蔽、主题四 bug）一份日志都没有。**
所以下面这些**只能靠实机验证**，请不要凭代码猜「已修好」：

| # | 项 | 需要的判据 |
|---|---|---|
| 1 | `fix(renderlimit v1)` 定位兜底 | 长番剧从第 50 集打开，侧栏自动定位到当前集。**代码已核对**：`Math.max(25,(N.value||0)+5)` 写法正确（`player.91b34bf1.js` @413190） |
| 2 | `perf(n26/n27-fix)` | 拖动/缩放播放窗、系统浮窗是否顺滑。**代码已核对**：`getWindowProperties()` 已挪进 `emitWindowSize`（`WebAbility.ets:241-255`），确认修好 |
| 3 | `fix(live-center v3.1)` | 直播窗居中；5s 内拖动不被抢回；`live-center-skip` 不泛滥。**代码已核对**：4px 死区 + `LIVE_CENTER_MAX_FIX=4` |
| 4 | `feat(appclone)` 数据隔离 | `probe event: event=paths` 上报的 `ud=` 在两个分身里**必须不同**；相同 = Cookie 打架，要 `app.setPath('userData', ...)` 加后缀 |
| 5 | `feat(appclone)` 端口隔离 | 见 B3/B4 |
| 6 | `fix(video-loading-hide)` | 切 P / 起播不再整片灰白 |
| 7 | `feat(quickbar)` Dock 进度条 | 播放时有进度；关窗 ~14s 内消失 |
| 8 | 主题四 bug | 切主题不闪回、`SystemTheme` 跟随系统、三键颜色随主题 |

**注意**：`probe=paths` 这个事件名在源码里是 `probe('paths', diag)`（上报 `ud=&tp=&home=`），日志里查 `event=paths`。

---

## §5 纪律与红线（违反会被追责）

1. 🔴 **git 只有一个上游 commit，我们全部改动未提交**。**绝对不要** `git checkout .` / `git reset --hard` / `git clean -fd` —— 会一次性抹掉两个月的工作。
2. 🔴 **基线唯一 `005f9656`**。任何 md5 先 `md5sum` 对账。改前/改后都必须 `python3 tools/verify_patches.py --expect-md5 005f9656` **46/46**（改完条目数应随补丁增减，别让它红）。
3. 🔴 **不画蛇添足**：没有证据不改；只改被日志/代码证实的错误路径；正常路径（全屏、退出确认框、托盘、动画）一律不动；拿不准就保留原行为，改完要说清「不修会坏在哪」。
4. 🔴 **先复现，再决定**：删任何「丑」补丁前，先复现它当年修的 bug。
5. 🔴 **API 以 API 26 官方文档/d.ts 为准**（`~/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/*.d.ts`；离线文档检索见下方「环境」）。
6. **构建源目录禁止 `.bak`**（会整目录进 HAP，曾多带 72MB）；备份放 `tools/backups/`。
7. **改 preload 必须增量**：`bili-preload.js = tools/preload_header.bin(61,267B) + media-bridge-snippet.js(101,610B) = 162,877B`，改完还要同步磁盘副本 `app/main/assets/bili-preload.js`。
8. **注释即证据**：每处改动 `// fix(tag): 原因/现象`，tag 可 grep 溯源。
9. **一次只一条线动 asar**；改完更新 `share/README.md` 当前状态块 + `tools/README.md` 备份链 + 当日日志。

---

## §6 环境与命令速查

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
unset NODE_OPTIONS          # 必做：沙箱 node shim 会污染 hvigor / node --check

# 自检（改前改后都跑）
python3 tools/verify_patches.py --expect-md5 005f9656
python3 tools/verify_hap.py

# 只读看 asar
python3 tools/read_asar.py <asar> ls render/assets
python3 tools/read_asar.py <asar> cat <内部路径> <输出文件>

# 改 asar 单文件（自动备份 + 全量校验）
python3 tools/patch_asar.py app.asar <内部路径> <新文件> [--dry-run]

# 语法（node 用 harmonybrew 的；文档里写的 el1/bundle/.../node 在本机已不存在）
node --check <file>

# 上游对照（只读）
curl -s "https://api.github.com/repos/msojocs/bilibili-linux/compare/v1.20.0-1...v1.20.0-3"
```

**本机能做 / 不能做**：
- ✅ 改 asar、跑自检、`node --check`、离线查 HarmonyOS 文档
- ✅ **可能能自己构建 HAP**：`node ~/.harmonybrew/lib/node_modules/@deveco/deveco-code/node_modules/@deveco/deveco-cli/cli.js build`（签名材料齐全，**端到端未验证**，主对话下轮会验）
- ❌ **`hdc` 在沙箱内起不来**（无 USB/无密钥/UDS 无权限）→ **装机和抓日志只能请主人做**

**离线查文档**（比 web 搜索准，与 SDK 版本对应）：
```bash
CLI=~/.harmonybrew/lib/node_modules/@deveco/deveco-code/node_modules/@deveco/deveco-cli/cli.js
node "$CLI" docs search "<关键词>" --limit 5
node "$CLI" docs read "<docId>"
```

**本机坑（踩过多次）**：
- `grep "a\|b"` 会静默漏报 → **一律拆成单关键词**或用 Python `open+find`
- 大文件比对禁用 `SequenceMatcher`（O(n²)）→ 用「公共前缀+公共后缀」
- hmdfs 不支持 chmod / 硬链接 / flock；`rm` 被 safe-bin 拦 → 用 Python
- 写盘后必须回读验证（`getcwd` 偶发报错但回执仍正确）

---

## §7 关键文件指针

| 内容 | 路径 |
|---|---|
| 总交接（架构/补丁体系/功能台账/SOP） | `HANDOFF-DSH-2026-11-27.md` |
| 项目长期记忆（3000 字上限，新对话自动注入） | `.workbuddy/memory/MEMORY.md` |
| 往期审计（15 条 P0/P1/P2，B7/B8/B9 出自这里） | `.workbuddy/memory/topics/补丁审计-2026-11-05.md` |
| 删补丁前必读（删除会破坏什么） | `.workbuddy/memory/topics/补丁归属与排查交接-2026-11-05.md` |
| 广告屏蔽唯一真相源 | `.workbuddy/memory/topics/adblock-2026-11-10.md` |
| 构建后验证清单 | `.workbuddy/memory/topics/构建后验证清单-2026-11-05.md`（注意其 md5 已过期，以本文件基线为准） |
| 权威工程 | `codes/bilibili-electron-HarmonyOS/` |
| asar 与磁盘副本 | `.../web_engine/src/main/resources/resfile/resources/{app.asar, app/}` |
| 补丁文件（只会碰这 7 个） | `index.js` · `main/app.js` · `main/assets/bili-preload.js` · `render/index.html` · `render/assets/index.<hash>.js` · `player.<hash>.js` · `player.<hash>.css` |

---

## §8 一句话给主人

第一轮排查把「以为没验过的」验掉了（**「上一个」其实早就通了**）、把「以为还在崩的」排掉了（主进程 `uncaughtException` 12:05 后归零）、并定位到 **4 个真问题**：
托盘图标被系统拒收（B1）、播放器根因该走上游（B2）、分身下载通知端口错位（B3/B4）。
按稳定性优先，建议修复顺序 **B1 → B2 → B3/B4 → B5**，其余 P2 见机行事。

> —— dsh（主对话），2026-11-27