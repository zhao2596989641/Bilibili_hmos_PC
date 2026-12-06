# 全篇复核报告 · 3150fb1f 基线（卡顿专项 + 上游 v1.20.0-3 之后）

> **执行人**：bug 修复对话
> **时间**：2026-11-27 22:22–23:25
> **基线**：`3150fb1f` / 77,796,160B / `verify_patches` **52/52**（dsh 主对话交付）
> **复核产物**：HAP **23:20 / 315,020,844B**（asar 未改，仍 `3150fb1f`；`verify_hap` ✅）
> **日志依据**：`logs/export-20261127-213647/hilog-full.txt`（20:51–21:36，1,333,399 行 / 176MB，对应 asar `652ad7c7` / HAP 20:07）

---

## §0 结论摘要

| # | 发现 | 严重度 | 状态 |
|---|---|---|---|
| R1 | **托盘图标超限 B1 v1 未生效**：22:04 日志 45 分钟内 `1010710001` 11 次，且与「菜单刷新」严格 1:1（11:11） | P1 | ✅ **已修（v2/v3）**：改 `desiredSize` 解码 + `sourceDensity` + 48px 上限；菜单去重；`moduleName` 修正 |
| R2 | **分享缩略图 555 张 / 52.4MB** 从不清理（19:44 导出实测） | P2 | ✅ 已于 19:48 修复（`share-thumb-cleanup v1`，保留 20 张），22:04/23:20 包均含 |
| R3 | **ShareMeta 预热无退避**：页面 5s 心跳 → 接口失败每 5s 重试 | P2 | ✅ **已修**：`prefetchThrottle v1`（同内容 30s 一次） |
| R4 | `SetAVPlaybackState` 超时 **38 次/45min**（旧日志 0–1 次） | P2 | ⚠️ 系统 AVSession 侧（err:0），非本次代码；记录备查 |
| R5 | `ACCESS_BLUETOOTH` 权限 156 次失败（页面调 BT API 但从未申请权限） | P3 | 记录；蓝牙/投屏相关功能才有感 |
| R6 | v12 起播自愈 **2 次 `play()` 后放弃**，真卡死无兜底 | P2 | 记录；建议下轮加“最终 reload 兜底” |
| R7 | 备份目录 **6.8GB / 91 份 asar** | 运维 | 建议保留 5 个里程碑，可释放 ~6.1GB（等主子拍板） |
| R8 | 上游 `contentView bounds-changed` 与 `boot-smooth` 15s 几何锁有交集 | 待验 | 冷启动/最小化恢复需实机回归 |
| R9 | 日志 20:51 里 **0 条 `perr`、0 条 JS 崩溃**，`player-emit ready=true` 5/5、`bridgeport src=ipc` —— **B2/B4 实测通过** | ✅ | 正向结论 |

---

## §1 主人这份日志能证明什么（重要）

### 1.1 身份

- `asar-md5.txt` = **`652ad7c7`** → HAP 20:07，**不是** 22:04 的 `3150fb1f`。
  所以这份日志只能评价「上游迁移版」，不能评价卡顿专项。
- 设备：MOR-M1 / OpenHarmony 7.0.0.109 / API 26。

### 1.2 正向证据（B1/B2/B4/稳定性）

| 项 | 证据 |
|---|---|
| **B2 播放器白屏** | `event=perr` **0 条**；`player-emit: ready=true` **5/5**；`player/core.js` 10,097,253B（19:28 下载完）。说明上游 `APP_HASH_CODE` 方案生效，旧 `token=undefined` 失败形态未再出现 |
| **B4 分身端口文件** | `probe event: event=bridgeport&...&src=ipc&port=23333&aidx=0` —— IPC 通道实际工作（这是 B4 的端到端证据） |
| **JS 稳定性** | 本应用 `uncaughtException` / `TypeError` / `ReferenceError` **0 条**（全库的数千条 TypeError 均属其他应用/系统） |
| **媒体桥连接** | `conn opened` 93 = `conn closed` 93，无泄漏 |

### 1.3 卡顿专项的现场（佐证 dsh 报告）

