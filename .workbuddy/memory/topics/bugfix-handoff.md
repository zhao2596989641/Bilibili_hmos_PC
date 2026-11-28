# 🔧 bilibili_hmos Bug 修复交接文档（本对话终版 · 2026-10-16）

> ⚠️ **2026-11-27 统筹线标注**：本文件写的基线（`90dc80a3`）已过期，**当前唯一基线 = `005f9656`**（见 `MEMORY.md` §五 / 根目录 `HANDOFF-DSH-2026-11-27.md`）。
> 正文的历史分析、根因与改法**仍然有效**；但**禁止按本文件里的 md5 重建 asar**。

> **本文件是「2026-10-13 主修对话」的完整交割**——供新对话接手 bug 修复线。
> **其他线的文档**（先分清，别串线）：
> - `MEMORY.md` —— 项目现状总索引（必读第一站）
> - `topics/性能优化交接.md` + `share/README.md` —— **性能线**（Fairy 性能对话 + dsh 交替工作，README 为唯一状态源）
> - `topics/feature-handoff.md` —— **功能线**（小构思对话：碰一碰/接续/下载通知）
> - 本文档 —— **bug 修复线**（本对话）
>
> **主人纪律（每次动手前）**：① **一切 API 用法以 API 26 官方文档/d.ts 为准**（本机 d.ts：
> `/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/*.d.ts`），**禁止凭记忆写 API**；
> ② 改文件先备份；③ **构建前必须 `unset NODE_OPTIONS`**（沙箱 node shim 会拦 hvigor）；④ 不与其他线并发改同一文件。

---

## ⚠️ 2026-11-06 15:40 现状覆盖（**本节优先于全文历史内容**）

**唯一基线 asar = `90dc80a3`**（77,768,684B / **45/45**）。`137749b9`（v3）→ `9bacb06b`（v3 + 看门狗暂停 + dlnotify 探针关闭）。
`8a5dcda4`（白屏止血）→ `fa9762bc`（托盘 12 项）→ `b83120c2`（winprobe）→ `9364f6be` →
`d4bdd842`（全屏关窗）→ `8af93117`（主题四 bug）→ `3e16c9f9`（19:54 攒批验收，仍是性能线基线）
都备份在 `tools/backups/`（`app.asar.bak-<md5前8位>`）。
全文其他地方的 `d6545728` 是 **10-15 的历史基线，已作废**，禁止按它重建。

- 动 asar 前后必须跑：`python3 tools/verify_patches.py --expect-md5 <前后各自的 md5>`（**35/35**）。
- **11-05 21:xx 新增 3 个补丁**（主人报的 4 个主题 bug）：`fix(theme-race v1)` +
  `fix(theme-system v1)` + `feat(decor-theme v1)`，根因与改法见 **§九**。
- **11-06 15:1x 新增 1 个补丁 + 撤 1 个**：`fix(player-nav v1)`（播放窗裸页白屏根治）+ 撤
  `fix(player-blank v1)`，根因与改法见 **§十**。
- **11-06 15:40 关窗根治**：`fix(close-owner v1)`（决定权收回主进程 + 1200ms 看门狗），
  同时撤 preload `close-fullscreen v1/v2`；根因见 **§十一**。
- **11-06 15:52 性能线接手 → v2，我再收敛为 v3**（主窗判据 + 只非主窗退全屏），基线 `137749b9`。
- **11-06 16:05 全篇审查收尾**：`fix(close-watchdog-pause)`（看门狗接管前暂停 video，防"窗关了声还在"）；
  `MediaSessionAdapter.ets` 加 `DL_PROBE=false`（dlnotify 四探针默认关，日志约减半）。基线 `9bacb06b` / **37/37**。
- 契约：`topics/四对话分工与补丁修缮-2026-11-05.md` §2 + §10-B；**不改功能线代码**
  （dlnotify / ShareMeta / pageTick）。⚠️ **theme 是例外**：主人 21:40 直接指派修这 4 个 bug，
  本线已改 preload 主题段 + `WebAbility.ets` + `MediaSessionAdapter.ets`，留痕见 §九。


---

## 〇、一句话现状（2026-10-16）

**本对话（10-13）把能修的全修完了**：播控大满贯（转译层 v3→v3.9 全链路 + 细节三修 + 初阶性能治理）、
开屏五屏无缝化、窗口尺寸记忆、sendInputEvent 按键注入通道、官方 Windows 包逆向工具链。
~~全部成果已滚动吸收进当前基线 asar `d6545728`~~ → **当前基线见文首：`3e16c9f9`（2026-11-05 19:55）**。
**最优先待办：「上一个」按键注入从未被实测**（全日志 `keyinj` = 0 次，见 §四）。
10-05 复核：`window/sendKey` handler 与 preload 注入路径**都在**，链路完整，只缺实测。

---

## 一、本对话成果总账（v3.0 → v3.9 时间线）

| 版本 | 内容 | 关键点 | 状态 |
|---|---|---|---|
| **v3.0** | 播控桥推倒重做 | findVideo 深度版（open shadowRoot 递归+同源 iframe 穿透≤3层）、hello 重试、实例标识(d/top/href/title/frames)、落空诊断 diag、命令 target+id 去重、seek 单位自兼容 | ✅ 已吸收 |
| **v3.2** | 播控"双重气闸"根治 | ① preload 无全局 Buffer → `Buffer.byteLength` 静默炸掉全部 POST（改 TextEncoder）；② ArkTS body 提取字符/字节错配（中文恒失败 → UTF-8 字节精确提取） | ✅ 播控自此打通 |
| **v3.3** | 主题链根治 | index.js 把 `app/getTheme` 写死 `"bili_light"`（且格式不符消费方）→ 改 `nativeTheme.shouldUseDarkColors` 动态化；S1 弃用 matchMedia 改 getTheme | ✅ 主人确认"跟随" |
| **v3.4** | 15s 按钮 + 尝试诸方案 | fastForward/rewind 注册（**主人确认 15s 可用 ✓**）；prev/next 试键盘合成（**失败**——见 §三·2） | ✅/⚠️ |
| **v3.5** | 开屏"白光"终结 | 主窗 backgroundColor 主题化（app.js 直取 nativeTheme）；XComponent 底色 `Transparent`→主题色；WebWindow bgColor 接入；封面探测链 | ✅ 开屏大捷 |
| **v3.6** | logo 覆盖层（无缝化） | Index.ets `Stack{WebWindow, logo层}`——与 startWindow 同图同底色 ScaleDown；`splashReady` AppStorage 信号链（preload 探测 #bili-splash→Adapter 广播→渐隐+8s 兜底）；previousAssetId/nextAssetId 字段；cvr 封面诊断 | ✅ 主人确认"logo 统一了" |
| **v3.7** | 诊断 + 清理 | prev 按钮状态快照（className/aria-disabled/pointer-events）；MediaSessionAdapter 删 3 历史字段（commandQueue/lastStatusAt/decoder）+ 3 无用 import | ✅ |
| **v3.8** | **按键注入 + 窗口记忆** | ① index.js 新增 `window/sendKey` handler（`wc.focus()+sendInputEvent keyDown/char/keyUp` = isTrusted 真实按键）；preload prev/next 优先 IPC 注入、失败回退按钮；② WebAbility 窗口尺寸记忆（preferences 自存自读，`moveWindowTo+resize` 在窗口显示前就位） | 🔶 待实测（§四） |
| **v3.8b** | 编译修复 | `getWindowStatus()` 本 SDK 为**同步**直接返回枚举（去 .then）；**无 `setWindowRect` API** → `moveWindowTo(x,y)+resize(w,h)` 组合 | ✅ |
| **v3.9** | 初阶性能治理 | AVSession **变化检测+节流**（meta 签名去重；playback 仅 state变化/跳转>15s/5s 节流）；轮询 500→1000ms | ✅ timeout 降频实证 |

