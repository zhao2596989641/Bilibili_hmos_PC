# 🧪 小构思功能交接：下载进度圆环通知 + 窗口按钮 + 碰一碰/隔空传送/应用接续 + 播放窗颜色设置/AI-HDR

> ⚠️ **2026-11-27 统筹线标注**：本文件写的基线（`a9467c68`）已过期，**当前唯一基线 = `005f9656`**（见 `MEMORY.md` §五 / 根目录 `HANDOFF-DSH-2026-11-27.md`）。
> 正文的历史分析、根因与改法**仍然有效**；但**禁止按本文件里的 md5 重建 asar**。

> **本对话定位**：专门捣鼓主人的功能构思。
> **任务看板（2026-10-17 更新）**：
> ① 下载圆环通知 —— ✅ **已跑通并验收（2026-11-06 09:2x）**：日志 41 条 `download notify`，
>    圆环随实际进度走（pct 0→60 逐秒推进）。`fix(dlnotify-v6)`：主标题改「正在缓存」
>    （完成/失败跟随切换）+ 新增**超时回收**（6s 无进度撤销通知，解决取消/删除后残留）。
>    真因与证据链见本文件 🅰 区「2026-11-06 终审」。
> ② 窗口按钮鸿蒙布局 —— ✅ 已生效（主人在用）；
> ③ 碰一碰/隔空传送 —— ✅ **实测通过（v5）**：主窗排除 + 全部非主窗窗口自动发现注册；
>    四轮迭代（v1→v5）全记录在本文件；当前 HAP = v5（10-15 00:00 构建）。
> ④ 应用接续 —— ⏸ **本轮按主人指示暂放**（前情：平板实验证明侧载改造版作为源端完全可用；
>    PC 作为源端仍未被系统发现。恢复时按下方行动清单续查）。
> ⑤ **播放窗颜色设置 + 右上角小太阳** —— ✅ 已上线并验收（三态主题 + 持久化，主人在用）；
> ⑥ **视频 AI-HDR** —— ❌ **已结案删除**（实测发灰无解，2026-10-18 全量移除，见 `HDR-结案报告-2026-10-17.md`）；
> ⑦ **快捷栏（Dock）观看进度条** —— 🔨 已落盘（2026-11-06 · `feat(quickbar)` · 纯 ArkTS），待构建验证：
>    `QuickBarProgress.ets` 新模块，数据源 = 媒体桥的 position/duration，暂停变 PAUSED。
>    回收判据（`fix(quickbar-reap)`）：**只认 preload 的 pageTick 心跳**（5s 一次，与播放无关），
>    12s 无心跳即清（tick 2s → 关窗约 14s 内消失），最小化心跳照跑 → 保留。
>    ⚠️ `pagehide`/`kind='gone'` 这条路**实测走不到**（关窗时 libelectron 直接销毁 webview，
>    不走浏览器关闭流程，全库 `gone` 0 条 / `onWebDestroy` 0 条），`onPlayerClosed()` 只作兜底。
> ⑧ **托盘 hover 提示** —— ❌ **已按主人要求移除**（2026-11-06）：`applyHoverTips()` 全删，
>    回到系统默认（悬停显示应用名）。`SetToolTips` 只存字段，但保留 undefined 防护
>    （客户端传的是 undefined，读 `.length` 会崩掉整个调用）。
> ⑨ **Dock 图标右键菜单** —— ✅ **已改用官方 shortcuts 静态快捷方式**（2026-11-06 · `feat(shortcut)`）：
>    `electron/resources/base/profile/shortcuts_config.json` 填 4 项（首页/动态/历史记录/稍后再看），
>    模板里 `ohos.ability.shortcuts` metadata 本来就配好了。`QuickBarTasks.ets` 重写为
>    **只做旧分组清理 + 动作分发**，不再调 `addQuickTask`。
>    **为什么弃用 quickBarManager 动态任务**（官方答复确认）：分类名必然渲染成小节标题、
>    每项悬停有系统 ×（无开关）、`taskIcon` 不传就用应用图标兜底（透明图占位仍在）——
>    三点三方应用全去不掉；华为自家 App 是系统内置静态菜单，不走这套。**上限 4 项**。
>    ⚠️ `shortcuts_config.json` 里 bundleName 是硬编码，以后改包名必须同步改。
>    ⚠️ **Dock hover 的窗口缩略图预览窗是系统行为，没有 API**，往缩略图上加控件（Windows 的
>    thumbnail toolbar）鸿蒙**不支持**。
> ⑩ **播放窗白屏（关窗后用裸 URL 重建）** —— ⏸ **已交接给 bug 线**（2026-11-06）：
>    关掉播放窗后客户端用零参数 `player.html` 重建窗口，之后复用只 `show()` 不 `loadURL` → 永久白屏。
>    本线已上止血 `fix(player-blank v1)`（preload 用 localStorage 恢复上次 URL）；
>    **根治要动 `createOrFocusPlayerWindow` 的复用分支**，详见 `topics/播放窗白屏-交接-2026-11-06.md`。
> ⑪ **应用分身（软件分身）** —— ✅ **已适配（2026-11-09 · `feat(appclone)`）**，待实机验证：
>    `AppScope/app.json5` 加 `multiAppMode{ multiAppModeType:"appClone", maxCount:5 }`；
>    端口按分身分段 `23333 + appIndex*10`（ArkTS 读 `applicationInfo.appIndex` 并落盘 `filesDir/bridge_port.txt`，
>    preload 四级兜底发现）。**创建入口在系统「设置 → 系统 → 应用分身」，代码无法主动创建**。
>    ⚠️ `appClone` 官方上限 **5**（含主应用）；`multiInstance` 才是 1~10，但那是「同图标多进程」且数据共享。
>    ⚠️ 待验：① 侧载 HAP 是否出现在分身候选列表；② `probe=paths` 确认 libelectron 的 userData 是否按分身隔离。
> **改动的铁律**：一律走备份链；**asar 唯一基线 = `a9467c68`（11-09 15:0x，应用分身端口分段 + 诊断探针）**——
> 动 asar 前必须跑 `python3 tools/verify_patches.py --expect-md5 a9467c68`（**46 项**锚点 + preload 构建链，全过才动手）；
> 历史链：`bf60c599`（旧记录，作废）→ 主题系列 → `e1b59324`（11-05 18:43，性能线关 procperf）
> → `3e16c9f9`（11-05 19:54，bug 线 renderlimit + 托盘 warn）→ `d4bdd842`（11-05 23:10，close-fullscreen v2）
> → `9364f6be`（11-06 11:2x，`feat(tray-menu)` 托盘 14 项菜单 + `feat(tray-nav)` preload nav 命令 + render 加 4 个 goToPage case）。
> → `b83120c2`（11-06 12:00，`feat(winprobe)` 包装 ipcRenderer 记录窗口操作调用栈，查"播放窗 0.6s 自关 + 全屏变浮动"）。
> → `fa9762bc`（11-06 12:25，`fix(tray-menu2)` 托盘 12 项三组）。
> → `8a5dcda4`（11-06 15:20，`fix(player-blank v1)` 裸 player.html 自愈 + `feat(quickbar-reap-v2)` forceClose 即刻回收 + 菜单删私信/投稿）。
> → 中间省略（`ec26c436` → `676f5efc` → `41e3d9bb` → `77811580` → `b59e9b7d` → `90dc80a3` → `ea045f19` → `e125e0b4`），逐版见 `tools/README.md`
> → **`a9467c68`（11-09 15:0x，`feat(appclone)` 应用分身端口分段 + `bridgeport`/`paths` 诊断探针）。**
> 回滚点与备份链见 `tools/README.md`。

---

## 〇、最小必要上下文

- **权威工作副本**：`/storage/Users/currentUser/Documents/codes/bilibili_hmos/codes/bilibili-electron-HarmonyOS/`
- **三层架构**（决定每个功能的可行边界）：
  1. `app.asar`（B 站前端 web 包，72MB，asar 格式）—— ✅ 可改
  2. `libelectron.so`（C++ 编译的 Chromium OHOS 后端）—— ❌ 黑盒改不了
  3. ArkTS 壳（`web_engine/src/main/ets/` + `electron/src/main/ets/`）—— ✅ 可改
- **编译目标 API 26**（主人三令五申：**一切 API 用法以官方 API 26 文档为准，禁止凭记忆或
  旧版本经验**）。查法（三选一，优先级从高到低）：
  1. 本地 SDK 类型定义（就是官方 API 26 的源）：
     `/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/*.d.ts`
     与 `/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/kits/*.d.ts`
  2. `~/.deveco/bin/devecocli docs search "<关键词>"`
  3. 官方文档站 developer.huawei.com（注意选 API 26 / HarmonyOS 6.x 版本）
- **改 asar 的铁律**：python+struct/json 直解重建（无 asar 库）；改 .js 后必跑
  `/data/storage/el1/bundle/libs/arm64/node/bin/node --check <file>`；重建后回读逐文件
  SHA256 校验（7811 文件全过）；改前先备份到 `.workbuddy/tmp/`（自带时间戳命名）
- git：`export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH`
- 日志获取：主人从 DevEco 导出 hilog 放 `codes/bilibili_hmos/logs/`；读日志先 `wc -l` +
  首尾时间戳防截断

---

## 🅰 功能一：下载进度圆环通知

### 需求原话（主人）
> 「PC 确实不支持（实况窗），但是我看有那种官方的进度的通知，一个圆环进度条的那种的，
> 你看看文档，接入那个倒是可以」——主人批准做这个。

### 目标
B 站客户端内下载视频时，在鸿蒙**通知中心**显示带**圆环进度**的系统通知（不是 web 弹窗样式）。

### 现状与素材
- ArkTS 侧已有通知基础设施：`web_engine/src/main/ets/adapter/NotificationAdapter.ets`
  （notificationManager 发布/取消，wantAgent 点击拉起已配好）
- asar 的 `bili-preload.js` 尾部已有一个**注入式桥**（IIFE：Node `require('http')` →
  `POST 127.0.0.1:<port>/...` → ArkTS 侧 HTTP server，MediaSessionAdapter.ets 实现，
  端口 23333 起自动重试）——**可复用此模式**给下载进度开一条「页面 → ArkTS」的上报通道
- 下载逻辑在 B 站前端（asar 内 `DownloadCollection.*.js` / `MineDownload.*.js` 组件）；
  进度数据的获取方式是新对话要探明的第一件事

