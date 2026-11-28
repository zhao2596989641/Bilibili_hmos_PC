# 第一轮 bug 修复报告 · B1–B9

> **执行人**：bug 修复对话（接 `HANDOFF-BUGFIX-2026-11-27.md`）
> **时间**：2026-11-27 16:1x–16:3x
> **基线**：`005f9656`（46/46）→ **`4c35829f`（49/49）**
> **产物**：HAP `codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap`
> （2026-11-27 16:29 / **314,986,711B**，包内 asar = `4c35829f`，`verify_hap.py` 已核）
> **纪律**：未升级上游基线；未动 `libelectron.so`；未碰 git checkout/reset；备份全在 `tools/backups/`。

---

## §0 结论摘要

| # | 项 | 结果 | 关键改动 |
|---|---|---|---|
| B1 | 托盘图标 96×96 超 24vp 被拒收 | ✅ **已修** | `StatusBarManager.ets`：按屏幕密度把图标缩到 `floor(24*density)-1` px（本机 1.8 → **42px**）。**注意：不是交接里写的 72px**——72px 在 1.8 密度下仍超限。 |
| B2 | 播放器 `core.js?token=undefined` | ✅ **已修（走上游）** | `index.js`：backport 上游 `5dbaed5d` 的 `global.APP_HASH_CODE = randomBytes(16).toString("hex")`；**撤掉** `fix(player-core-url v1)` 绕行，`main/app.js` 恢复官方 `handleGetPlayerInfo`。 |
| B3 | 下载通知分身端口错位 + 每 500ms 新建 TCP | ✅ **已修** | `main/app.js`：端口从 `BILI_BRIDGE_PORT_FILE`→`bridge_port.txt` 读（读不到退 23333）；共享 `http.Agent({keepAlive:true})`；成功发送日志默认关（`BILI_DL_NOTIFY_LOG=1` 可开）。 |
| B4 | preload 端口发现 S2 可能永远读不到 | ✅ **已修** | ArkTS `WebAbility` 把 `filesDir/bridge_port.txt` 绝对路径经 `--bili-bridge-port-file=` 交给主进程；主进程注入 `process.env.BILI_BRIDGE_PORT_FILE`，并注册同步 IPC `bili/bridgePortInfo`；preload S2 先走 IPC（`src=ipc`）再走 env/文件。 |
| B5 | `No URI required to act` 刷 E 日志 | ✅ **已修** | `PermissionManagerAdapter.ets`：空 URI 是预期分支 → debug、每会话一条；真失败才 error。 |
| B6 | `SetWindowType: permission denied!` | ⏸ **定性为 libelectron/WMS 侧，不改** | 10-15 起全库存在（268 条），**早于** `boot-early-show`；ArkTS 无任何 `setWindowType` 调用。无证据不改。 |
| B7 | 资源表只增不减 | ✅ **已修（封顶/清理）** | 下载通知四张表封顶 32（只淘汰终态）；短链缓存封顶 200；窗口销毁时清 `lastShowAt` + `pageReady_*`。 |
| B8 | `close-scope` 取消终止无超时兜底 | ✅ **已修** | `WebAbility.ets`：非主窗 `return true` 后起 5s 看门狗；窗口仍存在且仍显示 → `terminateSelf`；已隐藏/销毁则不动。 |
| B9 | 托盘补丁靠中文 label 静默失效 | ✅ **已修（可见性）** | `index.js`：未命中「设置/退出应用」由 warn 升 **error**；新增“疑似托盘（≥8 项含分隔线）但整份 label 未命中”的整体失效告警。文档同步改为 **10 项 + 2 分隔线**。 |

**本机已验证**：`verify_patches --expect-md5 4c35829f` → **49/49**；`node --check` 全过；`devecocli build` **BUILD SUCCESSFUL**；`verify_hap --expect-md5 4c35829f` 一致；从 HAP 内 asar 回读确认注入代码（`APP_HASH_CODE` / `bili/bridgePortInfo` / `--bili-bridge-port-file=`）都在。
**未验证**：所有需要真实窗口/播放/分身/托盘的运行期行为 —— 见 §4 实机走查清单。

---

## §1 逐项改动

### B1 托盘图标 ≤24vp（P1·视觉）

