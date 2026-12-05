# 全屏退出仍不缩窗 二次排查 · `fix(fs-exit v3)`

> **轮次**：bug 修复对话（2026-12-05 23:49–00:0x）
> **输入**：`logs/export-20261205-234801/`（76 万行全量 / **25,099 行应用行**，覆盖 23:07:57–23:48:01）
> **日志身份**：设备侧 preload 行号指纹（`bili-preload.js:2703:71`、`:2760:23`）比上一版整体后移 40 行
> = 我上一轮新增的 guard v13 代码量 ⇒ **设备跑的就是 `020ec196` 新包** ✓
> **产物**：asar **`17f4565d`**（77,808,774B / `verify_patches` **62/62**）、HAP 00:0x / 315,092,677B

---

## §1 现场：页面退了，窗口 2.26 秒后才刚才退

```
23:47:18.050  CallNativeSync: window/isFullScreen
23:47:18.054  fix(fs-exit v1): window/setFullScreen(false) before fs=true max=false
23:47:18.139  probe fsexit  tag=exit     page=0  win=1    ← 网页已退，窗口仍全屏
23:47:18.456  fix(fs-exit v1): 400ms after leave: fs=true max=false
23:47:18.472  probe fsexit  tag=after400 page=0  win=1
23:47:19.262  probe fsexit  tag=after1200 page=0 win=1
23:47:20.316  WMS: OnWindowStatusChange(status: FLOATING(4))
23:47:20.348  OnWindowRectChange(reason: RECOVER(2), pos:(528,370), size:(2068X1259))  ← 系统这才还原
```

**关键**：窗口最终**确实还原了**（2068×1259、FLOATING），但花了 **2.26 秒**；用户在此期间看到的就是「窗口还是全屏、没有标题栏」。

## §2 新增的关键发现：ArkTS 的 `unMaximize` 这次根本没执行

| 证据 | 结果 |
|---|---|
| ArkTS `fs-exit-*` 日志（ok/retry/stuck/by-bounds） | **0 条** |
| ArkTS `Succeeded in setting the system bar to be invisible.`（= `recover()` 成功） | **全量仅 1 条**，在 23:15（那次成功的），23:47 **没有** |
| ArkTS `Failed to recover` / `recover the window exception` | **0 条** |
| `Failed to obtain the main window` | 仅 23:24:32 窗口创建期 4 条，23:47 没有 |

即：`setFullScreen(false)` 在主进程侧确实调用了（app.js 有日志），但**没有走到 ArkTS 的 `unMaximize` 有效路径**。
对照 23:15 那次成功：当时是 `id=3`、窗口先 `hideAbility` 再 `showWindow`（走的是关窗重建流程）。

> ⚠️ 另一个坑：`@LogMethod` 的 `METHOD_LOG_ENABLED = false`（性能优化时关掉的），
> 所以**不能**用「有没有 LogMethod 日志」判断方法是否被调用过。这次我一度差点据此误判。

## §3 本轮修法：不依赖不确定的 ArkTS 通道

既然 Electron → ArkTS 这条链路在部分场景不可靠，而 Electron 侧 `setFullScreen(false)` 最终**确实能还原**（只是慢），
就在**主进程侧**加三级复验 + 补发，把「慢」变成「快且有兜底」：

```js
fix(fs-exit v3): t+700ms / t+1500ms / t+2600ms 三次复验
  t+700ms  仍全屏 → 再 setFullScreen(false)
  t+1500ms 仍全屏 → 换 API：unmaximize()
  t+2600ms 仍全屏 → 打 error 标记 + getNormalBounds() → setBounds() 强制还原 → 再 setFullScreen(false)
```

**为什么是这三个时间点**：实测系统 RECOVER 落在 **2.26s**。
- 700ms：抓住「系统响应较快」的多数情况；
- 1500ms：覆盖中等延迟；
- 2600ms：**超过实测 2.26s 上限**，确保在系统本该还原之后再做最后兜底。

**为什么换 API 而不是重发同一个**：`setFullScreen(false)` 走的是 `AppWindow.SetFullscreen` → ArkTS `setFullScreen`，
而 `unmaximize()` 走的是 `AppWindow.Restore` 绑定路径（不同 jsbinding 入口），命中率更高。

## §4 同时补的取证（下一轮彻底定位用）

ArkTS `unMaximize` 入口加**无条件日志**：

```ts
LogUtil.info(TAG, 'fs-exit-enter: id=' + id);
```

并给 `getWindow` 失败分支加了带 id 的明确标记。下次现场只需看一条：
- 有 `fs-exit-enter` → 进了函数，问题在 `recover()`
- 没有 `fs-exit-enter` → 根本没进函数，问题在 jsbinding 的 id 传递（届时查 `id` 值是几、对应哪个窗口）

## §5 产物与验证

| 项 | 值 |
|---|---|
| asar | **`17f4565d`**（77,808,774B） |
| `verify_patches` | ✅ **62/62**（61 → 62，+1 条 fs-exit v3 断言） |
| HAP | 00:0x / **315,092,677B** / 440 条目 / 无 .bak |
| HAP 内抽查 | `fix(fs-exit v3)`×2、`fsTries`×4、`STILL fullscreen`×1；`ets/modules.abc` 含 `fs-exit-enter`×2 ✅ |
| `verify_hap` | 内部 asar = 构建源 = 期望 ✅ |
| 回滚 | asar `bak-020ec196`、`app.js.bak-pre-fsexitv3`、`AppWindowAdapter.ets.bak-pre-fsexitv2` |

## §6 这次为什么不能一次修到位（如实说明）

**根本原因仍未锁定**：`setFullScreen(false)` 为什么没走到 ArkTS `unMaximize`，现有日志不足以判定。
两种可能：
1. **jsbinding 的 `id` 传错** → `getWindow(id)` 拿到别的窗口或 null，恢复打到别处（这最能解释「窗口确实最后还原了但慢」）；
2. **ArkTS 侧 `recover()` 被系统静默拒绝** → 但那样应该打 `Failed to recover`，而日志里没有。

**本轮的做法是「先让用户不再看到卡住的窗口」+「埋好下一次能定案的探针」**，而不是假装修到了根上。
§5 的三级复验无论哪种原因都能把观感从 2.26 秒压到 ~0.7 秒内；`fs-exit-enter` 则用于下一轮定位。

## §7 装机后怎么验

1. 双击进出全屏 → 窗口应在 **1 秒内**缩回。
2. 日志看：
   - `fix(fs-exit v3): t+700ms fs=false` → 一次就成；
   - `t+1500ms fs=false try=2` → 第二级救回；
   - `fix(fs-exit v3): STILL fullscreen after 2.6s` → **三级全失败**，把这段连同时刻发回；
   - 有/没有 `fs-exit-enter` → 分别对应 §6 的两种可能，是下一轮定案的关键。
3. 回归面：正常最大化/还原、最小化、关窗不应被误触发（`fs-exit v3` 只在 `setFullScreen(false)` 后跑）。