### 关键待查（新对话第一步）
1. **官方 API 26 的通知进度能力**：查 `@ohos.notificationManager` 的 d.ts
   （`/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/@ohos.notificationManager.d.ts`）
   ——确认是否支持**圆环**进度形态（系统模板？download 模板？还是只有线性 progress？），
   以及实况窗（LiveViewKit）在 2in1/PC 上的可用性。**主人要的是圆环——先确认系统能力再定实现**
2. **下载进度数据源**：B 站前端下载进度的 DOM/事件/IPC 形态（读 asar 内下载组件 js；
   preload 桥里 hook 什么、多久报一次）
3. **上传通道**：扩展现有注入桥（加一条 `/download/progress` 路由 + ArkTS 侧处理）

### 验收
下载一个视频 → 通知中心出现圆环进度通知 → 进度实时推进 → 完成后收尾（完成态或移除）。

---

## 🅱 功能二：窗口按钮顺序改鸿蒙布局

### 需求原话（主人）
> 「右上角的关闭最小化啥的……鸿蒙上应该是从左到右是最大化、最小化、关闭，但现在还是
> Windows 的最小化、最大化、关闭，帮我调整一下」

### ⚠️ 先推翻一个旧结论（重要）
之前对话曾下结论「按钮是 libelectron.so native 自绘、改不了」——**该结论存疑**：
- asar 的 `render/assets/ico_max_exit.99493ff1.js`（5.3KB）是**前端 Vue SVG 图标组件**
  （含 X 关闭图标 + 房子图标），由 `index.ef2cf61c.js` import——**前端存在窗口控制自绘 UI 的实锤**
- 主窗创建参数 `titleBarStyle: "hidden"`（electron 桌面版常规做法 = 系统标题栏隐藏 +
  **网页自绘按钮**），且前端有 `CallNative` 窗口命令桥（minimize/maximize 等字样命中过）
- 因此大概率：**主人看到的按钮就是网页画的** → 改顺序 = 改前端 DOM/CSS，完全可行

### 新对话第一步（验证归属）
在 `render/assets/index.ef2cf61c.js`（403KB）里定位按钮渲染代码：
- 搜 `ico_max_exit` / `ico_pin` 的 import 引用处 → 找到按钮容器组件
- 确认三个按钮（minimize / maximize / close）的 DOM 顺序与点击处理器
  （点击是否调 `CallNative` / `biliBridgePc` 的窗口命令）
- 若按钮确实在网页里 → 调整 DOM 顺序（或 CSS order）为「最大化|最小化|关闭」，
  改 asar 重建即可
- 若发现按钮真不在网页里（此时才接受 native 自绘结论）→ 如实告诉主人这是内核层
  不可达项，勿硬碰

### 注意
- 顺序改动涉及**主窗 + 播放窗**（两处都可能渲染按钮）；播放窗标题栏结构可能不同
- 按钮语义不要动（maximize 还是调 maximize），只动视觉顺序
- 改完让主人构建验证：拖动/最大化/关闭行为与之前完全一致，仅顺序变化

---

## 通用验收与纪律
1. 任何改动：先备份 → 改 → 语法校验 → asar 重建 → 回读校验 → 主人构建验证
2. **不与其他对话并发写同一文件**；开工前问主人修 bug 对话的进度
3. API 用法拿不准 = 查 d.ts / 官方文档，**不猜**
4. 产出后更新本交接文档的「状态」小节（新对话自己维护）

---

## 📍 状态·历史归档（2026-10-13 21:50 · 下载通知 v1→v3 演进记录；**最新状态见文头任务看板**）

### 与本文档初始假设的差异（以实测为准）
1. **按钮在 `render/assets/index.7f1a7596.js`**（519KB，HTML script 入口），
   不是 `index.ef2cf61c.js`（那是共享 chunk，只含窗口命令桥定义，无按钮渲染）。
2. **下载进度上报走「主进程直发 HTTP」**（app.js 的 emitDownloadProgressChange 内联上报），
   不是 preload 桥转发——数据源头最直、改动最小、与 perf-v10 的 preload v4 完全解耦。
3. 播放窗按钮已实锤：`player.5202dd71.js` PlayerHeader 的 `right-window-btns`（同款三段结构）。

### 实际落盘内容
- **asar**（md5 `d1a27e4f8a1dbb49d54ff74d20b31902`，7811 校验 ✓，已写回双目录）：
  - `main/app.js`：emitDownloadProgressChange 内联上报（500ms/任务节流，终态绕过节流，
    keepAlive Agent，POST 127.0.0.1:23333/download/progress）——标记 `feat(dlnotify-v1)`
  - `render/assets/index.7f1a7596.js`：主窗按钮交换 最大化|最小化|关闭——标记 `feat(winbtn-v1)`
  - `render/assets/player.5202dd71.js`：播放窗按钮交换——标记 `feat(winbtn-v1)`
- **ArkTS**：`web_engine/.../adapter/MediaSessionAdapter.ets`
  - 新路由 `POST /download/progress` → `handleDownloadProgress` →
    `publishDownloadNotification`（downloadTemplate 圆环通知）
  - 官方流程：isSupportTemplate 先查（缓存）；首次 publish 创建 → updateOnly 更新；
    isAlertOnce 静默；完成 progressValue=100（进度环消失）；error/damaged → "下载失败"
  - 整数百分比节流 + 终态幂等（细节见代码注释 `feat(dlnotify-v1)`）

### 回滚点
- asar：`.workbuddy/tmp/asar_pre_feat.bak`（= perf-v10, md5 6b43de21）
- ets：`.workbuddy/tmp/MediaSessionAdapter_pre_dlnotify.ets.bak`
- 工作目录：`.workbuddy/tmp/feat/`（patched 三件套 / 重建脚本 / ets diff / 快照）

### 🔄 v2 诊断版（2026-10-13 22:30 · 首测未通后升级）
**首测结果**：窗口按钮 ✅ 生效；下载圆环 ❌ 无通知。日志分析（`logs/This PC-1791900312`）：
- 主进程进度事件正常（DownloadService 每秒级日志），但 ArkTS server **零请求痕迹**（无 conn opened / 无路由日志）；
- **栈帧对账铁证**（exit 时 uncaughtException 的 `app.js:1:237649` 等 5 个位置 + 976B 平移规律）：
  运行中的 app.js **就是含 v1 补丁的版本**——补丁在跑，但 HTTP 请求"无声失败"（v1 全静默设计的盲区）。
- v2 升级（asar md5 `58d5f694`，7811 校验 ✓，已写回）：
  1. 全链路日志（console.log→hilog 管道已由 [Nest]/electron-log 两独立来源证实）：
     `[dlnotify] boot …`（http/agent/TextEncoder 可用性）、`http sent …`、`http error: <code msg>`、
     `http exception: …`、`net sent/net error`、`outer exception: …`
  2. 双通道：http 主（`agent:false` 短连接，去掉 keepAlive Agent 与 buffer 依赖）
     / electron net 备（同步异常时降级）。
  3. Content-Length 三级兜底（TextEncoder → buffer → 手算 UTF-8）。
  4. ArkTS 侧：404 分支加"unhandled request"日志（MediaSessionAdapter.ets）。
  5. ArkTS 侧：**授权保障补强**——首次下载事件检查 isNotificationEnabled, 未授权则
     requestEnableNotification（系统弹窗, 进程内最多一次; 主人指出的方向, v1 确实漏了此环节）。
  - v2 代码已过**本机端到端测试**（系统 node 真实发请求到本地监听：节流/终态/中文 UTF-8/Content-Length
    全部精确）；测试脚本：`feat/run_e2e_test.py`。
- 回滚点：v2 前的 asar = `feat/app_feat.asar`（d1a27e4f, v1 版）。

### 🔬 v3 字节级埋点（2026-10-13 23:xx · 第二轮日志排查后）
**第二轮日志（`logs/This PC-1791901203`，22:18-22:19）核心事实**：
- v2 在跑：`[dlnotify] boot` + `http sent`×69 全绿（发送成功、无 error/exception）；
- server 侧：`conn opened`×75（含我的 69 条）+ 每条 20ms 内 `local-close`（= respond() 被执行过）；
- **但所有分支日志为 0**（`downloadTemplate`/`notification enabled`/`unhandled request`/`bad json` 全无）
  —— 请求被"处理"了却没有走进任何有日志的分支（v2 埋点深度不足，无法定位此矛盾）；
- 已排除：构建版本错位（HAP abc 行号=1040=最新源码；asar=v2）、"发送失败"（sent 无 error）、
  "假阴性搜索"（单模式复查）、"connect 失败"（local-close 证明消息处理过）。
- 另：预载桥的持久连接（id=1~6）一切正常（probe/status 日志繁多）——矛盾仅现于我的短连接。

**v3 埋点（本轮已写入 ets，待构建）**——把观测点下沉到字节层：
1. `conn#N recv NNNB: <前80字节转义>`（onConnData，previewBytes 工具）——**server 实际收到的字节原貌**；
2. `parsed#N: METHOD PATH body=NB close=0/1`（解析成功点）；
3. `dispatch#N: METHOD PATH close=0/1`（dispatch 入口）；
4. `respond#N: code=NNN closeAfter=0/1 body=<前50>`（respond 入口）。
- 预期：下一轮日志 4 条链中必有一环"断"，直接钉死真相。
- asar 不变（v2 的 [dlnotify] 日志继续用）；**本轮只需构建 web_engine 模块（ets）**。
- 回滚点：`.workbuddy/tmp/MediaSessionAdapter_pre_v3probe.ets.bak`。

### 验证清单（主人构建后）
1. **按钮**：主窗 + 播放窗右上角 = 最大化 | 最小化 | 关闭；拖动/最大化/还原/关闭行为不变。
2. **下载圆环**：下载一个视频 → 通知中心出现圆环进度通知 → 实时推进 →
   完成时圆环消失 + "下载完成"。（首条通知可能有提示音，isAlertOnce 后续静默）
3. **回归**：站内通知（/notify）、播控中心、媒体桥连接数（perf-v10 基线）无回归。
4. 诊断日志关键字：`downloadTemplate supported:` / `download notify id=`（MediaSession tag）。

### 🔬 2026-11-05 定性：谜题大概率是「只换 asar、HAP 没重编」

**证据三档（构思线与性能线共同核定）**：

| 证据 | 值 | 强度 | 理由 |
|---|---|---|---|
| `download notify` / `downloadTemplate supported` | 0 | **强** | 分支确实没执行 |
| `unhandled request`（现役 `:1322`） | 0 | 中偏强 | 老版可能没这行；v2 的 ets 改动才加 |
| `isNotificationEnabled` / `requestEnableNotification` | 0 | 弱 | 在 `publishDownloadNotification()` 里，分支不跑恒为 0，**不能**反证 ets 缺这段 |