**证据链**：11-06 22:03:17 `tray icon loaded: tray_white 96x96` → 同一毫秒 `E JsStatusbarManager: The size of the pixelmap exceeds the limit.`；11-05 起每份日志 3-5 条。官方文档：`StatusBarIcon.white/black`「建议 24vp×24vp」；社区实测「尺寸小于 24vp 都能显示，超过就 1010710001」。

**关键修正**：交接建议的“保守取 72×72”在本机 **仍然超限**。日志里 `UVC Viewport config ... density: 1.800000` → 24vp = **43.2px**，72px = 40vp。因此改为按密度动态换算：

```ts
// StatusBarManager.ets:103
private trayIconTargetPx(): number {
  let density: number = 1.8;
  try { density = display.getDefaultDisplaySync().densityPixels; } catch (e) { ... }
  return Math.max(16, Math.floor(24 * density) - 1);   // 1.8 → 42px
}
// loadTrayIcon 解码后：> target 就 await pm.scale(target/max(w,h), ...)
```

**验收**：日志不再出现 `The size of the pixelmap exceeds the limit`；应看到
`tray icon scaled: tray_white 96x96 -> 42x42 (limit 42px <= 24vp)` / `tray_black`。

### B2 播放器白屏根因（P1·功能·按主人指令走上游）

**上游依据**：`msojocs/bilibili-linux` `5dbaed5d`（v1.20.0-2）
`fix: 设置 global.APP_HASH_CODE，修复播放器黑屏 (core.js token=undefined)`；
`src/inject/common/electron-tool.ts` 在 `initializeGlobalData` 里加：
`global.APP_HASH_CODE = randomBytes(16).toString("hex");`。

**落点**：asar `index.js` 的 `initializeGlobalData`（注入层，等价上游 electron-tool.ts）：

```js
initializeGlobalData=()=>{ /* fix(app-hash-code v1) ... */
  global.APP_HASH_CODE=require("crypto").randomBytes(16).toString("hex"),
  global.isFiredByEntry=!0, ...
}
```

**撤绕行**：`main/app.js` 的 `handleGetPlayerInfo` 恢复官方逻辑（`existsSync(PLAYER_JS_PATH) && isPlayerHashValid()` → 返回 `localServer + /player/core.js?id=..&token=+global.APP_HASH_CODE`），只留一条 `fix(app-hash-code v1)` 注释说明撤除原因。`verify_patches.py` 同步删除 `player-core-url 固定内置内核` 断言、新增 `APP_HASH_CODE 上游根因修复`。

**链路已静态核对**：
- 本地服务 token 校验 `ai()`：`token === global.APP_HASH_CODE || token === configService.hashCode` → 两边同一个随机值，200；
- 路由 `/player/core.js` 存在，`Content-Type: application/javascript`，读取的是 **`PLAYER_JS_PATH`**（`userData/player/core.js`，即已下载且 hash 校验通过的实验内核；不是相对路径，无 cwd 风险）；
- 已用官方反混淆源码 `.workbuddy/tmp/win_official/biliapp_unobfuscated.js` 逐字对照：官方 `handleGetPlayerInfo` 与恢复后的实现一致（`localServer + "/player/core.js?id=" + exp.id + "&token=" + global.APP_HASH_CODE`）。

**风险**：撤绕行后若官方 URL 在 OHOS 上仍有环境问题（如混合内容），会退回白屏——这是本轮 **第一优先实机项**，见 §4 V2。

### B3 下载通知分身端口 + keep-alive（P1·分部功能）

旧代码（`fix` 前）：

```js
_dh.request({"host":"127.0.0.1","port":23333,"agent":false,...})   // ① 分身串台 ② 每包新建 TCP ③ 每次 console.log
```

新代码（`main/app.js`，tag `fix(dlnotify-port v2)`）：

- **端口**：`global.__dlNtPort` 懒加载 → 读 `process.env.BILI_BRIDGE_PORT_FILE` 指向的 `bridge_port.txt` 首行；文件还没落盘时不缓存 23333，下次进度继续重试；实在没有才用 23333（=主应用历史行为）。
- **连接**：`global.__dlNtAgent = new http.Agent({keepAlive:true, keepAliveMsecs:30000, maxSockets:2, maxFreeSockets:1})`；响应体照常 `resume()` 让 socket 回池。
- **日志**：成功发送不再 `console.log`；`BILI_DL_NOTIFY_LOG=1` 时才打。失败仍打 error。

