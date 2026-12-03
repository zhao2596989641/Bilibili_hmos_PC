# 「打开软件先蹦白屏播放页」诊断报告 · `diag(boot-stale-player)`

> **轮次**：bug 修复对话（2026-12-03 16:06–16:5x）
> **输入**：主人事后抓取的日志 `logs/export-20261203-160058/`（未用 `--start/--stop`，事发突然）
> **结论**：现象成立。**不是「启动多开播放页」的新 bug**，而是「上次会话遗留的隐藏播放窗 + 页面已死」：
> 系统唤醒应用时直接把上次隐藏的播放窗会话端了回来，而该窗口里的网页早已不是活的播放器
> （0 个 video、0 个 iframe、title=undefined），所以看起来是「白屏播放页」。
> **未改任何代码**（本轮遵守「先诊断、修复方案另行立项」）。主进程/播控链路本身工作正常。

---

## 0. 日志身份

| 项 | 值 |
|---|---|
| 导出 | `logs/export-20261203-160058/`（16:01 打包，事后 `hilog -x` 环形缓冲抓法） |
| 覆盖 | 全量 7865 行；缓冲 init 于 **12-02 11:33**（设备 29h 未重启）；应用行 214 条全在 16:00:06–16:00:57 |
| 抓取方式 | 事后抓取（非流式）。这次**够用且运气好**：系统噪音少，缓冲没被冲掉，事故现场完整保留 |
| 设备 | MOR-M1 / **MOR-W52 7.0.0.130**（11-28 时为 7.0.0.115 / full 7.0.0.109，**期间升过系统**） |
| 包身份 | `.runtime` 的 `hashCode` 每次启动都随机（`945dca4e`→`68ab2d46`→`82021c8e`），**不可当版本指纹**；行为指纹（`psnap`/`diag`/`found` 探针、`skip-avsession`、`window/forceClose`、close-owner v3 关窗链、状态栏双分组菜单）与 **`d2857d34`** 体系逐一吻合 ⇒ 设备在跑 11-28 23:13 的 HAP ✓ |

## 1. 事故时间线（16:00:06–16:00:57）

| 时刻 | 日志证据 | 解读 |
|---|---|---|
| （缓冲外） | pid 19757 主进程早已存在（本次缓冲内没有它的启动段） | 应用进程一直活着，**这次不是冷启动，是窗口唤醒** |
| 16:00:06.564 | WPS `OHOS_INPUT TOUCH_OUTSIDE` | 主人在 WPS 之外点击（点任务栏/开始菜单的 B 站图标） |
| 16:00:06.668 | WMS 激活 `EntryAbility/.../electron/0 persistentId:304 isNewActive:false` | **系统恢复既有窗口会话**（304=播放窗），非新启动 |
| 16:00:06.670 | `OnWindowRectChange pos=(522,364) size=2080x1271` + `WINDOW_SHOWN` | 播放窗以 **2080×1271** 显示——是上次普通播放窗尺寸（非 mini 预创建尺寸，mini 模式已由 `mini-stale v1` 清掉） |
| 16:00:06.531 | `probe psnap: rs=complete&app=1&n=527&sc=11&title=undefined&frames=0&t10` | 页面 10s 快照（t10 定时器），DOM 骨架在（527 节点/11 脚本）但 **title=undefined、0 iframe** |
| 16:00:07.4–07.8 | `Hit caption button` ×42 | 主人连点白屏窗标题栏/按钮 |
| 16:00:07.896 | `WINDOW_CLOSE(1000)` | 主人点 X |
| 16:00:07.912–917 | `Start close window: playerWindow` ×2 → `CallNativeSync window/isFullScreen` → `CallNative window/forceClose`（栈=bili-preload :2662，页面官方关闭 handler） | close-owner v3 关窗链正常工作 |
| 16:00:07.937 | `hideAbility success` → `requestSceneBackground(304)` | 播放窗走 hide（不销毁），进程转后台 |
| 16:00:09.417 | 激活 persistentId:303 → 主窗 `WINDOW_SHOWN`+`MAXIMIZE(2)` 3120×1886 | 主窗随即被唤醒，之后一切正常 |
| 16:00:12.453 | `probe diag: total=527&canvas=4&bpx=26&video=0&ff=0`（**30s 周期、仅在未挂钩 video 时发**） | **页面内 0 个 video** ⇒ 播放器前端已死，白屏实锤 |
| 16:00:31–48 | 分身 36368 正常：`setAVPlaybackState ok: PAUSE, pos=575s`、桥连接 5 | 播控/桥链路整体健康，问题仅在主实例那个窗口 |

## 2. 根因链