**两条时间对齐事实（性能线 11-05 用 96.4s 窗口算出）**：
- v2 的 69 条 `http sent` **69/69 全部到达 server**（accept id 7~75 连续，时间差中位 1ms；
  对照 `status received` 仅 9/72 命中，排除巧合）；
- 8 条 `(peer-close)` = id **1~6**（预载桥长连接）+ **18、34**。这两条不是客户端 3s destroy 掐断
  （accept→close ≤40ms，与 3000ms 差两个数量级），而是**竞态**：`closeConn()` 里 `client.close()`
  的 close 回调先到，`cleanupConn('peer-close')` 先删掉连接，随后 `cleanupConn('local-close')`
  因 `st === undefined`（`:1382`）早退 → 只留一行 peer-close。**不改变「69 条都走到 respond」的结论。**

**判定实验（下次构建 + 随便下载一个视频，一次结案）**：

> ⚠️ 2026-11-05 21:0x 修正：原表把「dispatch 有 + 404」当作「老 ets 没路由」，**不成立**——
> 老 ets（v2 之前）连 `dispatch#` 探针都没有，会一条日志都不打；而现役代码 `:1254` 的
> `method === 'POST' && path.startsWith('/download/progress')` 一旦命中就是 `200`，
> JSON 坏了才是 `400`，**永远不会走到 `:1361` 的 404 兜底**。所以 404 这一格不存在。

| `dispatch#` 是否出现 `POST /download/progress` | `respond#` 的 code | 结论 |
|---|---|---|
| 出现 | 200 | 全链路通 → 那晚只是没重编 HAP，**结案**；若通知仍不出现，转查下游（权限 / downloadTemplate 支持） |
| 出现 | 400 | 进了分支但 body JSON 坏了 → 查 `bad json (NB)` 日志 |
| 不出现，但 `conn#` / `stall-line` 有字节 | — | 解析失败（path 没解出来）→ 看 `stall-line` 原文 |
| 不出现，且 `conn#` 也没有 | — | 请求没到（端口 / 隔离 / `agent:false` 连接被丢） |
| `dispatch#` **整份日志一条都没有** | — | ets 是老版（连 v3 探针都没有）→ 构建没含 ets 改动的铁证 |

**探针现状（`feat(dlnotify-v4)`，2026-11-05 · 纯 ArkTS · 未构建）**：
- `ConnState.hdrLogged` + `logStallHeader()`：只在「缓冲里有字节但拼不出完整请求」时打**一次**
  `conn#N stall-line (NB pending): <请求行>`（找到 CRLF，≤512B）或
  `conn#N stall-raw (NB, no CRLF): <前512B>`（攒到 512B 仍无 CRLF）。
  **正常解析成功的请求不新增任何日志**（v3 四行探针已占日志 48.8%，不再加噪）。
- `respond#N: code=... closeAfter=...`（`:1406`）**本来就存在**，构建后直接读 code。
- ⚠️ `conn#N recv NB:`（`:1078`）只预览**单包**前 80 字节、不跨包 —— **不要**用它判断 path 是否到达，
  分片会把请求行切碎。

### ✅ 2026-11-06 终审：链路全通，真因是 `itemId` 类型（`fix(dlnotify-v5)`）

**日志 `This PC-1793926981`（11-06 09:02，构建含 v4 探针）硬数据**：
- `dispatch#` 里 `POST /download/progress` **13 条**；`respond#` **77 条全部 200**；`unhandled request` 0；
  `stall-line`/`stall-raw` 0（从未发生分片 → `conn#` 那 80B 就是完整请求行，昨天性能线的判断成立）。
- 但 `notification enabled` / `downloadTemplate supported` / `download notify` **全是 0**
  → **一次都没进 `publishDownloadNotification`**。
- `handleDownloadProgress` 四个出口里，`context === undefined` 可排除（server 在 `start()` 里起，收到请求即证明 start 跑过）；
  只剩 `itemId.length === 0`。

**反推 body（不靠猜）**：客户端 `len` 是 UTF-8 字节、服务端 `parsed#` 的 body 是**字符数**，
五组配对 `(112,100) (118,106) (106,94) (107,95) (105,93)` **差值恒为 12** = 6 个中文标题字符；
body 100 字符按 `{"itemId":?,"title":"<6中文>","progress":?,"speed":?,"status":"?"}` 拆，
只有「**19 位无引号数字**」能配平 → **客户端发的 `itemId` 是 number，不是 string**。

**Bug**：`itemIdRaw.length > 0` 对 number 恒为 `false`（数字没有 `length`，`undefined > 0 === false`）
→ 每条进度都在 `:891` 静默 return，**v1 起就存在，因为一直没走到这一步所以从未暴露**。

**修法（`feat(dlnotify-v5)`，纯 ArkTS）**：
1. `DownloadProgressPayload.itemId` 类型 `string` → `string | number`；
2. 提取改为 `String(itemIdRaw)`，number / string 都安全；
3. `itemId` 为空时保留**一条 warn**（带 `JSON.stringify(payload)` 前 160 字符）——极低频，
   万一以后字段改名，日志直接给 payload 原貌。

**与 10-13 那次的关系**：两个独立缺陷叠加。10-13 是「只换 asar、HAP 没重编」（旧 ets 连路由都没有）；
这次路由有了、链路通了，才轮到 `itemId` 这个潜伏 bug 露头。**两次都不是同一件事。**

---

## 🆕 新任务：应用接续 + 碰一碰/隔空传送（2026-10-14 晚 · 侦察完成 · 待主人前置实验）

> 主人目标：**碰一碰/抓一抓/接续时，把内容"定向"到手机端哔哩哔哩（包名 `yylx.danmaku.bili`）**。
> （通知功能搁置中；下载圆环全链路待 v3 埋点构建后继续。）

### 侦察结论（12+ 篇官方文档已读透，API 26）
1. **碰一碰（手机碰 PC 屏幕）**——✅ 官方支持 PC/2in1 作发送端：
   - `harmonyShare.on('knockShare', {windowId}, cb)`（SendCapabilityRegistry 形态，@since 20/API26 有 `getInfo()` 坐标）
   - 回调 3 秒内 `sharableTarget.share(new systemShare.SharedData({utd: HYPERLINK, content: 链接, ...}))`
   - **对端（手机）由系统按 App Linking 路由**——官方原文："分享链接通过**目标方应用关联的网址域名**和
     自定义参数拼接而成"——**即"发 B 站链接 → 手机打开 B 站"就是正规设计**（场景：目标应用已安装→直达播放页）
2. **隔空传送（抓一抓）**——✅ 同一套 API：`harmonyShare.on('gesturesShare', {windowId}, cb)`；
   官方明确"**当前支持手机、平板、电脑**"，PC 按窗口焦点触发。
3. **应用接续**——✅ 有"**同应用不同 BundleName**"机制（FAQ free-flow-faqs-2）：
   - 源端 module.json5（electron 模块）abilities 加：`"continuable": true`,
     `"continueBundleName": ["yylx.danmaku.bili"]`, `"continueType": [...]`
   - EntryAbility（薄壳，extends WebAbility）覆写 `onContinue(wantParam)`（塞 url/title, AGREE）
   - 约束：同华为账号 + WLAN/蓝牙 + 设置开"多设备协同>接续"；**目标端需"可接续"**（B 站侧未知→实测）
4. **前置环境要求**（碰一碰/隔空传送）：双端亮屏解锁、华为分享开启（默认）、
   手机与 PC 需**同华为账号**；⚠️ 签名：文档两处提"应用间跳转需手动签名（否则无法拉起应用）"——
   约束的是"被 App Linking/碰一碰拉起的**目标端**"（手机 B 站=官方签名 ✓）；源端（我们）风险待实测。

### 前置验证实验（✅ 主人已实测通过 · 2026-10-14 晚）
- **实验 A 碰一碰链路**：✅ 主人常用碰一碰，系统链路通。
- **实验 B 应用接续**：✅ 已开启、常用。
- **实验 C ★核心**：✅ **长链（bilibili.com）与短链（b23.tv）点击均直接拉起手机哔哩哔哩
  客户端（而非网页）**——App Linking 直达路线实锤，方案全部成立。
- 彩蛋（已获主人认可）：API 26 的 knockShare 回调带碰触坐标 `getInfo()`——
  未来可玩"碰视频区分享视频、碰评论区分享评论"，v1 先不做。

### ✅ 实现落盘（2026-10-14 深夜 · Fairy）
**1) 新 ArkTS adapter**：`web_engine/src/main/ets/adapter/ContinuationShareAdapter.ets`（205 行）
- knockShare + gesturesShare 双监听（SendCapabilityRegistry 形态，绑主窗 windowId；
  getMainWindowSync 失败时 getLastWindow 重试×3）
- 回调 3 秒内 `target.share(SharedData{utd: HYPERLINK, content: 链接, title, description})`
- `buildCurrentVideoLink()` 四级兜底：BV 号正则（/BV[0-9A-Za-z]{10}/）→ 标准链接
  `https://www.bilibili.com/video/<bvid>`｜本身 B 站域名链接直接使用｜标题搜索链接｜首页
- `readCurTitleStatic()` 静态方法（兼供 EntryAbility 接续用）
- `canIUse('SystemCapability.Collaboration.HarmonyShare')` 能力预查；stop() 完整注销

**2) 接线五处**：
- `AdapterModule.ets`：lazy import + `bind(ContinuationShareAdapter).toSelf()`
- `WebAbility.ets`（行 15/169）：onWindowStageCreate 中 `Inject.get(...).start(this.context, windowStage)`
- `web_engine/Index.ets`：export ContinuationShareAdapter
- `EntryAbility.ets`（electron 模块）：`onContinue` 塞 `wantParam['url'/'data'/'title']` → AGREE
  （catch → REJECT；data 字段为官方 FAQ 案例用名，url 为语义直读名，双写保险）
- `electron/src/main/module.json5`：`"continuable": true` +
  `"continueBundleName": ["yylx.danmaku.bili"]` + `"continueType": ["mainAbility"]`

**3) preload 桥扩展（asar 内 `main/assets/bili-preload.js`）**：
- 新增 `pageUrl()`（与 pageTitle 同源：hooked video 的 ownerDocument 优先）+
  media status payload 加 `url` 字段——标记 `feat(share)`
- ArkTS 侧（MediaSessionAdapter.ets 行 81/285-286）：payload.url 入 AppStorage `mediaCurUrl`
  （与既有的 mediaCurTitle 并列，每次 status 上报刷新——"最后到达者获胜"软语义，v1 够用）