**数据链证据**（10-13 实测）：`found→hooked`（主窗+播放窗、真视频标题）、`status received` 2106 次/36min、
`AVSession created and activated`、`setAVPlaybackState ok`、`seek:218700`（毫秒单位自兼容生效）。

## 二、核心架构与技术要点（本对话确立）

### 2.1 播控转译链（现状 = 性能线 v4 范式）
```
网页 video(media-bridge, preload) ──POST /media/status──▶ ArkTS MediaSessionAdapter(单例)
    │                                                       ├─▶ AVSession(video) ─▶ 系统播控中心
    ◀──GET /media/commands (长轮询 wait=25s, v4)────────────┤
    ◀──sendInputEvent 注入 [ / ] 真实按键 (window/sendKey)───┤
本地 HTTP: 127.0.0.1:23333（socket.constructTCPSocketServerInstance）
```
> ⚠️ **注意代际**：你看到的 preload 是**性能线 v4**（keep-alive+长轮询，源码 `.workbuddy/tmp/v4/media-bridge-v4.js`），
> 与我 v3.9 的"1000ms 轮询"不是同一代——**改 preload 前先读 share/README.md 的 v4 范式**。

### 2.2 开屏五层配色（全 #17181a/#ffffff 链）
系统 startWindow（start_window.json: FOLLOW_SYSTEM+`$media:bilibili`）→ Index 页面底色
（applyColorModeBackground）→ Index logo 覆盖层（v3.6）→ WebWindow/XComponent 底色（v3.5-v3.8 darkTheme）
→ 网页 html+splash 层（S1 v4，getTheme 驱动）。**所有层由同一主题源（nativeTheme）驱动**。

### 2.3 关键 API 实测结论（API 26）
- `window.getWindowStatus()`：**同步**，直接返回 `WindowStatusType` 枚举；
- `window.Window`：**无 `setWindowRect`**——用 `moveWindowTo(x,y)` + `resize(w,h)`（px 单位）；
- `preferences.getPreferences(context, name)` + `get/put/flush`：✅ 可用；
- `webContents.sendInputEvent({type:'keyDown/char/keyUp', keyCode:'['})`：✅ libelectron 支持（注入通道）；
- `AppStorage.setOrCreate`：在非 UI 文件（adapter）中可用（跨模块广播 Index 消费）；
- ArkTS 编译风险清单：见 `share/README.md` §四（避免 `arr.sort(回调)`/`TypedArray.slice`/`Map.forEach` 等）。

### 2.4 官方 Windows 包逆向工具链（重型弹药，勿重复建设）
- **解包链**：NSIS → Harmonybrew `7zz`（已装）→ `app-64.7z` → 官方 app.asar（7809 文件）；
- **`.biliapp` 解密**：`resources/bilibili-linux/tools/app-decrypt.js`（AES-256-GCM）→ `js-decode.js`（需 npm
  `abstract-syntax-tree`，装于 `.workbuddy/tmp/tools/jsd/`）→ **官方主逻辑可读源码 697KB**：
  `.workbuddy/tmp/win_official/biliapp_unobfuscated.js`；
- **对照结论**：官方主窗 `show:false`+内容就绪才 `show()`（Windows 无"无 logo 中间态"的原理）；
  官方主进程零 mediaSession 代码；官方用 `nativeTheme.shouldUseDarkColors` 同款主题机制。

## 三、经典根因档案（本对话挖掘，勿重复探索）

1. **POST 全灭之谜**（播控头号断点）：preload 隔离环境**无全局 Buffer**（`Buffer.byteLength` 抛错被
   try-catch 静默吞）+ ArkTS 侧**字符/字节错配**。**双修后才通**。任何新 POST 代码禁用 Buffer。
2. **"上一个"为什么不生效**（三层真相）：
   - B 站**合集视频根本不挂载** `.bpx-player-ctrl-prev` 按钮（日志 found=0 ×7）；
   - **物理键盘 `[` 有效、合成 KeyboardEvent 无效** → **isTrusted 检查**；
   - **正解 = 主进程 sendInputEvent 注入真实按键**（v3.8，待实测）。
3. **开屏"d 白"**：XComponent surface 首帧前空白（盖住所有下层配色）——v3.5 底色 + v3.6 logo 层联治。
4. **主题"不跟随"**：index.js 的 `app/getTheme` 被移植层写死 `"bili_light"`——唯一真源应为 nativeTheme。
5. **窗口尺寸跳变**：系统窗口先以默认尺寸（2090x1394）可见，electron 主窗随后 setBounds 到记忆值
   （2286x1425）——v3.8 ArkTS 自存自读提前就位。

## 四、实测状态与待办（截至 2026-10-16 · 基于全部日志扫描）

| 功能 | 最新证据 | 状态 |
|---|---|---|
| 播控全链路（播放/暂停/seek/15s/标题） | status 2106 次、AVSession 创建、主人确认 15s | ✅ 完成 |
| 开屏无缝 + 主题跟随 | 主人确认"logo 统一了""跟随了" | ✅ 完成 |
| 窗口尺寸记忆 | `window rect restored` 在近期多份日志中**在跑**（1-2 次/份） | 🔶 **机制在跑，视觉消除待主人观感确认** |
| **「上一个」按键注入** | **全日志 `keyinj` = 0 次（从未实测！）** | 🔴 **最重要待办** |
| syncExecutor timeout | 从"频发"降至**偶发**（1-4 次/份） | 🔶 未清零（可选追零） |
| 封面 | 主人决定放弃（Windows 官方也无） | ⛔ 关闭 |
| 声音残留防御 | beforeunload 自动暂停已挂（v3.5） | ✅ 待复现观察 |

### ★ 交接后第一件事：「上一个」验证剧本
1. 构建（electron + web_engine，`unset NODE_OPTIONS`）→ 卸载重装；
2. 打开**多P/合集视频**（非第一P）→ 播控中心点「上一个」；
3. 看日志判定：
   - `exec&cmd=prev&via=keyinj` 出现 + 切集成功 → **✅ 完美收官**；
   - `via=keyinj` 出现但无反应 → 注入被页面拦（检查焦点/事件消费）；
   - `via=btnfallback` → 主进程 handler 没生效（核对 asar 里 index.js 是否含 `window/sendKey`）；
   - 连 `exec` 都没有 → AVSession 回调未达（查 enqueue）。
4. 兜底方案（主人已授权）：若仍不可用 → **全局置灰**（不注册 `on('playPrevious')`，一行改动）。

## 五、继承关系与红线（防冲突，必读）

- **当前 asar = `3e16c9f9`**（2026-11-05 19:54:05 / 77,750,325B；= `e1b59324` + renderLimit 兜底 + 托盘 label warn）。
  **改 asar 必须以它为基**——回退到 `d6545728`（10-15）、任何 v3.x 时期的 md5（6b43de21/494bdbd1/…/9719f830）
  或 `e1b59324` 之前的迁移版都会**丢掉其他线的成果**。回滚点：`tools/backups/app.asar.bak-e1b59324`。