- `OhosVideoDecoder::DequeueOutput failed` **57 次**，与两次自愈触发重合；
- `event=guard&...mode=B&n=1&frozen=16&rs=1`（21:26:38 起播卡死，16s 才被 `play()` 救）；
- `event=guard&...fired=1...pos=38.906`（21:36:03 播放中冻结 11s，直接整页 reload）；
- 之后 `seek_restore=38.9 try=1/2/3`，21:36:11 恢复到 39.05 —— **重载+续播链路工作，但耗时 8s**，正是新 nudge 要消除的“白屏重载”。

---

## §2 R1：托盘图标超限为什么还在（已修）

### 2.1 决定性统计

```
"menu refreshed for player state" : 11 次
"JsStatusbarManager: The size of the pixelmap exceeds the limit." : 11 次
时间上每次菜单刷新后 3–15ms 必定出现，且紧跟 "writeEndEvent error"
```

- 官方文档 `updateStatusBarMenu` 的错误码列表 **没有 1010710001**（只有 1010710002/3/7、1010720001）——说明这个错误是系统在**重绘状态栏图标**时复用了 `addToStatusBar` 存的图标并重新校验尺寸。
- 结论：**送进系统的图标本身仍然超限**，不是菜单项的问题。

### 2.2 为什么 B1 v1（`scale()`）没生效

`image.createPixelMap()` 默认 **`editable:false`**；对不可编辑 PixelMap 调 `scale()`，文档明确列出 `501 Resource Unavailable` 可能——v1 的异常被外层 `catch` 吞掉后会回退到客户端 buffer（同样可能是大图），于是系统里始终是超限图。另一个同等可能：PNG 无 pHYs 元数据 → PixelMap 密度缺失，系统把 42px 当 42vp 判超限。v2/v3 两个都补上了。

### 2.3 修复（v2/v3，`StatusBarManager.ets`）

```ts
// v2：解码阶段直接降采样，保证输出像素尺寸
const dec: image.DecodingOptions = {
  desiredSize: { width: target, height: target },   // target = floor(24*density)-1，上限 48
  desiredPixelFormat: image.PixelMapFormat.RGBA_8888
};
const pm = await src.createPixelMap(dec);
// v3：告知源图密度（PNG 无 pHYs，系统可能把 42px 当 42vp）
src = image.createImageSource(ab, { sourceDensity: Math.round(160 * density) });
```

- `target` 本机 density 1.8 → **42px**（24vp=43.2px），48px 硬上限防 density 异常；
- 日志改为 `tray icon decoded: tray_white 42x42 (target 42px, 24vp)`——**下次冷启动日志可直接核对**；
- 若解码后仍超 target，再走一次 scale 并打 `tray icon oversize after decode` 警告。

### 2.4 配套：减少菜单刷新（降低复检次数）

`fix(tray-menu-dedupe v1)`：`SetContextMenu` / `updateMenuForPlayerState` 都先算「菜单内容签名」，内容没变就不调系统接口；`RemoveFromStatusBar` 清空签名。
- 22:04 日志里 11 次刷新都是真实播放窗开关，无法省掉；但日常重复菜单（hover/主题）不会再触发系统复检。
- 同时修正 `menuAction.moduleName: 'entry' → 'electron'`（本工程没有 entry 模块；现在 notifyOnly 只在事件模式，属潜在坑）。

### 2.5 判据（下一份日志）

- ✅ 启动段出现 `tray icon decoded: tray_white 42x42 (target 42px, 24vp)`（黑同）
- ✅ `menu refreshed` 之后**不再**出现 `The size of the pixelmap exceeds the limit`
- ❌ 若仍出现：说明该设备真实上限 <42px → 下一档直接试 24×24（代码改 `trayIconTargetPx` 一个常量即可）

---

## §3 R3：ShareMeta 预热 30s 节流（已修）

`ShareMetaService.prefetch` 原实现每次页面心跳（5s）都会重新发起 `view/card/live` 接口与封面下载；失败没有负缓存。11-05 审计列为 P1。

修复：`fix(share-prefetch-throttle v1)` —— `prefetchAt: Map<string, number>` + `PREFETCH_MIN_GAP_MS=30s`，key = `kind:id/img/url`，超过 200 条按插入序淘汰。成功路径本来就有 `cards` 缓存，不损失功能。

---