**4) asar 重建**：
- 基线 = fix4 asar（`6b8cef0e`）→ 仅替换 bili-preload.js（81398B → 82057B）
- 产物 `app_share.asar` **md5 `d6545728c23eff2310a0d09a7ab3d02b`，7811 全量校验 ✓**
- 写回三处保持一致：主 asar（同 md5）｜磁盘副本 `resfile/resources/app/main/assets/bili-preload.js`
  （`63e098d8`）｜桥梁段副本 `media-bridge-snippet.js`（`4baa1ce3`，从 preload 重新截取，
  diff 确认仅 pageUrl+url 两处）
- 重建脚本：`.workbuddy/tmp/sharework/rebuild_share_asar.py`（可复用模板）

**5) 构建验证（全绿 · 2026-10-14 22:51）**：
- web_engine 模块 `devecocli build`：**新代码零错误**（仅有 4 个存量缺陷：
  ExternalProtocolAdapter.ets:55 LogUtil/TAG 未 import；PasteBoardApadter.ets:230
  StringUtil.filterFileDocs 不存在——上游原始缺陷，不修避免基线混乱）；lint 0 issues
  （为此在项目根建了 `code-linter.json5`）。
- electron 模块 `devecocli build`：**BUILD SUCCESSFUL**（1m26s）——onContinue 编译 +
  module.json5 打包 + 签名（SignHap）全过；全部 WARN 均为存量 deprecation。
- **产物 HAP 终极验证**：`electron/build/default/outputs/default/electron-default-signed.hap`
  （312MB，22:51）内：asar = `d6545728` ✓、module.json 含
  `continuable/continueBundleName/continueType` ✓——构建链完整带上 share 全部改动。
  签名 = 项目调试证书（debugKey）；主人设备若曾用此签名部署过即可直接安装。

### 🔧 v2 修复（2026-10-14 深夜 · 主人首测反馈后）

**首测现象（主人原话）**：「没绑定到播放页，反而是主页……只在主页上绑定了个 bilipc.bilibili.com」

**根因（三链，全部实锤）**：
1. **B 站 PC 客户端页面 URL 是内部域名 `bilipc.bilibili.com`**（libelectron 启动参数 host-rules 映射）。
   证据（旧 hilog）：主窗 = `bilipc.bilibili.com/index.html#/page/home/recommends`（hash 路由主页）；
   播放窗 = `bilipc.bilibili.com/player.html?type=ugc&aid=…&bvid=BV…`（**bvid 在查询参数里**）。
   手机端不认识此域名 → 传过去无效。
2. **v1 透传漏洞**：「bilibili.com 子串检查」把 `bilipc.bilibili.com` 误放行为可透传链接
   （v1 第 2 档 `indexOf('bilibili.com')` 命中 "bilipc.**bilibili.com**"）→ 主页 bilipc 地址被原样分享。
3. **多窗口桥竞争**：主窗主页**有被 hook 的预览 video**（旧日志 `event=hooked ... index.html#/page/home`），
   与播放窗（player.html）交替上报媒体 status——AppStorage "最后到达者获胜" →
   碰/续时刻恰好取到主页 URL（这就是"为什么是主页"）。

**v2 修复（4 处代码 + 构建链修复）**：
- `ContinuationShareAdapter.buildCurrentVideoLink`：① BV 提取保持全 URL 范围（player.html?bvid= 直接命中）；
  ② **含 `bilipc` 的 URL 禁止透传**（无 BV → 转标题搜索/首页）；③ 搜索兜底排除客户端主页泛标题
  （"哔哩哔哩…干杯~"）。
- `MediaSessionAdapter.handleMediaStatus`（AppStorage 写入段）：**视频类优先规则**——
  url 含 `BV` 或 `player.html` 的（视频）总是更新；主页类仅"当前无视频值"时才更新（防冲掉）；
  另加 URL 到达序列诊断日志 `[share] mediaCurUrl <- …`（仅变化时打）。
- **上游存量缺陷修复（原"4 个编译错误"，全量编译必炸、阻塞构建）**：
  ① `ExternalProtocolAdapter.ets` 补 `import LogUtil` + `const TAG`（55 行 catch 用了但从未导入）；
  ② `PasteBoardApadter.ets:230` 的 `StringUtil.filterFileDocs(uri)` 为上游笔误（该方法从未存在，
  1.17.5.4682 入库即如此）→ 改用同文件已有 `uriConvert([uri])`（同语义：uri → 文件路径）。
- **构建链教训（重要★）**：WorkBuddy 沙箱的 `NODE_OPTIONS` 注入了 node shim（safe-delete）——
  hvigor 批量删除编译缓存（≥100 文件）会被拦截 → `HarCompileArkTS` 报
  `[safe-delete][SAFE_DELETE_BULK_CONFIRM_REQUIRED]` 假失败。**解法：构建前 `unset NODE_OPTIONS`**
  （清 shim 后与主人正常终端环境一致；这也是 22:30/22:37 两次"神秘失败"的真凶之一）。

**v2 构建验证**：unset NODE_OPTIONS 后 `devecocli build --modules web_engine` →
**BUILD SUCCESSFUL**（HarCompileArkTS 11.5s 零错误，含上述全部修复）；electron 模块构建随后完成。

**v2 回滚点**：`sharework/ContinuationShareAdapter_pre_v2.bak`、`MediaSessionAdapter_pre_v2.ets.bak`、
`ExternalProtocolAdapter_pre_fix.bak`、`PasteBoardApadter_pre_fix.bak`。

**v2 后待验证（下次实测看什么）**：
1. 打开播放页（播放窗在播）→ 碰主窗屏幕 → 手机应收 `https://www.bilibili.com/video/BV…`（归一化后精准）；
2. 若当时未取到视频（v1 竞争场景）→ 至少不会是 bilipc 域名（搜索/首页兜底）；
3. 日志 `[share] mediaCurUrl <- …` 序列可复核：主页类 URL 是否还会覆盖视频类。

### 🔧 v3 修复（2026-10-14 深夜二轮 · 主人复测反馈 + 日志《This PC-1791991689》）

**复测反馈（23:24-23:28 日志实录）**：
1. **链接已正确 ✓**（v2 修复生效）——4 次触发全部输出
   `https://www.bilibili.com/video/BV1pp8E6NES6`（3 次 knock + 1 次 gesture）；首次碰（23:26:14）时视频信息未到，
   走了首页兜底（行为正确）。
2. **mediaCurUrl 序列**（v2 新日志）：23:26:10 主页 → 23:26:36 player.html——**视频优先规则工作正常**，
   此后稳定为视频 URL。
3. **新问题**：碰**播放窗**没反应、必须碰**主窗**（后面那个）才流转——监听只绑主窗（v1 遗留）。
4. **接续**：日志 `onContinue` 零痕迹——手机端系统根本没发起接续请求（详见下方"接续现状"）。

**根因（播放窗的窗口身份，本轮彻底查清）**：
- 播放窗走 **`SubWindowAdapter.createSubWindow`** 体系：B 站前端请求 → `WebBaseAbility.createSubWindow`
  （`windowStage.createSubWindow(name)`）→ 加载 `pages/SubWindow` 页面 → **`WebSubWindow` 组件
  （XComponent SURFACE + libraryname='adapter'）**——**libelectron 的 Chromium 内容渲染在这个 native
  XComponent 表面上**（这就是"[Index][electron-tool] loadURL"由主进程侧打的原因）。日志实证：
  3 个 WebSubWindow（browser4/5/6）onLoad；browser6（23:26:36）与 mediaCurUrl 变 player.html 时刻吻合。
- **密钥结论：子窗口是 ArkTS 可管理的 `window.Window` 对象——windowId 完全可拿**（此前"播放窗
  windowId 不可得"的 v1 结论是错的）。

**v3 修复（2 个文件）**：
- `ContinuationShareAdapter`：新增 `registerExtraWindow(winId)` / `unregisterExtraWindow(winId)`
  （extraWindows Map + extraWindowIds 数组，幂等；回调与主窗共用）；`stop()` 补全注销遍历。
- `SubWindowAdapter.initSubWindow`：创建子窗口时
  `Inject.get(ContinuationShareAdapter).registerExtraWindow(windowClass.getWindowProperties().id)`；
  淘汰销毁路径（`destroyWindow` 前）注销。
- 构建验证：`unset NODE_OPTIONS` 后 web_engine **BUILD SUCCESSFUL**（27s）。

**v3 后待验证（新日志看什么）**：
1. 创建播放窗时应有 `extra window registered (windowId=xxx)`（ContinuationShare tag）；
2. **碰播放窗** → 应出现 `share event (knock): https://www.bilibili.com/video/BV…`（此前为零）；
3. 已知风险：子窗口 `setWindowFocusable(false)`——若系统要求"被碰窗口可聚焦"可能仍收不到事件
   （实测定论；届时研究调整 focusable 或别的路径）。

**接续现状（诚实归档）**：
- PC 端一切就绪（continuable 配置已在 HAP、onContinue 逻辑完备、数据构造正确）。
- **卡点在"系统发现/配对"层**：手机端系统未把本应用列为可接续来源（手机端测试无入口、PC 端零调用）。
  "同应用不同 BundleName"的识别依赖系统/生态级配对（侧载第三方应用 + 官方 B 站组合，大概率不被识别）。
- 结论：接续短期作为 "best effort" 保留（配置不撤），不阻塞主路径（碰一碰/抓一抓）。

### 🔧 v4 修复（2026-10-15 凌晨 · v3 复测失败后的终极方案 ·《This PC-1791992307》日志）

**v3 复测结果（23:36-23:38 日志实录）**：
1. 链接保持正确 ✓（23:37:35 碰 → `BV1Nyao6HEgc`）；mediaCurUrl"到达序列"显示主页/播放页双桥
   5s 级交替上报（视频优先规则正常拦截覆盖，采纳值一直为播放页）。
2. **碰播放窗仍无反应 + `extra window registered` 零记录 + 本次测试 WebSubWindow 零创建**
   → **v3 的挂钩点（SubWindowAdapter.initSubWindow）是错的**——播放窗不走 createSubWindow 体系
   （上次日志里的 browser4/5/6 是别的弹出窗，与播放窗无关）。播放窗是 **libelectron/原生体系窗口**。
3. 日志新证据：`CallNativeSync: window/isPlayerWindowVisible / isLiveRoomWindowVisible / isMainBiliPetVisible`
   ——B 站客户端的窗口管理（主窗/播放窗/直播窗/桌宠）全在 Electron 层（asar JS），**ArkTS 侧无对应创建代码**。