- **asar 重建铁律**（脚本模板 `.workbuddy/tmp/v4/patch_v40.py`）：备份 → 替换 → 重排 offset + 重算 integrity →
  **7811 文件全量回读校验**（不通过绝不写回）。坑：data 起点 `16+jsonLen+pad` 必须显式 seek；0 字节文件 `blocks=[]`。
- **备份链**：`.workbuddy/tmp/asar_pre_*.bak`（含 A5 版 `asar_pre_v3bridge.bak` 以及后续各线回滚点）。
- **Git**：`export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH`。
- **日志纪律**：先 `wc -l`+首尾时间戳；**首尾 ≠ 会话起止**（导出常截断）；逐词 grep（本机 `\|` 不可靠）；
  文件名含空格——**用 python 扫描，勿用 for 循环**（血泪）。
- **改 .js 必过**：`/data/storage/el1/bundle/libs/arm64/node/bin/node --check <file>`。

## 六、本线未解 bug 尾项（低优先级）

- **播放窗复用后关闭 = 全退**（需含 catchClose 的中间段日志定位）。
- 其余历史项（cppcrash 家族/窗口装饰按钮顺序/compileSdk26 内核跟进）→ **上游配合项**（见性能线 share/README 与旧日志）。
- ~~resize 白屏~~ / ~~splash 深浅色~~ / ~~"两个启动页"繁杂~~ → **均已由本对话 v3.5-v3.6 解决**（主人已确认）。

## 七、官方文档纪律（主人反复强调 · 最高优先级）

1. **写任何 API 前先查**：本地 d.ts（`/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/`）
   或 developer.huawei.com——**官网与社区冲突时以官网为准并实测**；
2. 本对话的教训：`setWindowRect`/`getWindowStatus` 都曾凭记忆写错（§2.3 是实测结论，可直接用）；
3. 实现自由：**功能如何实现不受限**——换方案、推倒重来、深挖黑盒边界都可以，**唯一约束是实测验证 + 不破坏其他线**。

---

## 八、10-18 后窗口补丁继承（2026-11-05 接手 · **本线维护**）

原「窗口/播放体验线」不在当前四对话里，其行为类补丁由 bug 线接手。**全部已验收，不得回退**。
证据来源 = `2026-10-18` / `2026-10-31` / `2026-11-03` / `2026-11-04` / `2026-11-05` 五份 daily log。

| 补丁 | 位置 | 作用 | 回退会坏什么 | 日志关键字 |
|---|---|---|---|---|
| `fix(boot-smooth v1)` | ArkTS `AppWindowAdapter` | 主窗启动期几何锁（15s），开屏"小窗→中窗→大窗"三段跳 | 开屏跳三次 | `boot-geo:` |
| `fix(boot-min v1)` | ArkTS `WebAbility` | 启动期主窗异常最小化拉回（≤2 次） | 开屏"空一下" | `boot-guard:` |
| `fix(player-center v3)` | ArkTS `AppWindowAdapter` | 播放窗落点补偿做在 `setBounds`（+`showWindow` 兜底） | 播放窗偏低约 60px | `center-up(setBounds):` |
| `fix(center-up v4)` | ArkTS `AppWindowAdapter` | 全屏/超可用区不做居中（曾算出 `0 -> -79` 被系统拒 1300010） | 每次开窗一条非法 move + 告警 | `center-up:` |
| `fix(live-center v2/v3)` | ArkTS `AppWindowAdapter` | 直播窗默认按可用区居中；**v3 = 4px 死区 + 每窗 4 次**（v3.1 由 2 提到 4，依据 11-04 10:31 browser3 实测 4 次真实校正 Δ78/19/17/80） | 直播窗偏低 60~80px（MAX=2 会停在 412） | `live-center:` / `live-center-skip:` |
| `fix(win-show-early v1-v3)` | ArkTS `AppWindowAdapter` + `Index.ets` | 用户拉起的窗口提前 `STARTUP_SHOW`；二次窗口只留纯色底、不画 logo | 点直播 1.5s 无反应 | `boot-early-show:` |
| `fix(close-scope v1)` | ArkTS `WebAbility.onPrepareToTerminateAsync` | 非主窗只转发 `WINDOW_CLOSE` 并 `return true`；主窗/末窗才 `onWebDestroy` | 关播放窗把主窗一起带走（已验收） | `close-scope:` |
| `fix(close-fullscreen v1)` | preload | 收到 `window/willClose` 且全屏时主动 `setFullScreen(false)` | 全屏下点关闭关不掉（黑屏挂死） | `probe event=closefs` |
| `fix(hide-pause v2)` | preload | 只认 `window/willClose` 的"关闭即暂停"（最小化不暂停） | 关闭后漏 0.2~1s 声音 | `probe event=hidepause` |
| `fix(pipparent v1/v2)` | ArkTS `SystemFloatingWindowAdapter` | 系统浮窗 parent 缺失时退活动窗口 Context；`setResizeByDragEnabled` | 点直播"小窗"建不出窗（Chromium PiP 超时） | `pipparent:` |
| `fix(mini-v1)` | ArkTS `AppWindowAdapter` | 无边框窗口 `setBounds` 不补装饰边距 | 600×360 小窗被撑成 1150×698 | — |
| `fix(tray-dedupe)` + `fix(tray-warn v1)` | asar `index.js` | 托盘去掉客户端「退出应用」；**v1 新增 label 未匹配 warn** | 托盘两个"退出" | `tray-menu:` |
| `fix(quit-by-close)` | asar `index.js` | 主窗 `prependListener('close')` 读 `getIsQuitByCloseMain` | "关闭即退出"设置不生效 | `quit-by-close-main:` |
| splash 定时器（v6/v7/v3 + p3） | ArkTS `Index.ets` | 8s 兜底 / 首帧就绪轮询 / **400ms 交接渐隐句柄化** | 长会话定时器泄漏；窗口销毁后仍回调 | — |

### 本轮（2026-11-05 19:50）改动明细

| 任务 | 文件 | 改动 |
|---|---|---|
| `perf(n26-fix)` | ArkTS `WebAbility.ets` | `getWindowProperties()` 移进 16ms 节流：只有 leading/trailing 帧读，中间帧只存 `size` |
| `perf(n27-fix)` | ArkTS `SystemFloatingWindowAdapter.ets` | 同上（浮窗） |
| `fix(live-center v3)` | ArkTS `AppWindowAdapter.ets` | 4px 死区 + 每窗最多校正 + `live-center-skip` warn；**v3.1（19:50 后）MAX 2 → 4**，依据 11-04 10:31 browser3 同窗 4 次真实校正（Δ78/19/17/80）；MAX=2 会让窗口停在 412（目标 332，偏低 80px） |
| `perf(p3)` | ArkTS `AppWindowAdapter.ets` / `Index.ets` | 窗口级 Map 在 `closeWindow` 与 5s 过期时淘汰；400ms timer 句柄化并清理 |
| `fix(renderlimit v1)` | asar `render/assets/player.91b34bf1.js` | 当前集 index>24 时 `renderLimit = max(25, index+5)`（**不删**懒渲染） |
| `fix(tray-warn v1)` | asar `index.js` | 托盘 label 未匹配时 warn 一次（不改变过滤行为） |