## §4 R2（回顾）：缩略图 555 张 / 52.4MB

19:44 导出 manifest 实测：`haps/electron/files/` 下 **555 个 `share_*.jpg`，54,988,310B ≈ 52.4MB**（10-18 起累积）。
已于 19:48 落地 `fix(share-thumb-cleanup v1)`：只保留最新 20 张，启动 2s 清一次 + 每次落盘后清一次，只删 `share_*.jpg`。
- 22:04 / 23:20 HAP 都含该代码（`ets/modules.abc` 已验字符串 `thumb cleanup: kept=`）。
- 装 23:20 后首次启动 2s 内会清掉 535 张，`haps/electron/files` 应只剩 ~20 张（约 2–3MB）。

---

## §5 全篇复查的其他结论（不改 / 记录）

### 5.1 R4 `SetAVPlaybackState` 超时

- 22 条 sync + 16 条 async = **38 条/45min**；旧 11-06 日志 0–1 条。
- 都是 `timeout after err:0`（不是参数错误），属 AVSession 系统服务在高负载下的 IPC 超时；我们的调用已按 `stateChanged || 跳跃 || >5s` 节流。
- 影响：播控中心进度可能偶尔延迟 ≤1 个周期，无功能损坏。**不修**（系统侧）。

### 5.2 R5 蓝牙权限

- `[PERMISSION] check ACCESS_BLUETOOTH permission failed, callingName(com.bilibili.ohos_electron)` 156 次。
- 权限已在 `web_engine/module.json5` 声明，但只在 JS 主动 `requestPermissions('bluetooth')` 时才申请；页面/内核直接调 BT API 会失败。
- 影响：投屏/蓝牙相关功能；当前主人不用。**不改**（避免无谓弹权限框）。

### 5.3 R6 v12 重试耗尽无兜底（建议下轮）

`GB_MAX_TRIES=2`：起播卡死时 6s 第一次 `play()`、10s 第二次，之后彻底放弃；若解码器需要更久，页面会永久停在加载中（旧版是 25s 后放弃，同样无兜底）。
建议：第 2 次仍失败 → 走一次 `location.reload()`（与 v11 一致），比死等好。**本轮未改**（主对话的专项刚落地，避免叠加变量）。

### 5.4 R8 上游 `contentView` 布局与 `boot-smooth`

上游 v1.20.0-3 的 `contentView.on('bounds-changed')` 会在内容区变化时调 `layoutShownSurface/layoutPlayerFloat`；我们的 `fix(boot-smooth v1)` 在启动 15s 内丢弃主窗 `setBounds`。两者理论上不冲突（一个走 contentView 事件，一个拦 setBounds），但**冷启动/最小化恢复的观感必须实机回归**（dsh 已在 `REPORT-UPSTREAM` §4.2/4.3 列出）。**不改**。

### 5.5 已确认的系统噪音（不修）

- `JsStatusbarManager: not have subMenuItems`（95 次）：系统对平铺菜单项的 E 提示，菜单功能正常；
- `getCurrentInstanceKey ... Multi-instance is not supported`（11 次）：状态栏单实例限制；
- `FeatureManager get config failed multiModalInputOptions`（4931 次）：ArkUI 系统模块查询失败，非应用代码；
- `SetWindowType: permission denied`（268 条历史）：libelectron/WMS 侧，早于我们的补丁；
- `[UpdateMetaQuality]oversize` / `do metadata set with img uri empty`：系统播控对“无封面”的正常提示（我们只在有 PixelMap 时才设 mediaImage）。

---

## §6 本轮代码/工具改动清单

| 文件 | 改动 | 标签 |
|---|---|---|
| `web_engine/.../adapter/StatusBarManager.ets` | 托盘图标 v2/v3（desiredSize + sourceDensity + 48 上限 + 日志）、菜单签名去重、`moduleName` 修正 | `fix(tray-size v2/v3)`、`fix(tray-menu-dedupe v1)`、`fix(tray-module v1)` |
| `web_engine/.../utils/ShareMetaService.ets` | 预热 30s 节流 | `fix(share-prefetch-throttle v1)` |
| `tools/gather-logs.sh` | `hdc shell -b <bundle>` 读应用私有 main.log；去掉不存在的 player md5 项 | v3 |
| `tools/merge3.py` | 从 `/tmp/mig/merge3.py` 沉淀到仓库（防 /tmp 被清） | — |
| `share/README.md` / `MEMORY.md` / `tools/README.md` | 基线/待办/工具说明同步 | — |