1. **关窗=hide 不销毁**是既有设计（`fix(close-owner v3)`：关播放窗不带走主窗，`hideAbility success` 留壳）。
   正常情况下主窗还活着时这没问题（再点播放窗会 `show` 回来）。
2. 但**主窗/整个应用退后台后**，这个隐藏窗口的页面是「孤儿」：没人再驱动它，也没有任何活性监督。
3. 系统升级（7.0.0.115→130）或长时间后台后，页面内部的 Vue 播放器前端死了（renderer 进程仍在，但
   前端应用没恢复：0 video / 0 frames / title=undefined / psnap t10 快照每 10s 仍在打——壳在魂没了）。
4. 今天点图标唤醒时，WMS `isNewActive:false` 直接恢复**顶窗=那个死页播放窗**，白屏于是「先蹦出来」。
5. 主窗会话（303）随后才恢复，所以观感就是「打开软件→白屏播放页→关掉→主窗才出来」。

**排除项**（都查了，无证据）：renderer 崩溃（crash/faultlog/cppcrash/tombstone 全 0）、OOM 杀进程、
我们代码的启动期早显（`boot-early-show`/`show window early` 0 命中）、mini 模式残留（尺寸 2080×1271 非 mini）。

## 3. 为什么「打开软件会先蹦播放窗」而不是主窗

WMS 恢复的是**上次前台窗口的会话**。上次会话结束时的前台窗恰好是播放窗（主人在播放窗上关了应用/主窗
被压到后台），于是唤醒顺序变成 304（播放窗）先出、303（主窗）后出。这与我们的 ArkTS 无关，是系统
「按上次状态恢复会话」+「我们关窗留壳」两件事叠加的观感。

## 4. 修复方向（下轮立项，本轮未动代码）

按性价比排序：

- **A（推荐）· 死壳活性探测 + reload 救场**：窗口从隐藏转显示时（ArkTS 侧 onShown/激活回调），经现成的
  media 命令通道给页面发 `ping`（snippet 加 pong 应答），2s 内无 pong → `webContents.reload()`。
  优点：不改关窗行为；对活页面零打扰；能覆盖一切「壳在魂没」场景（不止本次）。
- **B · 跨会话隐藏时长门禁**：播放窗连续隐藏超过 N 小时（或跨睡眠/升级）再显示前先 reload。
  实现最简单，但 N 难定，且会损失「秒回上次播放页」的体验。
- **C · 关窗语义升级**：主窗已隐藏/应用退后台时，关播放窗改为真销毁（下次点视频重新走正常加载）。
  改动面最大，动 `close-owner` 体系，回归风险高，暂不推荐。

A+B 可组合：先 B 兜底再 A 精修，或只做 A。

## 5. 顺带发现（本轮记录，未修）

1. **托盘 pixelmap 超限复发**：16:00:07.926 `JsStatusbarManager: The size of the pixelmap exceeds the limit.`
   出现在「关播放窗 → 菜单刷新（hasPlayer=false, groups=2）」路径上。11-27 的 v2/v3（desiredSize+
   sourceDensity+48px 上限）应已在 23:13 包内——待下轮用 `--start/--stop` 抓启动+关播放窗复核
   `tray icon decoded ... x` 行，确认是哪条路径漏了 desiredSize。
2. **系统升级 7.0.0.115 → 7.0.0.130**（11-28 → 12-03 之间）。本次「唤醒白屏」不能排除系统恢复行为变化
   的影响；若 A 方案落地后现象消失，即无需深究系统侧行为。
3. **事后抓取的可用性边界**：这次事后抓取完整抓到了现场（缓冲 7865 行/29h 未满），但这是运气不是设计——
   噪音大的场景（播放/全屏/下载）环形缓冲 10 秒就能被冲掉。规则不变：**能 start/stop 就 start/stop**，
   事后抓取只是退路。
4. **`grep` 交替语法在 toybox 下静默漏报**（本轮实测再踩一次：`playerWindow` 明明在缓冲里，`a\|b` 写法 0 命中）。
   复杂多关键词一律用 Python `in`/`count` 逐个来。

## 6. 自检清单

- [x] 日志身份：行为指纹 ↔ `d2857d34` 体系吻合（无 md5 直证，已注明方法与局限）
- [x] 时间线逐行核对（16:00:06–16:00:57，214 条应用行全读）
- [x] 探针语义回源（psnap=t10 快照、diag=未挂钩 30s 周期、winop=invoke 留痕，均在 snippet 侧核实）
- [x] 关窗链路代码核对（close-owner v3 / forceClose / hideAbility）
- [x] 崩溃/OOM/启动早显/mini 残留四条假说全部证伪或排除
- [ ] 修复实施（下轮立项：A 活性探测 + reload；B 隐藏时长门禁）
- [ ] 托盘 pixelmap 超限路径复核（下轮 start/stop 日志）