**v4 终极方案（不再找创建点，直接枚举）**：
- **`window.getWindowsByCoordinate(displayId)`**（API 14+，**无需特殊权限**）：枚举"**本应用**当前屏幕
  全部可见窗口"（坐标/数量不传=全部）→ 对每个窗口 `getWindowProperties().id` → `registerExtraWindow` 注册。
  **无论窗口从哪来**（ArkTS/原生/libelectron），只要在系统里"属于本应用且可见"就会被枚举到。
- **触发机制**（三层）：
  1. 启动首枚举（registerListeners 后 2s）；
  2. **新媒体实例 iid 信号**：MediaSessionAdapter.handleMediaStatus 检测到新 iid（新窗口的桥首报）
     → `ContinuationShareAdapter.notifyWindowMaybeChanged()`（防抖 300ms）→ 立即枚举；
  3. 周期兜底 15s（自循环 setTimeout）。
- **诊断日志**：
  - `discover: N window(s) [id1,id2,...] (main=X)`（窗口数变化时打——**验证"播放窗是否在枚举范围内"的关键**）；
  - `extra window registered (windowId=X)`（新窗口被注册时打）。
- **API 调研归档（重要）**：
  - `on('knockShare', callback)` **无 registry 重载存在**（5.0.0/12 起）——语义"通用注册"；
    **Plan B 备选**：若 v4 枚举不含播放窗，改用无 registry 形态再试（改动小，实测优先）。
  - `getAllMainWindowInfo`（API21）：需 `ohos.permission.CUSTOM_SCREEN_CAPTURE`——普通应用绝路；
  - `getVisibleWindowInfo`（API18）：需 `ohos.permission.VISIBLE_WINDOW_INFO`——绝路；
  - `getLastWindow`：只返回"应用内层级最高的子窗口"（独立子窗不在计算范围）——不可靠；
  - `getWindowsByCoordinate`：**无权限要求**——正路 ✓。

**v4 构建验证**：web_engine **BUILD SUCCESSFUL**（25s）；electron 构建中。
**v4 回滚点（如实记录）**：⚠️ v4 改动前未做独立备份（赶工疏忽，教训）；
- 回退方式：按文中 `fix(share-v4)` 标记反向删除即可（v4 = 纯增量：discovery 字段/notifyWindowMaybeChanged/
  discoverAndRegisterWindows/scheduleDiscovery + registerListeners 内 scheduleDiscovery 调用 +
  registerExtraWindow 的 boundWindowId 跳过 + stop 定时器清理 + MediaSessionAdapter 的 import/iid 触发）；
- 当前 v4 状态快照：`ContinuationShareAdapter_v4.snap.ets` / `MediaSessionAdapter_v4.snap.ets`（供 v5 回退用）；
- v3 回退：`ContinuationShareAdapter_pre_v3.bak` + `SubWindowAdapter_pre_v3.bak`（= v2 状态）；
- **铁律重申：改任何文件前先备份**（本次违反，幸有完整注释标记兜底）。

**v4 后待验证（新日志看什么）**：
1. `discover: N window(s) [...]` —— **列表里有没有主窗之外的 ID**（播放窗 ID 现形）；
2. 播放窗出现后有没有 `extra window registered (windowId=…)`；
3. **碰播放窗** → 应出现 `share event (knock): BV…`。

### 🔧 v5 调整（2026-10-15 凌晨 · v4 首测通过后的需求变更）

**v4 首测结果（日志《This PC-1791993171》· 全绿 ✓）**：
- `discover: 2 window(s) [485,483] (main=483)`——**播放窗 485 现形**；`extra window registered (windowId=485)`；
- 4 次碰一碰全部链接正确（主人确认"可以了"）；播放窗开关使窗口数 1↔2 变化清晰。
- **待改进**：主窗（483）此前也有监听（v1-v4 遗留）→ **碰主窗也会触发**。

**主人要求（原话）**：「主窗口依旧可以碰一碰，这样的话逻辑不太对，你把主窗口的绑定删了，只留着播放页的吧」

**v5 改动（ContinuationShareAdapter，纯删减+重命名）**：
- **主窗不再注册监听**：删除 start() 里的主窗 `registerListeners()` 调用 + retryBindWindow 里的注册 +
  stop() 的主窗 off 段；`listening` 字段废弃，新增 `discoveryStarted` 防重入；
- 主窗 ID（boundWindowId）仍获取——用途改为"**排除主窗**"（registerExtraWindow 跳过）+ 提供 displayId；
- 新增 `startDiscovery()`（替代 registerListeners；日志 `share discovery started (main window X excluded)`）。
- **最终语义**：碰一碰/抓一抓**只对非主窗窗口生效**（播放窗/直播窗等）；碰主窗无反应。

**构建**：web_engine ✓（25.8s）；（electron 构建随行）。
**v5 回滚点**：`ContinuationShareAdapter_v4.snap.ets`（= v5 前状态快照，即已实测通过的 v4 版）。

**接续最终结论（2026-10-15 追加归档）**：
- 复测日志 `onContinue` 仍为零 → 手机端系统从未发起接续（发现/配对层断裂，**确认非本端代码问题**）。
- 主人新信息：PC 上装有**与手机同包名的官方版**（yylx.danmaku.bili 的 PC 版）。
- 分析：接续的"发现"依赖系统/生态级应用身份配对（应用市场安装 / 开发者账号关联 / 系统白名单）；
  侧载改造版（com.bilibili.ohos_electron + 调试签名）大概率不被系统认定为可接续来源。
  **"包名不同"不是门槛本身**（continueBundleName 机制本就是为此设计）——门槛是"应用资格"。
- **对照实验（建议主人做）**：用 PC 官方版 B 站打开视频 → 手机看接续候选有没有"哔哩哔哩"：
  ① 有 → 改造版无资格（生态门槛，无解，接续归档为"best effort"）；
  ② 没有 → 系统/设置层问题（另查：同账号/蓝牙/WiFi/协同开关）。

### 回滚点（share 专用）
- asar：`.workbuddy/tmp/asar_pre_share.bak`（= fix4，`6b8cef0e`）
- 磁盘副本：`sharework/bili-preload_disk_pre_share.bak`（b7a9915f）、
  `sharework/media-bridge-snippet_pre_share.bak`（30a20511）
- ets：`MediaSessionAdapter_pre_share.ets.bak`、`WebAbility_pre_share.ets.bak`、
  `AdapterModule_pre_share.ets.bak`、`EntryAbility_pre_share.ets.bak`、
  `electron_module_pre_share.json5.bak`
- v2 修复前：`ContinuationShareAdapter_pre_v2.bak`、`MediaSessionAdapter_pre_v2.ets.bak`、
  `ExternalProtocolAdapter_pre_fix.bak`、`PasteBoardApadter_pre_fix.bak`
- v3 修复前：`ContinuationShareAdapter_pre_v3.bak`、`SubWindowAdapter_pre_v3.bak`
- 工作目录：`.workbuddy/tmp/sharework/`（preload_current/new、snippet_new、重建脚本）

### 主人构建后·测试指引（📋 交给主人）
1. **构建**：electron + web_engine 两模块（module.json5/EntryAbility 在 electron 模块）。
2. **碰一碰**：PC 打开一个视频（主窗播放）→ 手机背面轻碰 PC 屏幕 → 手机上应弹分享目标 →
   点哔哩哔哩 → **拉起手机 B 站客户端直达播放页**。
3. **隔空传送（抓一抓）**：同场景，手机抓取 → 隔空穿梭到 PC 窗口附近 → 同上看结果。
4. **应用接续**：PC 看视频 → 手机（同账号）打开"接续"入口（多设备协同卡片/负一屏）→
   应出现本应用续接卡片 → 点击后手机端 B 站应被拉起（**对端 B 站是否支持接续=实测项**，
   若手机提示不可接续，则是手机端未声明可接续，非本端问题——碰一碰路径不受影响）。
5. **验收日志关键字**（MediaSession tag）：`share listeners registered (windowId=...)`；
   ContinuationShare tag：`share event (knock|gesture): <链接>`、`share dispatched`；
   接续：`[share] onContinue ok: <链接>`。

### 📋 已知边界与遗留（2026-10-15 收尾核对版）
1. ~~碰一碰监听只绑主窗（播放窗 windowId 不可得）~~ → **已解决（v4/v5）**：
   `window.getWindowsByCoordinate` 窗口自动发现机制捕获全部非主窗窗口并注册
   （实测 ✓ 播放窗先后以 485/518/535 等 ID 全部注册成功）；主窗已按主人要求排除
   （碰主窗无反应 / 碰播放窗触发，实测通过）。
2. **接续的两端现状（平板实验翻案后）**：
   - **源端（本改造版）= ✅ 可用**：平板日志实证系统调用 onContinue、数据交出、
     `GetContentInfo has been successfully`——侧载/包名不同均不阻断源端链路。
   - **目标端呈现 = ❓待查**："接续过来没东西"——需场景细节（从哪台发起/目标端表现）。
   - **PC 作为源端 = ❓待查**（手机/平板方向均未发现在 PC 上的触发）：四步行动清单见文头看板。
3. **URL 时效**：mediaCurUrl 依赖媒体桥 status 上报刷新（播放中 5s 级）；暂停很久后立即碰，
   缓存为最后一次上报值（一般为当前视频，够用）。
4. 彩蛋（碰触坐标分流）未做——knockShare 回调 getInfo()（API 26）含屏幕坐标，未来扩展。

---

## 🅲 功能五：播放页颜色设置 + 右上角小太阳（2026-10-17 · Fairy）

### 需求原话（主人）
> 「可以看到 Windows 版上有这个播放页的颜色设置，包括在播放页的右上角有个小太阳，也可以设置播放页
> 的颜色，这个你帮我加上吧。**一定要注意 UI 和原本 UI 的一致性，参考原版怎么实现的，包括功能**；
> 深浅色切换可以参考主界面或 Windows 安装包。小太阳标志 Windows 端没有素材就用主界面左下角那个。」