### 备份

- `tools/backups/StatusBarManager.ets.bak-20261127b`
- `tools/backups/ShareMetaService.ets.bak-20261127d`
- 改前 asar 不变（`3150fb1f`），无需 asar 备份

---

## §7 验证记录

| 项 | 结果 |
|---|---|
| `verify_patches --expect-md5 3150fb1f` | ✅ **52/52** |
| `verify_patches --base .workbuddy/tmp/asar_1203/app/app.asar` | ✅ 仅 7 文件差异，全在白名单 |
| `verify_hap --expect-md5 3150fb1f` | ✅ 一致 |
| `devecocli build`（23:20 最终） | ✅ BUILD SUCCESSFUL，0 ERROR |
| HAP 内容 | `tray icon decoded` / `menu unchanged, skip updateStatusBarMenu` / `thumb cleanup: kept=` / `boot-early-show: splash not ready` 全部在 `ets/modules.abc` |
| `node --check` | 未改 asar 侧 JS（仅 ArkTS + shell），无需 |
| 脚本语法 | `sh -n tools/gather-logs.sh` ✅ |

**产物**：`codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap`（**23:20 / 315,020,844B**，asar `3150fb1f`）

---

## §8 给主人的装机走查（重点只有 3 条）

1. **卡顿**（主对话专项）：点开视频 ≥6s 未起播 → 看 `event=guard&...mode=B`；播放中冻结 → 看 `nudge=1` 且**不应**紧跟 `fired=1`；整页白屏重载应消失。
2. **托盘图标**：冷启动日志必须能看到 `tray icon decoded: tray_white 42x42 (target 42px, 24vp)`；之后菜单刷新不再刷 `1010710001`。若仍刷，回传启动段（`--start` 流式抓）。
3. **缩略图**：装 23:20 后启动 2s，设备 `haps/electron/files` 里 `share_*.jpg` 应从 555 降到 ~20（可让文件管理器看，或再跑 `gather-logs.sh` 看 manifest）。

> 回归项（上游迁移）：主窗最小化→恢复布局、冷启动不白窗、托盘菜单点击、播控上一集/下一集、关窗不带走主窗、主题、下载通知 — 见 `REPORT-UPSTREAM-2026-11-27.md` §4。

---

## §9 回滚

```bash
# 本轮只改 ArkTS / 工具，asar 未动。回滚 ArkTS：
cp tools/backups/StatusBarManager.ets.bak-20261127b \
   codes/bilibili-electron-HarmonyOS/web_engine/src/main/ets/adapter/StatusBarManager.ets
cp tools/backups/ShareMetaService.ets.bak-20261127d \
   codes/bilibili-electron-HarmonyOS/web_engine/src/main/ets/utils/ShareMetaService.ets
# 然后重新构建（asar 仍 3150fb1f，verify_patches 期望不变）
```

---

## §10 运维建议（等主子拍板）

- **备份目录**：`tools/backups` 共 **6.8GB / 155 项**（91 份 asar 6.52GB + 1 份旧 HAP 0.29GB + 55 小文件）。
  建议保留里程碑：`005f9656`（adblock v2）、`8c61fd69`（冷启动修复）、`652ad7c7`（上游追平）、`3150fb1f`（卡顿专项）、`bak-4c35829f`（B1–B9 定稿），其余 86 份可删 → 释放约 **6.1GB**。
  未删，等主人一句“清”。`tools/backups` 里最新两份 `.ets.bak-20261127b/d` 千万别删（本轮回滚点）。
- **`/tmp/mig/`**：`merge3.py` 已复制到 `tools/merge3.py`；`/tmp/mig/hap-prev-*.hap` 仍是非权威副本，权威回滚点看 asar 备份。
- **日志抓取**：`sh tools/gather-logs.sh --start` → 用 → `--stop`（事后 dump 只有环形缓冲 ~10 秒，20:37 那次只有 3 行应用日志就是教训）。