**为什么不能只改 B3 不改 B4**：分身的端口只在 ArkTS 自己的 `filesDir/bridge_port.txt` 里；主进程必须拿到这个**绝对路径**，所以 B3 的端口源依赖 B4 的注入。

### B4 端口发现路径统一（P2·分部功能）

**事实对照（11-06 日志补证）**：
- ArkTS：`MediaSessionAdapter.persistBridgePort` → `context.filesDir + '/bridge_port.txt'`
  （日志：`filesDir=/data/storage/el2/base/haps/electron/files`）；
- Electron `userData`：日志 `player-info: ... path=/data/storage/el2/base/files/player/core.js`
  → **`/data/storage/el2/base/files`**。
- **两者不是同一目录** → preload 原 S2 的 `userData/bridge_port.txt` 很大概率永远读不到。

**修法（三层）**：
1. ArkTS `WebAbility.ets`（tag `fix(appclone-portfile v1)`）：在 `electronRelaunchArgs` 里追加
   `--bili-bridge-port-file=<context.filesDir>/bridge_port.txt`（只追加到本窗口 LocalStorage，不改 ability 原字段）。
2. 主进程 `index.js`（同 tag）：解析该启动参数 → `process.env.BILI_BRIDGE_PORT_FILE`；并注册同步 IPC
   `bili/bridgePortInfo`，handler **在调用当下**读文件返回 `{port, idx, src:'ipc'}`。
   ——这一层是保险：Chromium 的 renderer 不一定继承主进程后设的 `process.env`。
3. preload `media-bridge-snippet.js` 的 `PORT_INFO`：S2 先 `ipcRenderer.sendSync('bili/bridgePortInfo')`
   （`src=ipc`），拿不到再读 env 路径 → userData → temp；env 候选也提到 userData 之前，避免读到别的分身旧文件。

**验收日志**：`probe event: event=bridgeport src=ipc&port=23343&aidx=1`；ArkTS 侧对应
`app clone: index=1, basePort=23343` + `bridge port persisted: .../files/bridge_port.txt -> 23343`。
两个分身的 `port` 必须不同。主应用应见 `src=ipc&port=23333&aidx=0`。

### B5 空 URI 日志降噪（P2·噪音）

`PermissionManagerAdapter.ets`：
- `activateFileAccessPersist(uris=[])`：由 `LogUtil.error('No URI required to activate')` → **`debug` 且每会话只一条**（`emptyUriLogged`），仍回调 `EMPTY_ARRAY`；
- `initPermissions` 的 else 分支：`EMPTY_ARRAY` 单独走 debug；其它 code 才 error（真失败仍可见）；
- `fileAccessPersist(uris=[])` 同样降 debug。

**验收**：日志不再有 E 级 `No URI required to activate` / `No URI required for activation or activation failed`；最多各一条 D 级。

### B6 `SetWindowType: permission denied!` —— 不改

**定性证据**：
- 全库 **268 条**，最早 10-15，**早于** 2026-11-06 才落盘的 `boot-early-show`；有/无 boot-early-show 的会话都有；
- 本工程 ArkTS 全量搜索 **没有任何 `setWindowType` 调用**；日志域 `C04200/.../WMS` 是系统窗口管理服务，调用方是 libelectron 的原生建窗路径；
- 属黑盒 `libelectron.so` 行为，改 ArkTS 窗口类型逻辑既无证据也可能破坏正常建窗。

结论：**保留原行为，不修**（符合“没有证据不改”）。

### B7 资源表封顶（P2·长期）

| 表 | 位置 | 修法 |
|---|---|---|
| `dlNotifyIds/dlLastPct/dlFinished/dlLastAt` | `MediaSessionAdapter.ets`（`DL_TABLE_MAX=32` + `trimFinishedDlNotifications`） | 回收器每 3s 顺带跑：超过 32 时按 Map 插入顺序淘汰最老的**已完成**条目并 cancel 通知；进行中的任务永不淘汰。 |
| `shortLinks` | `ShareMetaService.ets`（`SHORT_LINK_MAX=200`） | 写入后超 200 时淘汰最老 key（只影响缓存命中，短链本身/通知不受影响）。 |
| `lastShowAt` / `pageReady_*` | `AppWindowAdapter.ets` `closeWindow` | 窗口销毁时 `lastShowAt.delete(id)` + `AppStorage.delete('pageReady_'+name)`；`framelessWindows`/`windowCreatedAt`/`liveCenterFixes` 原本已有清理。 |