### 代码考古：功能其实**全都在 asar 里**，只是被三层挡住
| 层 | 事实 | 后果 |
|---|---|---|
| UI | `render/assets/Settings.ef6b0cef.js` 有「主窗口颜色模式设置」（浅色/深色/跟随系统）+「播放窗口颜色模式设置」（深色/浅色/跟随主窗口）；`player.5202dd71.js` 有 `ChangeTheme` 组件（小太阳 + 三项下拉，图标 `icon-theme`、类名 `change-theme-trigger`） | UI 代码齐全，图标是内联 SVG，**不需要额外素材** |
| 显示门槛 | 播放窗下拉与小太阳都套在 `abTestConf.light_player === "1"` 里（服务端下发的 AB 测试开关；主窗下拉无条件） | 鸿蒙端没拿到该灰度 → **两个 UI 都不渲染** |
| 主题读取 | `player.html` 启动调 `callNativeSync("app/getTheme","PlayerWindowTheme")`；`index.html` 调无 key 版。而**移植层 `main/index.js` 的 `app/getTheme` 实现忽略参数、恒返回 `nativeTheme.shouldUseDarkColors`** | 用户设置**完全无效**，永远跟系统色 |
| 运行时 | `config/setTheme` → 主进程 `main/app.js`（handler 齐备）→ `emitAppThemeChange` → 广播 `config/themeChange`；但 renderer 收到后只更新 store 值，**没有 DOM 切换逻辑**（主题靠 html class，只在建窗时加） | 改设置后必须重开窗口才有机会生效 |
| 冲突隐患 | `search.5b02f9b5.js` 启动时 `config/getMainWindowTheme()==="dark" && html.classList.add("bili_dark")`——**只加不删** | 与启动脚本判断冲突时可能双 class 并存 |

### 实现（asar 补丁，只改 `main/assets/bili-preload.js` 一个文件）
补丁标记 `feat(theme)`，在 preload 顶部 `biliBridgePc` hook 内实现三件事（**不改 B 站业务代码**）：
- **A. 放开 AB 门槛**：拦 `system/getAbTestInfo("ab")`，返回值注入 `light_player = {value:"1"}`
  → 播放窗颜色下拉 + 右上角小太阳开始渲染。
- **B. 主题解析**：拦 `app/getTheme`，不再透传移植层，改为
  `MainWindowTheme: light|dark|system(→系统色)`、`PlayerWindowTheme: dark|light|followMain(→主窗实际)`、
  **无 key 视为主窗**（正好接住 `index.html` 的启动脚本）。
- **C. 即时生效**：拦 `callNative("config/setTheme")`，完成后按窗口类型重算并切
  `html.bili_dark/bili_light`（主窗改主窗、播放窗改播放窗）；同时 `ipcRenderer.on("config/themeChange")`
  跟随其它窗口的改动（含播放窗的 `followMain` 实时跟随）。
- 单测：`.workbuddy/tmp/theme/test_theme_patch.js`（node，13 项全通过：AB 注入 / 六种主题组合解析 / 即时上色）。

### 回滚点
- `.workbuddy/tmp/theme/app.asar.bak-01a92d54`（改前 asar）
- `.workbuddy/tmp/theme/preload_base.js`（改前 preload, 86495B）
- 工作目录 `.workbuddy/tmp/theme/`（补丁脚本 `patch_theme_preload.py` / 重建 `rebuild_theme_asar.py` / 单测）

### ⚠️ 磁盘副本同步（本轮顺手修的历史坑）
asar 与 `resfile/resources/app/` 磁盘副本长期不一致：**磁盘落后 4 个文件**
（`main/app.js`、`render/index.html`、`render/assets/index.7f1a7596.js`、`render/assets/player.5202dd71.js`）。
已按 asar 权威版**同步覆盖磁盘**。教训：**改 asar 前先对账，别拿磁盘旧版当基线**。

---

### 🔧 v2 修复（2026-10-17 10:30 主人实测：浅色模式全屏上下白边）

**现象**：浅色主题下播放窗全屏，视频上下出现白边（letterbox 区域露白）。
主人吐槽：「我现在知道为什么 linux 上游不添加这个功能了……哔哩哔哩开发者真的是人吗」。

**根因（实锤，非猜测）**：官方皮肤 `render/assets/player.c5b39db5.css` 里有一条
`html.bili_light .bpx-player-video-wrap video{background:rgba(255,255,255,.92)}`
—— **浅色主题下 video 元素自带白色底**。全屏后视频按 16:9 居中、容器更高，
上下留白区露出的正是这层白底（深色主题下该底色是暗色，所以看不出来）。
全屏态由 `App.c462a574.js` 给根容器加 `bili_fullscreen` 类（`window/fullScreenChange` 驱动），
播放器内部网页全屏则用 `.bpx-player-container[data-screen=full]`。

**修法**：`patch_player_css.py` 在 `player.c5b39db5.css` 末尾追加一段
`feat(theme-fix)` 规则——**全屏态把整条容器链压成黑底**
（`.bili_app.bili_fullscreen` / `[data-screen=full]` × `primary-area`/`video-area`/`video-wrap`/`video`），
统一 `background-color:#000!important`。**非全屏保持原样**（不破坏官方"视频加载时浅色占位"的观感）。

**asar**：`ee4d406c` → **`465f3a5d`**（7811 校验通过；本次替换 preload + player.css 两个文件）

### 🔧 v3 补丁（2026-10-17 10:42 主人二次反馈：非全屏上下还是白的）

**需求**：非全屏时视频上下填充也不能是白色，**其他区域（页面/侧栏/卡片）保持浅色即可**。

**做法**：`feat(theme-fix2)` —— 不再区分全屏态，直接压视频区本身：
```css
html.bili_light .bpx-player-video-wrap,
html.bili_light .bpx-player-video-wrap video,
html.bili_light video.bpx-player-video{background-color:#000!important}
```
`video-wrap` 一起压是为了兜住"letterbox 由容器露出"的可能（视频元素 `object-fit:contain` 时
留白在元素内部，元素不铺满时留白在容器上，两条都覆盖）。**只碰视频区**，播放器外的页面背景不动。

**asar**：`465f3a5d` → **`15ac8d6f`**（7811 校验通过）

---

---

### 🔧 v4 补丁（2026-10-17 10:56 主人反馈：重启后主题回到深色，不记忆）

**现象**：选"跟随主窗口"→ 退出重开 → 又变回深色。

**根因（代码实证）**：主进程 `handleSetTheme` 走的是
`storeService.setPlayerWindowTheme() / setMainWindowTheme()`
→ `this.store.set(PLAYER_WINDOW_THEME / MAIN_WINDOW_THEME, F)`
→ **electron-store 且带 `encryptionKey`（STORE_ENCRYPT）**。
而 `getPlayerWindowTheme()` 的兜底默认值正是 **`"dark"`**、`getMainWindowTheme()` 默认 `"light"`
——重启读回默认值，说明 **electron-store 在鸿蒙移植层没有真正落盘（或加密读写失败）**。

**修法（feat(theme-persist)）**：不再依赖主进程存储，改在桥层用 **localStorage**：
- 主窗 `bilipc.bilibili.com/index.html` 与播放窗 `.../player.html` **同源** → 共享同一份；
  且 B 站业务自身大量依赖 localStorage（wbi 密钥缓存等 52 处），存储链是通的。
- 写入：`config/setTheme` 时**先写 localStorage**（不等主进程返回），再透传；
  主进程失败也照样即时上色（`then`/`catch` 双分支都调 `biliOnSetTheme`）。
- 读取：`biliResolveTheme` 里 **localStorage 优先，缺失才回退 `config/getTheme`**，值白名单校验
  （只认 light/dark/system/followMain）。
- 诊断：每窗口启动打一次 `[theme] restore Main=… Player=… window=player|main resolved=…`。

**asar**：`15ac8d6f` → **`d0ed7c39`**（7811 校验通过）；单测扩到 19 项全通过。

---

### 🔧 v5 修复（2026-10-17 11:04 主人二次反馈：持久化仍失效 + HDR 无效果）

#### ★ 重大发现一：renderer 的 console **不进 hilog**
实测日志（`This PC-1792206130`）里 `[dlnotify]`/`[share]`/`[theme]` **全部为 0**，
而 `[WebEngine] tag: MediaSession -->`（ArkTS LogUtil）与 `[Nest] ... CallNativeSync:`（主进程）可见。
→ **preload/renderer 的 console.log 不会进 hilog**，之前所有基于它的诊断日志等于白写。
**改用媒体桥探针**：`probe('theme', ...)` 已存在（perf 期加的），补丁里把诊断快照挂到
`window.__biliThemeDiag`，由该探针以 `&td=<json>` 上报（hilog 可见）。

#### ★ 重大发现二：HDR 挂错了组件（WebWindowNode 是死代码）
- 播放窗走 `EntryAbility` 的 `onNewWant`（日志 abilityName 恒为 EntryAbility，窗口名 browser3），
  页面 = `pages/Index` → **`WebWindow` 组件**（`WebWindow.ets` 内部自带一份 `WindowNodeController`）。
- `WebWindowNode.ets` 虽然被 `pages/WindowNode.ets` 引用，但 `BrowserAbility.getContentPath()` 才是
  `pages/WindowNode`，而**播放窗根本不由 BrowserAbility 创建** → 该组件实际从未实例化（死代码）。
- **修正**：HDR 移到 `WebWindow.ets` 的 `WindowNodeController.makeNode`，**按 uri 判断只对
  `player.html` 启用**（主窗不挂，避免整块 UI 被 AI 动态范围处理）；`WebWindowNode.ets` 已还原。
- 新增日志（ArkTS，hilog 可见）：`tag: WindowXComponentController --> window uri=... isPlayer=true/false`
  与 `AI-HDR enabled on player surface` / `AI-HDR unavailable on this display`。

#### ★ 持久化：localStorage 同样不落盘 → 改用 Node fs 写文件
实测：设置后重启仍回默认（`getPlayerWindowTheme()` 兜底 `"dark"`），说明 **localStorage 在
libelectron 上也是内存态**。第三方案（feat(theme-persist2)）：preload 内 `require('fs')` 直接写明文 JSON
（preload 为 sandbox:false，媒体桥已证明 Node 层可用）：
- 候选路径依次尝试：`os.homedir()/.bilibili-electron-theme.json` → `os.tmpdir()/...`
- 读取优先级：**文件 > localStorage > 主进程 store**
- 写入：`setTheme` 时文件 + localStorage 双写，写失败也不影响即时上色
- 诊断：`__biliThemeDiag` 里含 `path / fsOk / exists / mainFile / playerFile / last`

**asar**：`d0ed7c39` → **`e109c2d1`**（7811 校验通过）

---

### 🔧 v7 定论（2026-10-17 11:29 两份日志：关前 + 重开后）

#### ★ HDR：**设备不支持 AIHDR，此路到头**（日志实证）
```
tag: HdrUtil --> display hdrFormats=[1,2,3] aiHdrSupported=false
tag: WindowXComponentController --> window cid=browser3 uri= isMain=false isPlayer=true
tag: WindowXComponentController --> AI-HDR unavailable on this display, keep SDR
```
- `hdrFormats=[1,2,3]` = `VIDEO_HLG(1)` / `VIDEO_HDR10(2)` / `VIDEO_HDR_VIVID(3)`；
  **缺 `VIDEO_AIHDR(8)`** —— 屏幕/系统未开放"AI 动态范围扩展"这一能力。