### 待统一构建后验证（**不要催构建**）

1. 「上一个」实测：多P/合集 → 播控「上一个」→ 看 `probe exec cmd=prev&via=keyinj`；
2. `renderLimit` 长列表：从第 50 集打开 → 侧边栏应能看到当前集；
3. `n26/n27` 拖动 profile：拖动/缩放播放窗不应有新卡顿（`getWindowProperties` 次数应≈帧数/2）；
4. `live-center` 回归：直播窗打开居中、**不回落**、5 秒内拖动不被抢回。

### 没证据不动（维持现状）

- `win-show-early` 的隐藏窗排除：需先审计客户端还有哪些 `hide_title_bar + show:false` 的窗口类型；
- `close-scope` 超时：只有复现"窗口关不掉"才加 3-5s 兜底，**不改 `return true` 主体**。


---

## 九、2026-11-05 主题四 bug（`fix(theme-race v1)` / `fix(theme-system v1)` / `feat(decor-theme v1)`）

**主人报的 4 条**（他最初归因为「上游跟进」——**其实 1/2/4 是本线补丁的问题**，只有"UI 搬家"跟上游有关）：
1. 设置页「跟随系统」不持久化、按钮文案仍显示「浅色模式」；
2. 播放页「跟随主窗口」失效（仅主窗跟随系统时）；
3. 设置页「播放页主题色」按钮没了；
4. 右上角三键颜色跟系统不跟窗口（系统深色 + 主窗浅色 → 白按钮看不见）。

### 根因（日志铁证）

21:27 那份日志的 theme 探针：**`mainFile="light"` / `mainLs="system"`** —— 同一设置两个存储源打架。

`feat(theme-persist)` 写盘是「每窗口一份整文件缓存」合并：
播放窗长期预创建（browser3, show:false），缓存停在开机时的旧值；主窗改成 `system` 后，
用户在播放页小太阳改一次播放窗颜色，播放窗就拿旧缓存把 `MainWindowTheme` 整份覆盖回 `light`。
解析又是「文件优先」→ 设置页文案 / 主窗解析 / 播放页 `followMain` 全部拿到 light。

另：1.20 新增 `config/getTheme("SystemTheme")`（`appInfoStore` 的 `systemTheme`/`appTheme`/`playerTheme`
全挂在它上面），而移植层零实现、preload hook 也没接 → 透传 `undefined`，1.20 自己的判色链断一环。

第 3 条与上游有关但**不是丢失**：1.20 把「播放窗颜色」从「播放设置」搬进「**窗口设置**」块
（`Settings.js` 里 `createVNode(_sfc_main$b)`，标题 `<h4>窗口设置</h4>`），且 `light_player` AB 键
已从 asar 彻底移除 —— 我们原来的 AB 注入成了死代码。

### 改法

| 文件 | 改动 |
|---|---|
| `bili-preload.js`（header） | `biliThemePersist` 写盘前 `biliThemeCache = null` 强制重读；读写都锁定同一路径（`biliThemeFilePathCache` 优先）；`biliResolveTheme` 与 `config/getTheme` 优先级改 **localStorage > 文件 > store**；`config/getTheme` 补 `SystemTheme` → `biliSysTheme()`；删除 `light_player` 注入 |
| 同上 | 新增 `biliDecorNotify()`：把「主窗/播放窗是否深色」POST 到 `127.0.0.1:23333/probe?event=theme-decor`，失败清去重标记重试（上色后 + 启动 800ms 各一次） |
| `MediaSessionAdapter.ets` | `/probe` 增 `event=theme-decor` 分发 → `AppStorage` 的 `biliDecorMainDark` / `biliDecorPlayerDark` |
| `WebAbility.ets` | 删 `setDarkModeButton`；新增 `applyDecorButtonColor()`（按 `xcomponentId` 选主窗/播放窗值，缺失退回系统色，只在变化时下发）；建窗时调一次 + **1s 轮询**；`onWindowStageDestroy` 最前面 `clearInterval` |

### 验证点（构建后）

- 日志关键字：`decor theme <- main=1 player=0`（MediaSessionAdapter）、`decor button -> light (win=...)`（WebAbility）；
- 系统深色 + 主窗浅色：三键应变成深色（浅色背景上可见）；
- 设置页改「跟随系统」→ 立刻显示「跟随系统」，**重启后仍是**；播放窗 `followMain` 跟随主窗实际颜色；
- `python3 tools/verify_patches.py --expect-md5 d4bdd842` 应为 **34/34**（新增 4 条断言）。

### 追加（23:10：`fix(close-fullscreen v2)` + `fix(decor-theme v2)`）

**关窗（主人 23:05 报：「点关闭没彻底关，再点一下就关掉；之前是再点也关不掉」）**

- 日志：23:04:21 第一次点关闭 → `closefs exit=1`（退全屏）之后**再无 `forceClose`**，
  直到 23:04:31 第二次点击才 `forceClose`。
- 根因：`setFullScreen(false)` 是移植层实现，**不会回发 `window/leaveFullScreen`**；
  而 B 站渲染层的关闭逻辑是「全屏时先退全屏 → 收到 leaveFullScreen 再 forceClose」。
  事件永远不来 → 第一次点击只退全屏；第二次点击时已非全屏，走 else 直接关 ——
  所以「再点一下就关掉」。**旧补丁 v1 注释里"退出动作会让主进程回发 leave-full-screen"
  这个前提从未成立。**
- 改法：`media-bridge-snippet.js` 里退全屏完成后 **200ms 自己补一次 `window/forceClose`**，
  probe 增加 `closefs reclose`，日志可确认补关是否执行。

**三键（`8af93117` 上 `decor button` 未出现）**

- 22:30 日志里 `winbtn-b` / `winbtn-c` / `decorHeight` 三条 info **整体消失**（只剩 captionRect），
  说明 `onWindowStageCreate` 的 loadContent 回调在那段被腰斩（`decor theme` 上报是好的）。
- `fix(decor-theme v2)`：`applyDecorButtonColor` 拆成「外层 try + Inner」，定时器 tick 各自 try，
  调用点整段再包一层 try，`needDarkMode()` 调用也加兜底 —— 三键着色绝不能拖垮窗口创建。
- 下次构建后若仍失败，日志会出现 `decor apply failed: ...`，直接指出异常内容。

### 回滚

- asar：`tools/backups/app.asar.bak-3e16c9f9`（19:54 攒批验收版）；
- header：`tools/backups/preload_header.bin.bak-3e16c9f9`；
- ArkTS：`git checkout -- <两个 ets 文件>`（⚠️ 会连带丢掉工作区里其它未提交改动，慎用）。

---

## 十、2026-11-06 播放窗白屏根治（`fix(player-nav v1)` · **已进 asar，待构建实测**）

### 现象与触发
先关播放窗 → 再点任意视频 → 播放窗打开是白屏；之后点别的视频一样白，重启才恢复。

### 根因（三条日志尾段一致：`1793947970` / `1793948190` / `1793948563`）
1. **关闭后 0.28s，主进程自己用裸 URL 重建了播放窗**：
   `14:52:20.877 Start close window: playerWindow` → `20.962 window/forceClose` →
   `21.004 Player window closed!` → `21.283 =====loadURL: https://bilipc.bilibili.com/player.html`（无 query）
   → `21.383 Player window created!`。全库 `loadURL` 只有这 1 条，且是裸地址。