### B8 close-scope 超时兜底（P2·健壮性）

`WebAbility.ets`：非主窗 `return true` 前起 `CLOSE_SCOPE_WATCHDOG_MS=5000` 定时器：
- 5s 后窗口 proxy 已不存在 → 不动；
- 窗口存在但 `!isWindowShowing()` → 认为 Electron 已按隐藏语义处理，保持原行为；
- 窗口仍显示 → `warn` + `this.context.terminateSelf()`；
- `onDestroy` 清定时器；同一 ability 只挂一个。

### B9 托盘补丁失效可见化（P2·可维护性）

`index.js` 的 `Menu.buildFromTemplate` 包装：
- `_wn` 的输出由 `log.warn` 升级为 **`log.error`**（每会话每条 key 一次）；
- 新增 `_trayLike`（≥8 项且含 `type===3` 分隔线）检测：疑似托盘但**一个已知 label 都没命中**时打
  `tray-menu: 疑似托盘菜单但未命中任何已知 label, 过滤/去重补丁已整体失效`；
- 已知 label 列表补全现役 10 项（播放/暂停、小窗播放、静音/取消静音、首页、动态、历史记录、稍后再看、个人主页、设置、官网）。

**文档修正**：现役托盘模板实测 **10 项 + 2 个 separator**（不是旧文档的“12 项”）；已同步 `HANDOFF-DSH` §8、`MEMORY`、`tools/README`。

---

## §2 验证记录（本机可复现）

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
python3 tools/verify_patches.py --expect-md5 4c35829f     # ✅ 49/49
python3 tools/verify_hap.py --expect-md5 4c35829f         # ✅ HAP 内 asar 一致
```

| 项 | 结果 |
|---|---|
| asar | `4c35829f22ee8d85f5fe985680941840` / 77,790,230B / 7839 文件 |
| preload | 164,386B = header 61,267 + snippet 103,119 |
| `verify_patches` | **49/49**（46 − player-core-url + 4：APP_HASH_CODE / 端口参数 / dlnotify 端口·keepalive / tray-warn v2） |
| `node --check` | `index.js` / `main/app.js` / snippet / 全量 preload 全过 |
| ArkTS 构建 | `devecocli build --product default --build-mode debug` → **BUILD SUCCESSFUL**（无 ERROR） |
| HAP | 16:29 / 314,986,711B；`verify_hap` 一致；从 HAP 内 asar 回读确认三个注入点都在 |
| 备份 | `bak-005f9656`（改前，46/46 基线）/ `bak-df2b75a5` / `bak-e7bc5f19` / `bak-017862c9` / `bak-77f6979f` |

---

## §3 回滚

```bash
# 整包回滚到本轮改前（46/46，11-11 的 asar）
cp tools/backups/app.asar.bak-005f9656 \
   codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar

# ArkTS 回滚（6 个文件，按目录分开）
B=tools/backups
E=codes/bilibili-electron-HarmonyOS/web_engine/src/main/ets
cp $B/StatusBarManager.ets.bak-20261127       $E/adapter/StatusBarManager.ets
cp $B/PermissionManagerAdapter.ets.bak-20261127 $E/adapter/PermissionManagerAdapter.ets
cp $B/MediaSessionAdapter.ets.bak-20261127    $E/adapter/MediaSessionAdapter.ets
cp $B/AppWindowAdapter.ets.bak-20261127       $E/adapter/AppWindowAdapter.ets
cp $B/ShareMetaService.ets.bak-20261127       $E/utils/ShareMetaService.ets
cp $B/WebAbility.ets.bak-20261127             $E/ability/WebAbility.ets

# snippet / preload 回滚（注意：回滚后又得按文件开头的 46/46 基线重拼）
R=codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app/main/assets
cp tools/backups/media-bridge-snippet.js.bak-20261127 $R/media-bridge-snippet.js
cp tools/backups/bili-preload.js.bak-20261127         $R/bili-preload.js