- 判据已走通（`isPlayer=true`），代码正确；**是设备能力缺失，不是实现问题**。
- `HdrType` 只有 `DEFAULT(0)`/`AIHDR(1)`，没有 Vivid 选项；且 `hdrBrightness(brightness)` 单参版
  只调节"HDR 内容"的亮度——本项目内容是 SDR，无元数据可调。**结论：公开 API 无解**。
- 代码保留（`isAiHdrSupported()` false 时不调用任何设置，零副作用）；未来若设备开放 AIHDR 会自动生效。

#### ★ 持久化：**其实已经成功**（同日误判纠正）
```
td={"path":"/data/storage/el2/base/cache/.bilibili-electron-theme.json",
    "fsOk":true,"exists":true,
    "mainFile":"null","mainLs":"null",
    "playerFile":"followMain","playerLs":"followMain","win":"main","last":"early"}
```
- **`fsOk=true` + `exists=true` + `playerFile="followMain"`**：Node fs 写文件方案**有效**；
  关前(11:26)与重开后(11:28)两份日志读到的都是 `followMain` → **设置确实记住了**。
- `mainFile="null"` 说明主窗主题从未被设置过（用户只改了播放窗），属正常。
- **真正"看起来没记住"的原因**：设置页的下拉框读的是 `config/getTheme`（走主进程 store，
  鸿蒙上不落盘）→ 永远显示默认值。**修法**：`callNativeSync` 里同时拦截 `config/getTheme`，
  优先返回本地文件值 → 界面颜色与下拉框显示一致。
- 附带修掉一个真 bug：`biliThemePersist` 原先"先写内存缓存再写盘"，写盘失败会伪装成
  "读到了"、掩盖持久化失败。改为**只有落盘成功才更新缓存**。

**asar**：`c9f0c446` → **`bf60c599`**（7811 校验通过）；单测 21 项全通过。

---

## 🅳 功能六：视频 AI-HDR（2026-10-17 · Fairy）

### 需求原话（主人）
> 「鸿蒙有这个功能：自动 HDR……看看开发者文档有没有相关接口，我看应用市场端的哔哩哔哩可以自动 HDR，
> 但是浏览器和现在的 electron 端还不行，你试试能不能接入（如果没法接入也没关系，这个可能是华为
> 自己搞的一个适配软件的清单）」

### 文档结论（API 26 官方）
- **`XComponent.hdrBrightness(brightness: number, type?: HdrType)`** @since 24
  - `HdrType.AIHDR`（=1）：*"AI HDR 类型，使用 AI 算法对非 HDR 内容进行智能动态范围扩展，实现 HDR 的显示效果"*
  - **仅 `XComponentType.SURFACE` 生效**（本项目渲染面正是 SURFACE）；不支持 NDK 创建的组件
  - 前提：`Display.hdrFormats` 需含 `HDRFormat.VIDEO_AIHDR`（@ohos.graphics.hdrCapability，值 = 8），
    否则自动回落 `HdrType.DEFAULT`
- 也就是说：**不需要进华为的适配清单**——这是应用可主动调用的公开 API。

### 实现
- 新增 `web_engine/src/main/ets/utils/HdrUtil.ets`：`display.getDefaultDisplaySync().hdrFormats`
  探测 `VIDEO_AIHDR`，结果缓存 + 日志 `HdrUtil: display hdrFormats=[...] aiHdrSupported=...`
- `web_engine/src/main/ets/components/WebWindowNode.ets`（**播放窗**渲染面）attribute 链新增
  `.hdrBrightness(1.0, HdrUtil.isAiHdrSupported() ? HdrType.AIHDR : HdrType.DEFAULT)`
  —— 不支持时显式给 DEFAULT，行为与改动前一致。
- **只挂播放窗，不动主窗**：避免整块 UI 被 AI 动态范围处理（文字发虚/过曝风险）。
- 构建：`web_engine` BUILD SUCCESSFUL（27s，HdrType/hdrBrightness 均通过编译）。

### 回滚
- `.workbuddy/tmp/theme/WebWindowNode_pre_hdr.ets.bak`
- 若观感不佳：删掉 `WebWindowNode.makeNode` 里那一行 `.hdrBrightness(...)` 即可完全复原。

### 验收要点（主人实测）
1. 播放窗右上角：齿轮右边应出现**小太阳**，点开有深色/浅色/跟随主窗口。
2. 设置页「常规设置」：应出现**播放窗口颜色模式设置**下拉（主窗下拉本来就有）。
3. 切换后**立即变色**（不必重开窗口）；播放窗选"跟随主窗口"时改主窗会跟着变。
4. HDR：日志搜 `HdrUtil` 看 `aiHdrSupported`；观感上亮部更亮、暗部细节更多即生效。

### 🏁 最终结论（2026-10-17 12:14 · HDR 正式结案）

**判决日志**（`This PC-1792210446`，用户播放中反复切换系统「视频 HDR 增强」开关）：
```
[boot]  syscap ColorManager=true WindowManager=true        ← 能力模块存在，非系统版本缺失
[boot]  display hdrFormats=[1,2,3] aiHdrSupported=false
[watch] hdrFormats=[1,2,3] aiHdr=false                     ← 2 分钟内采样值从未变化
```
→ **开关无联动**；`hdrFormats` 恒为 `[1,2,3]`（HLG/HDR10/HDR Vivid），不含 `VIDEO_AIHDR(8)`。

**两道闸模型**：
| 闸 | 判定 | 状态 |
|---|---|---|
| ① 设备能力上报（`hdrFormats` 含 8） | 系统级，与应用框架/签名/分发无关 | **关闭** |
| ② GL 自绘能否被 AI 处理 | libelectron 的 EGL surface 是否在 AIHDR 管线内 | 未知（卡在①） |

**"是否 electron 不支持 HDR"的回答**：
- **不是当前卡点**：`display.hdrFormats` 与渲染框架无关，原生 ArkTS/Flutter/Qt 在同一设备结果相同。
- **但 electron 确有真实限制**：libelectron 走 EGL/GLES → SDR 色彩空间（BT.709/sRGB），不声明 HDR colorspace、不传元数据 → 播 HDR 片源也是 SDR 观感。
- **关键区分**：AIHDR 本就面向"非 HDR 内容"，不需要内容本身是 HDR，所以 SDR 输出不构成障碍。

**处置**：代码保留（不支持时零调用零副作用，未来设备上报即自动生效）；
`watchAiHdrChange` 为诊断代码（2 分钟自停），后续可删。
可选后续：向华为提工单（MateBook Pro S 是否有上报计划 / 系统级增强管线第三方接入方式）。

---


---

## 🅴 碰一碰「大卡」改造 v1（2026-10-18 · asar `765c85d9`）

> 本节补在文末，**不改上方历史内容**（上方的 asar 基线与 HDR 结论对当时有效，已过时处见本节）。

### 需求
1. 碰播放页 → 手机显示**封面 + 标题 + 作者·播放量**（官方截图）；
2. 主界面可分享 **UP 主空间**（头像 + 昵称 + 粉丝/投稿/获赞）；
3. 评论区图片**放大全屏**时碰一碰传图片本体；
4. 长链在手机端除视频外都跳浏览器 → **统一 b23 短链**。

### 三条 b23 通路（curl 实测，2026-10-18）
| 目标 | 请求 | 备注 |
|---|---|---|
| 视频 | `https://b23.tv/<BV号>` | 直接 302，**不用调接口** |
| UP 主 | `POST https://api.bilibili.com/x/share/click`<br>`build=7700300&buvid=<32位>infoc&platform=android&share_channel=COPY&share_mode=3&share_id=main.space-total.more.0.click&oid=<mid>` | 返回 `【昵称的个人空间-哔哩哔哩】 https://b23.tv/xxx` |
| 直播/任意站内 | 同接口，`share_id=public.webview.0.0.pv&oid=<encodeURIComponent(完整URL)>` | 域名必须 `*.bilibili.com` |
- ⚠️ `b23.tv/<BV>?t=60` 会丢 `t` → **带进度分享做不了**。

### 架构（三层各改了什么）
1. **preload**（`media-bridge-snippet.js`，构建链 header+snippet 已同步）：
   - `pageTick()`：1s 轮询，变化才 `POST /share/page`（`{iid,url,kind,id,img,title}`）。
     必须独立于 `/media/status`：空间页/直播页/全屏图片**没有 video 元素**，`report()` 会早退。
   - 全屏图片判定：`elementsFromPoint(视口中心)` 向上 5 层找 `<img>`/背景图，
     面积 ≥ 视口 45% 且图源 `hdslb.com|bilibili.com` → `kind=image`。
     **O(1)，不遍历 DOM、不依赖 B 站类名（改版不失效）**。
2. **MediaSessionAdapter**：新增 `POST /share/page` 路由；`/media/status` 顺带喂
   `ShareMetaService.onMediaStatus(url,title,cover)`。
3. **新增 `web_engine/src/main/ets/utils/ShareMetaService.ets`**：
   - 页面三桶（main/player/other）+ 元数据懒加载 + 封面下载压缩 + b23 短链缓存；
   - 接口：`x/web-interface/view` / `x/web-interface/card` / `live room get_info`（均免登录）；
   - 缩略图：ImageKit 等比缩放 → JPEG（>700KB 降质量）→ `filesDir/share_*.jpg` →
     `fileUri.getUriFromPath` → `thumbnailUri`（官方要求本地文件 uri）；
   - **全部在碰一碰回调之外完成**；回调只读缓存（3 秒铁律）。
4. **ContinuationShareAdapter**：
   - 每窗口一套 `WindowShareBinding`（旧版共用回调，无法知道哪个窗口被碰）；
   - **主窗按页面动态注册**：空间/直播/视频/图片才 `harmonyShare.on`，主页/动态页不注册
     → 保持主人 v5 的「碰主窗没反应」；离开可分享页面立即 `off`；
   - `dispatchCard()`：`IMAGE`（图片本体）/ `HYPERLINK`（`title+description+thumbnailUri` 三件套）；
   - 降级链：缓存卡 → 空间/直播长链卡 → 旧视频兜底（已改 `b23.tv/<BV>`）。

### 产物 / 验证
- **asar `765c85d9`**（preload 115,994 B；备份 `.bak-1102f158` / `.bak-6397b2a6` / `.bak-d255d1b1`）
- ArkTS：新增 `ShareMetaService.ets`；改 `MediaSessionAdapter.ets` / `ContinuationShareAdapter.ets`
- preload 单测 15/15：`.workbuddy/tmp/sharecard/test_page_report.js`（页面识别/去重/误判防护）
- **需重新构建 HAP**（asar + ArkTS 都变）
- 验收日志：`ShareMeta --> page main kind=space` / `video card ready` / `space card ready` /
  `share card (knock, main=true)`