2. **复用分支从不导航**（`main/app.js` → `createOrFocusPlayerWindow`）：
   ```js
   if (Q && !Q.isDestroyed()) (U = isWindowHide(Q), R && (Q.show(), … checkWindowStatus()));
   ```
   有 `openPlayerParams` 才 `show()`，**没有任何 loadURL**；而重建时 `createNewPlayerWindow` 会
   显式 `openPlayerParams = null` → 重建窗口必然裸页。
3. 于是 `14:55:33.464 Open player window: {"bvid":"BV1tJ4i6JEe6"}` 之后既无 `created` 也无 `loadURL`
   —— 只是把那个裸页 `show()` 出来 → 白屏。裸页渲染的就是之前查过的「小电视空状态」。

### 改法
- `fix(player-nav v1)`：复用分支里，**只有窗口当前停在裸 `player.html`**（URL 为空 / `about:blank` /
  以 `playerUrl` 开头且不含 `?`）时，`loadURL(getPlayerPageUrl(R))` 再 `show()`。
  带 query 的播放页一律不动 —— 否则「播放页内点另一个视频」会退化成整页重载。
- **撤掉 `fix(player-blank v1)`**：主进程导航已覆盖该场景；页面侧 `location.replace(上次URL)` 会让
  **隐藏的预热窗自动加载上一个视频**（起播 / 占带宽 / 可能漏音），得不偿失。
- 创建分支加 `player-create: params=… stack=…` 日志：下次日志直接看是谁用裸 URL 重建
  （`winop` 已证明 `window/forceClose` **不是渲染层 invoke**，winprobe 全天 9 次 forceClose 都有记录，
  14:52:20.962 那次没有 → 来自主进程 / 原生流程）。

### 验证点（构建后）
- 关播放窗 → 点视频 → 应正常播放；日志出现 `(WindowController) › player-create: params={...}`（仅重建时）与
  之后的 `=====loadURL` 带 `?type=…&bvid=…`。
- 播放页内切视频：**不应**出现新的 `loadURL`（保持页内切换）。
- 冷启动第一次点视频：预热窗（裸页）应被导航到目标视频，不再依赖参数事件。

### 回滚
- asar：`tools/backups/app.asar.bak-8a5dcda4`；`app.js`：`tools/backups/app.js.bak-8a5dcda4`；
- snippet：`tools/backups/media-bridge-snippet.js.bak-8a5dcda4`；header：`preload_header.bin.bak-8a5dcda4`。

---

## 十一、2026-11-06 关窗根治（`fix(close-owner v1)` · **已进 asar，待构建实测**）

### 为什么反复修不好
前两轮（`close-fullscreen v1` / `v2`）都在**页面侧**补救：猜全屏、退全屏、200ms 后盲补一次
`forceClose`。但真正的结构问题在 app.js：

1. 播放页加载即 `qt("window/catchClose")`，且从不 `uncatch`（`render/assets/player.*.js`）；
2. `main/app.js` 的 close 处理器对名单内窗口只 `preventDefault()` + 发 `window/willClose`，
   **自己不关窗**；
3. 页面全屏分支在等 `window/leaveFullScreen`，而该事件只在原生 `leave-full-screen` 里发，
   移植层 `setFullScreen(false)` **不回发**该原生事件。

→ 关闭的最终决定权在网页；网页任何一处状态不对（全屏标记、监听器丢失、裸页、卡顿）就是"点了没反应"，
且点几次都没用。日志形态固定为：`Start close window` → `CallNativeSync: window/isFullScreen` → 静默。

### 改法（只动主进程，非主窗）
- close 事件里：`isFullScreen()` → `setFullScreen(false)`；0ms 后状态落定则**补发**
  `window/leaveFullScreen` + `window/fullScreenChange`（补上 Windows 上本该有的原生事件）。
- 发完 `window/willClose` 挂 **1200ms 看门狗**：窗口既没销毁也没隐藏 → 调用该窗口注册的关闭回调
  （应用自己的 hide 语义），日志 `close-watchdog:`。
- **主窗不参与**：主窗页面可以合法拒绝关闭（登录弹窗时聚焦而不关），不能硬来。
- 撤 preload `close-fullscreen v1/v2`（约 1.5KB + `closefs` 探针），只留 `hide-pause v2`。

### 验证点（构建后 · 2026-11-06 15:52 修正口径）
> 性能线纠正两条口径，已采纳：① `Player window closed!` 是 `handlePlayerWindowClose()` 的 **hide 日志**
> （真正销毁是 `Window closed: <name>`）；② `close-watchdog:` 现在是 **warn 级、主窗也可能出现**。
- 播放窗全屏点 × → **一次**就关；`close-fs: was fullscreen, leave sent, playerWindow` 出现一次，
  `Player window closed!` 紧随（< 200ms）；
- 非全屏 / 小窗 → 一次就关；
- 主窗全屏 → 点 × → 托盘；从托盘恢复后**应仍是全屏**（v3 只对非主窗退全屏）；
- 主窗点 × 若出现退出确认框，**1.2s 内不应被强行收起**（v3 判据：已 uncatch = 页面跑过，尊重它）；
- `close-watchdog:` 出现 = 页面没响应，把上下 20 行日志留给我。

### 交叉验证
已按主人要求给性能线留文件：`share/2026-11-06-关窗根因与交叉验证-给性能线.md`
（请他们复核：libelectron 是否其实会回发 `leave-full-screen`、1200ms 是否够、窗口动画是否冲突）。

### 回滚
- asar：`tools/backups/app.asar.bak-23bdf546`；`app.js`：`tools/backups/app.js.bak-23bdf546`。

### 补充：v1（我）→ v2（性能线）→ v3（当前）

| # | v1 | v2 | v3 |
|---|---|---|---|
| 退全屏 | 非主窗 + 看 `isFullScreen()` | 所有窗口 + 无条件 | **只非主窗**（主窗全屏→托盘→恢复要保持全屏） |
| 补发 `leaveFullScreen` | 仅全屏时 | 所有窗口无条件 | 非主窗无条件（页面状态可能不同步）；主窗不补 |
| 看门狗 | 仅非主窗 | 覆盖主窗、无条件 | 主窗加判据：**已 uncatch = 页面跑过 → 不接管**；仍在名单才兜底 |
| 去重 | 无 | `__closeWd` 每窗一个 | 保留 |

判据依据：主窗页面 `willClose` 第一行就 `Le("window/uncatchClose")`；播放窗不 uncatch，所以对播放窗判据恒真。
主窗 `willClose` 还有一条合法拒绝分支（`!quitDialogPoped → focus`），v2 的强制接管会踩掉它。

---

## 十二、2026-11-06 播放器白屏（**已定位并修复**，`ec26c436`）

### 现场（HAP 内 asar = `2b4bc6d0`，已用 `tools/verify_hap.py` 核过）
- 播放窗 DOM 只有 **51 个节点**（正常 526+），`video=0`，`media/status` 一条都没有；
- 用户点 9 个视频，**全程没有任何 `=====loadURL`**（复用分支本来就是只 show）；
- **关键：整场没有一条 `/assets/lib/core.js` 请求**。正常会话（11-06 12:05）有 5 条。
  这个文件是 B 站播放器内核，由页面按 `system/getPlayerInfo` 返回的 `playerSrc` 动态插入 `<script>`；
  不请求它 = 页面引导在插入前就中断了 → 播放器永远不 mount → 白屏。