# 上一版可用 HAP（11-11 构建，005f9656）
tools/backups/electron-default-signed.hap.bak-20261111
```

> 回滚 asar 后记得重跑 `verify_patches --expect-md5 005f9656`（46/46）、同步磁盘副本并重新构建 HAP。
> 只想回退某一项时：ArkTS 按上表单文件 `cp`；asar 侧可用中间备份（`bak-df2b75a5` = 只含 index.js 修复、
> `bak-e7bc5f19` = index.js+app.js、`bak-017862c9` / `bak-77f6979f` = IPC 保险之前）。

---

## §4 实机走查清单（需主人装机 + 抓日志）

> 前提：先 `python3 tools/verify_hap.py --expect-md5 4c35829f` 确认装的 HAP 是这一版。
> 每项给出**判据日志**；不达标就回传整段日志（别截断）。

| # | 项 | 操作 | 通过判据 |
|---|---|---|---|
| V1 | **B1 托盘图标** | 正常启动，看托盘出现 | ① 出现 `tray icon scaled: tray_white 96x96 -> 42x42`（黑同理）② **不再出现** `E JsStatusbarManager: The size of the pixelmap exceeds the limit` ③ 图标观感不发糊 |
| V2 | **B2 播放器白屏（最高优先）** | 打开任意视频播放窗；最好先让 exp 播放器存在（若当前 userData 有 `player/core.js` 就会走官方 URL） | ① 播放页正常出画面/控件，不白屏 ② 日志 **不再出现** `probe event: event=perr ... res=SCRIPT:http://localhost:<port>/player/core.js?...`（11-06 的失败形态）③ 可对照 `player-emit: ready=... url=... params=...` 确认参数事件已发 ④ 若白屏：立刻回传日志（含 `perr` / `player-emit` / 网络错误） |
| V3 | **B3 下载通知（主应用）** | 主应用下载一个视频 | 弹通知；日志 `[dlnotify] boot ... portFile=/data/storage/el2/base/haps/electron/files/bridge_port.txt`；**不再**每 500ms 一条 `[dlnotify] http sent` |
| V4 | **B3/B4 分身端口** | 创建应用分身（appIndex=1），打开分身并下载/播放 | ① 分身日志 `probe event: event=bridgeport src=ipc&port=23343&aidx=1` ② 主应用 `src=ipc&port=23333&aidx=0` ③ 两者 `port` 不同 ④ 分身下载只弹分身的通知 ⑤ ArkTS `bridge port persisted: ... -> 23343` 与 `app clone: index=1, basePort=23343` 对得上 |
| V5 | **B5 日志噪音** | 正常启动一次 | 不再出现 E 级 `No URI required to activate` / `No URI required for activation or activation failed` |
| V6 | **B8 关窗兜底** | 从任务栏预览/多任务关播放窗；再故意制造一次渲染卡死（可选） | 正常：窗关掉/隐藏、主窗不受影响（原行为保持）；卡死场景：5s 后该窗口自动消失（日志 `close-scope watchdog: window still showing after 5000ms, terminateSelf`） |
| V7 | **B9 托盘失效告警** | 切系统语言（可选）或正常启动 | 正常：无 `tray-menu:` error；若上游改文案：出现 `E` 级 `tray-menu: ... 补丁可能已失效` |
| V8 | 回归 | 播控上一集/下一集、碰一碰、关窗不漏音、三键、主题 | 与 11-11 基线一致（本轮未动这些链路，但 B2/B3 在主进程，需回归播放/下载/关窗） |

**需要重点盯的失败模式**：
- V2 白屏 → B2 的官方 URL 在 OHOS 仍不可用（回滚 `bak-005f9656` 或下一轮再加“token 为空才回退”的保护）；
- V4 `src=default` → IPC/env 都没拿到端口文件（回传 ArkTS `bridge port persisted` 与 Electron `bridge port file` 两行）；
- V3 通知不弹但 `[dlnotify]` 端口正确 → 查 ArkTS 通知权限/`/download/progress` 处理。

---

## §5 未做 / 遗留

1. **B6** 未改（定性为 libelectron/WMS，见 §1）。
2. **应用分身数据隔离**（`probe=paths` 两个分身 `ud` 是否不同）不在本轮范围；本轮只修端口。若 `ud` 相同，需另做 `app.setPath('userData', ...)`（属 asar 改动，需单独立项）。
3. **B2 的实机结论**未拿到（无 hdc）；本轮做到了“本机能做的全部静态/构建验证”。
4. 上游 v1.20.0-3 迁移仍由主对话负责；本轮已把 `APP_HASH_CODE` 以独立 tag 落进 `index.js`，迁移时可直接对照上游覆盖。
5. `HANDOFF-BUGFIX` §4 的 8 项“无证据”仍未实机验证（本轮未动它们）。