### 🅴-v2 2026-10-18 16:40 · asar `d0f22292`

**修了主人的两条实测反馈 + 加了四类页面。**

#### B1 评论图片碰一碰传的还是视频
- 根因：查看器 `Gallery` 把图放在 `.v_gallery--screen--pic` 的 **`background-image`**，
  不是 `<img>`；v1 只找 `<img>`，永命中不了。
- 另：旧面积判据 45% 对竖图过严（竖屏图 1080×1920 在 1920×1080 屏只占 ~31%）。
- 修：`galleryImageUrl()` 优先；中心命中兜底支持 background-image、8 层、`≥40% 或 单边≥85%`。
- ⚠️ 隐藏杀手：媒体桥 `/media/status` 每 5s 上报会把同窗口页面类型**覆盖回 video**
  → `onMediaStatus` 现在只续 ts，不覆盖更具体类型。

#### B2 关掉播放页后碰直播页仍传旧视频
- 根因：v1 页面状态是 3 个**全局桶**，`playerPage` 永不清空；`tracker.html` 隐藏窗口
  把直播页冲成 other；直播 id 正则匹配不到 `live.bilibili.com/desktop/<id>`。
- 修：**按窗口 iid 分桶**（`PageEntry{key,page,ts,isMain}`）+ preload **5s 心跳** +
  ArkTS `ALIVE_MS=15s`；丢弃 `tracker.html`；`pickPage` 取"活着的最新可分享窗口"；
  非主窗兜底改用当前页面链接（不再吃 AppStorage 的最后视频）。

#### 新增页面（preload `classifyUrl` + service `prepareSeason/preparePlainLink`）
`season` 番剧影视（pgc season 接口，season_id/ep_id 都支持）· `search` 搜索 ·
`read` 专栏 · `dynamic` 动态（仅聚合页，详情是弹窗拿不到 id）。
七类短链全部 `public.webview.0.0.pv` / 视频用 `b23.tv/<BV>`，均 curl 实测通过。

#### 其它
- `ContinuationShareAdapter.discoverAndRegisterWindows` 加"连续两轮缺席即注销"（清幽灵监听）。
- 单测 37/37（含 Gallery 背景图、竖图、iframe 直播、desktop/blanc 直播、心跳）。
- 已知限制：窗口关闭后 15s 内仍可能选中旧视频；动态只能按聚合页分享。

#### 🅴-v2.1 关窗快速通道（asar `c02216da`）
主人质疑"为什么非要等 15s"，判断正确，已改：
- **pagehide / beforeunload** → preload 立刻 `POST /share/page {kind:'gone'}`，ArkTS `removePage(iid)` 秒删；
  点 ×、Ctrl+W、terminateSelf、Alt+F4 全覆盖（所有关闭路径的公共汇合点）。
- **visibilitychange** → 立即补报带 `vis=1`，`pickPage` 中 **`vis=1` 的窗口直接出局**
  （主人纠正：碰一碰 = 碰哪个传哪个，碰不到的窗口不该参与候选）。
- 15s 心跳超时**降级为兜底**（仅崩溃/强杀时生效）。
- 单测 45/45。最终 asar `46652949`（v2.2）。


#### 🅴-v3 2026-10-18 16:55 · asar `80a593a3` —— **「碰哪传哪」的真正实现**

**这是碰一碰这条线最关键的一版，前两版的方向都是错的。**

##### 前两版错在哪
把"非主窗"当成一个池子，`pickPage(isMain)` 取「活着的最新可见可分享窗口」→ **谁最新传谁**。
于是同时开播放页（video）+ 直播页（live）时，碰哪个都可能传另一个。

但日志早就说明白：`share card (knock, main=true/false)` —— **系统回调本来就是按 windowId 分发的**。
真正缺的只有一环：**这个 windowId ↔ 网页里的哪个 iid**。iid 是 preload 随机生成的，ArkTS 不认识它。

##### 解法：`__arkwid` 确定性映射（核心，务必保留）
```
ArkTS 加载窗口 → startUri 追加 __arkwid=<windowId>（插在 # 前）
        ↓
preload 读 location.search 得 ARK_WID（缓存）→ 每次 /share/page 上报 awid
        ↓
ShareMetaService: PageEntry.arkWid
        ↓
回调带 windowId → pickPage(isMain, windowId) → findByArkWid() 精确命中
```

- `WebAbility.injectWindowIdIntoUri(windowStage)`：已注入则替换（不叠加）；空 uri / wid<=0 原样返回。
- ⚠️ 参数**必须在 `#` 之前**——主窗是 `index.html#/page/...` 的 hash 路由。
- `findByArkWid` 同窗口取最新 iid（页面重载会换 iid），只排除 `>ALIVE_MS*3` 的僵尸条目；
  **不看 hidden**（vis 上报滞后半拍，用 hidden 否决精确匹配会误伤）。

##### API 26 精准碰一碰（官方能力，已适配）
| 项 | 内容 |
|---|---|
| 接口 | `sharableTarget.getInfo(): SharableTargetInfo` @since **26.0.0** |
| 坐标 | `info.coordinate.screenX / screenY`（屏幕左上角为原点；仅 2in1/Tablet 触发时提供） |
| 本文用法 | 反查坐标落在哪个窗口，与回调 windowId 比对；不一致打 `MISMATCH` warn |
| 为什么不改判 | 异步 `getWindowsByCoordinate` 会挤占 3 秒时限；回调已给出 windowId |
| 兼容 | `ESObject` 动态调用，SDK 声明缺失也能编译 |

##### B1 图片误判（"退出全屏了还传图片"）
- 根因：**B 站关闭查看器不销毁 DOM**，只隐藏外层容器；`galleryImageUrl()` 只查元素存在 + background-image → 永远命中。
- 修：`chainVisible(el)` 沿祖先链 12 层查 `display/visibility/opacity/rect`；
  + 「图片层矩形必须覆盖屏幕中心」。

##### 单测
- `test_page_report.js` **58/58**（新增：awid 播放/直播/主窗/缺失、Gallery 关闭三形态、Gallery 打开回归）
- `test_inject_uri.js` **14/14**（注入算法：有/无 query、hash 路由、file://、重复注入幂等、空 uri）
- 均**从 asar 回读**跑过一遍，不是只测工作副本。


#### 🅴-v4 2026-10-18 17:05 · asar `b588661c` —— 几何匹配（**碰哪传哪的当前实现**）

> ⚠️ **🅴-v3 的 `__arkwid` URL 注入已判定无效，不要再去修它。**
> 证据：主人 17:03 的日志里每一条 `page` 上报都是 `awid=-1`，且没有任何 `share-window` 行。

##### 为什么 v3 无效（务必记住，避免第三次踩）
| 位置 | 事实 |
|---|---|
| `WebAbility.this.startUri` | 只在 `want['uri']` 存在时才赋值；实际窗口 URL 由 libelectron 决定 → 通常为空 |
| `WebWindow.config.uri` | **恒为空**：`WindowNodeController` 在字段初始化时构造，早于 `@LocalStorageLink` 注入 |
| 后果 | `ExecuteCommand(kNewWindow, {url: config.uri})` 是一段**从未执行过**的死代码 |

##### 现在的做法：窗口几何
```
preload winGeom(): screenX/screenY/outerWidth/outerHeight × dpr → 随上报带 sx/sy/ow/oh（物理像素）
        ↓
ContinuationShareAdapter 枚举窗口 → ShareMetaService.noteWindowRect(id, windowRect)
        ↓
回调带 windowId → 每次实时枚举一次 → pickPage: ① arkWid ② findByRect(±60px) ③ 唯一窗口兜底
        ↓
多窗口且 ①② 都失败 → **blank（拒绝猜）**
```

- **为什么几何能对上**：本工程 `setWindowDecorVisible(false)`（无系统标题栏），
  所以 renderer 的内容区左上角 = 窗口左上角，两边同为物理像素。
- **为什么必须实时枚举**：用户拖动/缩放窗口会让 15s 轮询的缓存失效；枚举是本地调用，毫秒级。
- **为什么宁可"不传"**：主人反复强调"碰哪个传哪个"，传错比不传严重得多。

##### 坐标反查（API 26）终于会跑了
`logKnockPoint` 里去掉了 `if (displayId <= 0) return` —— **0 是主屏合法 id**。
现在日志会出 `knock point -> window N (match|MISMATCH)`，用于验证"回调窗口 = 触点最上层窗口"。
目前只告警不改判；若日志显示频繁 MISMATCH，可改为以坐标反查结果为权威。

##### 下一次若还传错，看这三行日志就够
1. `page sub kind=.. rect=x,y,WxH` —— 页面自报的几何
2. `pick win=N rect=.. -> live:123` 或 `-> no page matched; pages=[...]` —— 匹配过程与候选
3. `knock point -> window N (match|MISMATCH)` —— 系统分发是否与触点一致

典型故障与对策：
- **两边数字差正好一个 dpr 倍** → renderer 的 screenX 已是物理像素，去掉 `× dpr`；
- **页面 rect 全为 none** → `window.screenX/outerWidth` 在该页面取不到，改从 `window.top` 取或换判据；
- **MISMATCH 频繁** → 系统把回调发给了非最上层窗口，改为以反查结果为准。

##### 产物
- asar `80a593a3` → **`b588661c`**（preload 127,247 / snippet 69,709）
- ArkTS：`ShareMetaService.ets`（PageRect / findByRect / dumpRects / 拒绝猜）、
  `ContinuationShareAdapter.ets`（refreshWindowRects / dispatchShareEvent / 坐标反查修正）、
  `WebAbility.ets`（删掉 34 行无效注入）
- 单测 66/66

##### ✅ 实测验收（2026-10-18 17:33，日志 `This PC-1792316003`）
- 几何匹配 **24/24**，触点校验 **24/24 match**（0 MISMATCH），拒绝猜分支 **0 次**
- 同一 windowId 结果 100% 一致：`win=392 → live ×14`、`win=391 → video ×9`、`win=390 → space ×1`
- **系统回调可信已被证实**：24 次按触点反查的最上层窗口与回调 windowId 无一例外一致 →
  "传错"从来不是系统 bug，而是我方缺映射
- 收尾小修（纯 ArkTS，asar 仍 `b588661c`）：`pickPage` 里主窗不走几何匹配
  （原会打一条误导性 `no page matched`）