- 同时主窗 `#/page/selected`（精选）只剩 1167 节点 / 4 张图，切页时只调了 4 次 `store/getData` 就停了。

### 已排除
- 资源完整：player.js 的 15 个静态依赖在 asar 内全部存在（递归校验）；
- 与最后可用版 `fa9762bc` 对比，**全包 7839 文件只有 `main/app.js` 与 `main/assets/bili-preload.js` 不同**；
- 登录正常（`isLogin: true, mid: 441742977`）；buvid 稳定；系统/主题状态一致（`mainFile=system`）。

### 新线索（日志独有）
`PlayerService › Initing player exp.` 之后出现 **`Remove expired player`** ——
16:47 起每次启动都删 `userData/player/core.js`（12:07 及更早从未出现）。删除后
`handleGetPlayerInfo` 走"默认路径"分支返回 `./assets/lib/core.js?v=BUILD_CODE`。

### 本轮改动（`824c77cd`）
1. `fix(player-info-guard v1)`：`handleGetPlayerInfo` 整段 try/catch + 打 `player-info: exists=/hashValid=`，
   保证这个 sync 调用永不把页面引导拖死；
2. `fix(diag-net v1)`：`webRequest` 只记 **非 2xx / 加载失败**（去重、上限 60 条）；
3. `fix(blank-diag v1)`：preload 用 DOM `error`/`unhandledrejection` 捞页面异常 + 4s/10s `psnap` 快照
   （页面自己把 `console` 换成了空函数，控制台啥也看不到）。

### 构建后要看的三行
- `player-info: exists=… hashValid=…` —— 文件到底在不在；
- `net-diag: <status> <url>` —— 哪个请求挂了；
- `perr=` / `psnap` —— 页面抛了什么、`#app` 到底有没有子节点。

### 回滚
`tools/backups/app.asar.bak-2b4bc6d0` / `app.js.bak-2b4bc6d0` / `media-bridge-snippet.js.bak-2b4bc6d0`。

### ✅ 结论（17:30 取证版日志给出铁证）

新日志（`1793956642`，HAP = `824c77cd`）三条探针一次全中：

```
player-info: exists=true hashValid=true path=/data/storage/el2/base/files/player/core.js
event=perr ... res=SCRIPT:http://localhost:22331/player/core.js?id=17&token=undefined
event=psnap ... player.html t10&rs=complete&app=0&n=51&sc=11
```

- `app=0` = `#app` 一个子节点都没有 → Vue 从没 mount；
- `perr res=SCRIPT` = 播放器内核脚本**加载失败**；
- 失败地址是 `handleGetPlayerInfo()` 的"本地 exp"分支拼出来的：
  `configService.localServer` = `http://localhost:<localPort>`（**http**，而实际服务是 https；
  `localPort` 是 `getPortPromise` 现挑的 22331，不是日志里那句 3031），
  且 `global.APP_HASH_CODE` 为空 → `token=undefined`。

**为什么 16:47 才开始白**：`userData/player/core.js` 在 16:47 之前**不存在**（所以从来不打印
`Remove expired player`），`!existsSync` 直接走默认分支 `./assets/lib/core.js?v=BUILD_CODE`
（同源、由本地服务从 asar 供给，实测可用）。16:47 那次 app 重新下载并校验通过了 exp 文件，
从此改走上面那条坏 URL → 每次启动都白，且**主窗也一起加载失败**（日志里 `index.html` 同样 perr）。

### 修复：`fix(player-core-url v1)`（`ec26c436`）

`handleGetPlayerInfo()` 固定返回内置那份：
`{"playerSrc": "./assets/lib/core.js?v=" + BUILD_CODE, "playerExpInfo": {}}`。
同一个 SDK（asar 内 `render/assets/lib/core.js`，10,097,755B），走的正是 16:47 之前一直可用的路径。
不碰 `localServer`、不碰 token（那是别的本地资源用的，另案）。

### 验证点（构建后）
- 播放页：`psnap ... app>0`、出现 `/assets/lib/core.js` 请求、`Player window ready!`、`media/status` 有数；
- 主窗：不再出现 `perr res=SCRIPT`；
- 精选页：若它的卡片依赖播放器 SDK，应同步恢复（待实测确认）；
- 日志行 `player-info: use bundled core.js (skip broken local url)` 每次取播放信息打一条，属正常。

### 回滚
`tools/backups/app.asar.bak-824c77cd`。

---

## 十三、2026-11-06 播放窗关闭后任务栏进度条不立即消失（`fix(quickbar-reap v2)`）

### 现象
点关闭（播放窗只是 hidden 复用，不是销毁）后，任务栏图标上的进度条**还挂一会儿**才消失。

### 日志（`1793957061`，HAP = `ec26c436`）
```
17:22:58.611 Start close window: playerWindow
17:22:58.698 quickBar --> progress cleared (player closed)      ← 第 1 次：87ms，正常
17:23:04.482 Start close window …  （第 2 次）无 cleared
17:23:08.626 （第 3 次）无 cleared
17:23:16.272 （第 4 次）无 cleared
17:23:47.358 （第 5 次）无 cleared
17:24:06.613 （第 6 次）无 cleared
```
`hidepause` 全部是 `reason=willClose`、无 `reason=hidden` → 该平台隐藏窗口时
`document.visibilityState` **不变 hidden**（所以「靠可见性变化清理」的思路不成立）。

### 根因
`bili-preload.js` 里：
```js
var goneSent = false;
function reportGone() { if (goneSent) { return; } goneSent = true; postPage({… kind:'gone' …}); }
```
`goneSent` 是**一次性**标记（原本防 pagehide + beforeunload 重复）。但播放窗是 hidden 复用、
页面不销毁也不重载 → 第二次关窗起 `reportGone()` 直接 return，ArkTS 收不到 `kind='gone'`，
只能等 `HEARTBEAT_ALIVE_MS = 12s` 心跳超时兜底 → 「过一会儿才消失」。

### 改动（`676f5efc`，42/42）
1. **preload**：主循环里「页面不是 hidden」就把 `goneSent` 复位 —— 只要这一轮还活着就重新武装，
   每次关窗都能发 `kind='gone'`；
2. **QuickBarProgress.update()**：加 `if (!stateChanged && !visible) return;`
   —— 已经回收的进度条不许被隐藏窗口的残留上报（pct 变了但 playing 没变）重新点亮。

### 验证点
- 连开关 5 次播放窗，每次关后应在 ~100ms 内出现 `progress cleared (player closed)`；
- 关窗后进度条**不再自己冒出来**；
- 最小化播放窗仍**不**回收（心跳继续）。

### 回滚
`tools/backups/app.asar.bak-ec26c436` / `media-bridge-snippet.js.bak-ec26c436` / `QuickBarProgress.ets.bak-ec26c436`。

---

## 十四、2026-11-06 六项体验修复（`46c92bb4`）

| # | 问题 | 处置 |
|---|---|---|
| 1 | Dock 右键残留「打开播放页/打开主窗口」 | `fix(quickbar-cleanup-all)`：按名字删 → **存在即删**（shortcuts 不走这个 API，安全） |
| 2 | 小窗三键在黑底上看不见 | `feat(decor-mini v1)`：非主窗且 `width<760` → 强制 `COLOR_MODE_DARK`（白色） |
| 3 | 开屏偏长 | `fix(splash-v8)`：交接延迟 400→150ms。**没有"固定 N 秒 logo"**，纯事件驱动 + 8s 兜底 |
| 4 | 托盘「取消静音」无效 | `fix(tray-mute v1)`：逐窗取反 → 主进程记目标值，页面端设目标值 |
| 5 | 开屏抢前台 | **未改**（证据不足 + 动预创建播放窗风险高），见 share 文档 |
| 6 | 精选页搜索/小窗按钮重叠 | **未改**（无裁图工具，拿不到像素细节），等局部截图 |

### 关键认知（下次别踩）
- quickBar 的 `getCustomCategories` 返回的是本应用全部自定义分组；我们已完全不用 `addQuickTask`，
  所以**存在即残留**，不要再按名字匹配。
- 开屏时间构成：`Electron 启动 2.1s` + `网页 bundle/首屏 1.3s` + `交接延迟`。只有交接延迟归我们调。
- 托盘静音必须是"目标值"而不是"取反"：B站换清晰度会重建 `<video>`，取反语义会丢。

### 回滚
`app.asar.bak-676f5efc` / `WebAbility.ets.bak-676f5efc` / `Index.ets.bak-676f5efc` / `QuickBarTasks.ets.bak-676f5efc`

---

## 十五、2026-11-06 三项返工（`ecce05f5`）

### 1. 小窗三键仍黑 —— 判据错了
上一版用「非主窗 + 宽度 < 760」判小窗。日志实测小窗**不是** 600×360：
`OnWindowRectChange: 2068X1259 → 1159X718`，宽度 1159 > 760，规则永不命中。
改为**系统三键区宽度**：同一窗口 `captionRect width` 小窗=100 / 正常=140
（`windowTitleButtonRectChange` 事件给的值，存 `titleBtnWidthVp`），`< 120` 即判小窗 → 白色。

### 2. 精选页搜索框压住小窗按钮 —— 绝对定位重叠
`.header_search--input{position:absolute;top:20px;right:var(--win_btns_width)=180px}`，
而精选页比其它页多一个「小窗模式(S)」按钮（32+10）+ 分隔线（11），右侧实际占用 > 180 →
输入框直接盖住按钮。上游 macOS 也是用位移解决的（`.bili_mac .app_header--selected …{right:76px}`）。
本次给精选页加 `.header_search .header_search--input{right:210px!important}`，左移 30px 让位。

### 3. 托盘「取消静音」仍无效 —— 再叠一层音频静音
v1 只改页面 `video.muted`。v2 同时调 `webContents.setAudioMuted(m)`（音频层，与页面实现无关），
并打日志 `tray-mute: muted=<bool>, contents=<n>, hit=<n>`：
- 日志**没有**这行 → 点击没到 Electron（菜单 commandId 映射问题，转构思线/查 libelectron）；
- 有这行但 `hit=0` → getAllWebContents 里没有带 video 的窗口；
- 有这行且 `hit>0` 但仍不生效 → B 站播放器自己拉回音量，需要走它的内部 API。

### 开屏（附本日专用日志 `1793958562` 的分解）
`52.66 建层 → 58.20 loadURL → 02.93 splashReady → ~03.4 撤层`
= **Electron 启动 5.5s** + **网页首屏 4.7s** + 交接 150ms。冷启动那次比平时慢一倍，
但两段大头都不归我们调；能压的只有交接延迟（已 400→150）。

### 回滚
`app.asar.bak-46c92bb4` / `WebAbility.ets.bak-46c92bb4` / `preload_header.bin.bak-46c92bb4`

---

## 十六、2026-11-06 21:35 三处返工（`77811580` · 全部有日志铁证）

### ① 小窗三键「消失两秒又冒出来、没规律」—— 判据自激振荡（我的锅）

日志（`1793970778`）里是标准振荡：

```
21:11:27.573 mini ctrl vis <- 0
21:11:28.065 decor btns hide (win=browser3, mini=true)
21:11:28.075 captionRect: width=0            ← 隐藏后系统把三键区报成 0
21:11:29.065 decor btns show (win=browser3, mini=false)   ← 判据把 0 当成"不是小窗"
21:11:29.079 captionRect: width=100
21:11:34.068 decor btns hide …（循环，1s 一轮）
```

`decor-mini v2` 用 `captionRect.width<120` 判小窗，而**把按钮藏起来之后系统上报 0**，
下一拍就被判成"不是小窗" → 又把按钮显示回来 → 宽度回到 100 → 再藏。改成锁存：

- 只有 `width>0`（按钮可见、读数可信）时才更新判断；
- 退出小窗改用「窗口宽度 > 进小窗那一刻的 1.4 倍」（小窗 1159px : 正常 2068px ≈ 1.78，比值与 DPI 无关）；
- 再加一道「确实从大窗缩下来」（`winW < 见过的最大宽度 × 0.75`），
  避免天生只有两个按钮的窗口（直播/工具窗）被误判。

### ② 开屏仍抢前台 —— 真凶是建窗时的 `alwaysOnTop:true`（上一轮我归因错了）

两轮独立复现，间隔都是十几毫秒：

```
21:14:57.784 AppWindow › Succeeded in setting the window to be topmost.
21:14:57.813 OnWindowVisibilityChange: WINDOW_VISIBLE      ← 29ms
21:15:50.335 AppWindow › Succeeded in setting the window to be topmost.
21:15:50.349 OnWindowVisibilityChange: WINDOW_VISIBLE      ← 14ms
```

建主窗时客户端传 `alwaysOnTop: true`（`HookedBrowserWindow` 参数转储可见），移植层直接
`setWindowTopmost(true)` —— 在鸿蒙上这是「提到所有应用之上」，于是用户开屏时切走就被拽回来。

**上一轮 `fix(boot-focus v1)` 是错的**：它猜是「预创建播放窗」导致，但抢前台发生在
`player-create` **之前 3.6 秒**，而且那版日志里 `player-prewarm: main not focused, defer` 一次都没出现
（`mainWindow.isFocused()` 当时为真）。本轮已把该补丁**整段撤除**。

改法：`AppWindowAdapter.setAlwaysOnTop` 在**启动期**（几何锁未释放，即主窗还没最大化/没超 15s）
忽略「置顶为真」的请求。启动结束后客户端自己的 `applyMainWindowState` 会按"是否钉住"重新下发。

### ③ 精选页搜索框仍压住小窗按钮 —— 写死偏移无效，改运行时测量

`fix(head-mini-gap v1)` 把输入框 `right` 从上游的 212 改成 210，**反而更靠右**（用户看得出"更靠左"的错觉来自它没解决问题）。
上游本来就为精选页留了 `--win_btns_width:212px`，实测仍被压 → 说明右侧真实占用比这个变量大，
猜数字没有意义。改为运行时量 `.right-mini` 的真实左边界，把输入框右边界推到它左边 6px，
只在该按钮存在时生效，并打 `probe headgap&right=..&miniLeft=..&w=..`（下次日志可核）。

### ④ 深色模式下偶现卡片作者名发黑 —— **未改**

主人明确「可以不用管」。没有稳定复现路径（偶现），按「没有证据不改」跳过。

### 验证点（构建后）
- 小窗：三键跟随播放控件消失后**不再自己冒出来**；退出小窗后三键恢复常显；
- 开屏：启动过程中切到别的应用，**不应被拉回**；日志里出现 `setAlwaysOnTop(true) ignored during boot, id=1`；
- 精选页：搜索框不再压住小窗按钮；日志 `headgap right=… miniLeft=… w=…` 三个数应自洽。

### 回滚
`app.asar.bak-41e3d9bb` / `app.js.bak-41e3d9bb` / `preload_header.bin.bak-41e3d9bb` /
`media-bridge-snippet.js.bak-41e3d9bb` / `WebAbility.ets.bak-41e3d9bb` / `AppWindowAdapter.ets.bak-41e3d9bb`

---

## 十七、2026-11-06 21:55 小窗三键：同步 / 还原 / 避让（`b59e9b7d`）

### ① 与播放控件不同步（收晚 2s、出晚 1s）

v1 靠「鼠标 3s 无操作」推断控件已收起，两个问题叠加：

- 收：B站自己按 2s 无操作切，我们等 3s → 再叠轮询 → 晚约 2s；
- 出：鼠标一动就发信号，但 ArkTS 侧 1s 轮询 → 实测 `21:32:08.536 mini ctrl<-1` → `21:32:09.469 show`，晚 933ms。

**正解在页面自己的 DOM 上**（`player.fe08700c.css` 实证）：

| class | 含义 |
|---|---|
| `.app_player.screen_mini` | 当前是小窗（`gi()` 里 `ge.value = true` 后加） |
| `.app_player--active` / `--deactive` | 控件显示中 / 已收起（CSS 据此把 `bpx-player-control-*` 置 `opacity:0`） |

preload 用 MutationObserver 盯 `.app_player` 的 class，变化即 `probe('ctrlvis', 'v=..&mini=..')`；
ArkTS 侧播放类窗口轮询 1s → **200ms**。两边都对齐到 B站自己的节奏。

顺带把小窗状态也交给页面报（`biliMiniMode`），ArkTS 不再从 `captionRect` 反推 ——
v2/v3 都是在猜「这个窗口像不像小窗」。

### ② 退出小窗后仍是两键（最大化回不来）

v3 只比较「最小化/关闭 是否可见」（`wantBtn !== this.decorBtnVisible`）。
退出小窗时 `wantBtn` 仍是 true → **不调系统接口** → 最大化按钮永远回不来（日志实证：退出后再没出现 `captionRect width=140`）。

改成按**三元组**下发并整体比对：

```ts
const wantMax  = !isMiniWin;              // 小窗时隐藏最大化
const stateKey = (wantMax?'1':'0') + '/' + (wantRest?'1':'0');
if (stateKey !== this.decorBtnState) { win.setWindowTitleButtonVisible(wantMax, wantRest, wantRest); }
```

`decorBtnState` 初值 `'1/1'`（建窗本来就是三键），避免第一拍多做一次系统调用。

### ③ 精选页搜索框仍压住小窗按钮 —— v2 一次都没跑

日志里 `headgap` **0 条**。原因：preload 在 **document_start** 执行，此时 `document.head` 还不存在，
v2 里 `(document.head || document.documentElement).appendChild(st)` 抛错 → `catch { return; }` → 整段再没执行。

改 `head-mini-gap v3`：`<style>` **懒创建**（每次 apply 时若无/掉线就建），head 就绪后自然接上。

### 验证点（构建后）
- 小窗：控件一收，三键同时消失；鼠标一动，控件和三键**同时**出现（延迟应 < 300ms）；
- 退出小窗：三键立刻变回三个；日志 `decor btns 1/1 (max/rest, win=browser3, mini=false)`；
- 精选页：搜索框不再压住小窗按钮；日志 `headgap right=… miniLeft=… w=…`，应满足 `right ≈ w - miniLeft + 6`。

### 回滚
`app.asar.bak-77811580` / `WebAbility.ets.bak-77811580` / `MediaSessionAdapter.ets.bak-77811580` / `media-bridge-snippet.js.bak-77811580`

---

## 十八、2026-11-06 22:05 三键占位按官方尺寸 + 进度条"复活"（`90dc80a3`）

### 官方尺寸（查证，以后别再猜）
`window.DecorButtonStyle`：

| 字段 | 默认 | 范围 |
|---|---|---|
| `buttonBackgroundSize` | 28vp | 20–40 |
| `spacingBetweenButtons` | **12vp** | 12–24 |
| `closeButtonRightMargin` | **20vp** | 8–22 |

本机 `getTitleButtonRect()` 实测 **140vp = 3×32 + 2×12 + 20** → 三键**按钮块只有 120vp**，
最右另有 20vp 空白；三键左边界固定在「距窗口右边 140vp」。

### ① 搜索框不动，让「小窗模式(S)」往右
上一版（head-mini-gap v3）是把搜索框左推 24vp，主人反馈"搜索框和三键之间离得好远"。
根因不在搜索框：**隐藏的网页三键占位（147vp）比系统三键（140vp）宽，且没和内边距对齐**，
把「小窗模式」挤到了左边。

改法（纯 CSS，删掉整套运行时测量）：
- 主窗 `.app_header--right-btns`：`width:100px; min-width:0; flex:0 0 100px; margin-right:0; overflow:hidden`
  → 占位左边界 1603−100 = 1503 = 窗口右−140，与系统三键左边界重合；
  「小窗模式」右边界因此落在距右 151（中间只隔 11vp 分隔线），**比原来右移约 30vp**；
- 搜索框回到上游 `right: var(--win_btns_width)`（精选页 212vp），不再被改；
- 播放页 `.app_player--header .right-window-btns{margin-right:-7px}`：
  原占位 = 分隔线21 + 三键126 + `.mr_xs`(5) = 152 → 可见按钮停在距右 164，比系统三键（140）多 24；
  抵掉 7 后 ≈152，留出官方那个 12vp 间距。
  （`.mr_xs` 带 `!important`，故选择器要提一级到 `.app_player--header .right-window-btns`。）

### ② 关掉播放窗后进度条"消失一会儿又冒出来"
日志（`1793973067`）实证：

```
21:50:42.121  progress cleared (player closed)
21:50:43.521  page sub ... vis=0        ← 播放窗已隐藏
21:50:48.514  progress cleared (player closed)   ← 说明中间又被点亮过
```

根因：`QuickBarProgress.update()` 里

```ts
const stateChanged = (playing !== lastPlaying) || !visible;
```

`!visible` 让「不可见」本身也算一次变化 → **任何一条残留上报都会重新点亮**。
而关窗时页面被 pause，正好补发一条 `playing=false` 的媒体状态（v2 那道
`if (!stateChanged && !visible) return;` 因此永远进不去，是死代码）。

改法：
- 不在显示中时，**只有 `playing === true` 才能点亮**（暂停态的残留一律忽略）；
- 再加关窗后 1.5s 冷却（`closedAt`），挡住关窗瞬间的竞态残留；
- 暂停中的进度条（visible=true）行为不变。

### 验证点（构建后）
- 精选页：搜索框位置与上游一致；「小窗模式」紧挨三键左侧（约 11vp），不再压搜索框；
- 播放页：右上可见按钮与系统三键之间约 12vp，不再发空；
- 关掉播放窗：进度条立即消失且**不再自己回来**；连开关多次确认。

### 回滚
`app.asar.bak-b59e9b7d` / `preload_header.bin.bak-b59e9b7d` / `media-bridge-snippet.js.bak-b59e9b7d` / `QuickBarProgress.ets.bak-b59e9b7d`
