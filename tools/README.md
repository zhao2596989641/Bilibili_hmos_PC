# tools/ — bilibili_hmos 工程工具（2026-10-16 断流专项建立）

## ⭐ gather-logs.sh — 一键导出真机日志（2026-11-27 新增）

```bash
# 在**用户自己的系统终端**里跑（hdc 需要用户域/USB 权限，DSH 沙箱内连不上设备）
sh tools/gather-logs.sh --start            # ⭐ 流式：开始后台抓（边用边抓，整段会话）
sh tools/gather-logs.sh --stop             # 停止 + 打包
sh tools/gather-logs.sh                    # 事后抓（只有 hilog 环形缓冲最后 ~10 秒）
sh tools/gather-logs.sh /path/to/out       # 指定输出目录
HDC=/path/to/hdc sh tools/gather-logs.sh   # 显式指定 hdc
```

采集：流式模式整段 `hdc shell hilog`；事后模式先 `hilog -x` 全量兜底，再
`devecocli log --bundle-name com.bilibili.ohos_electron --level D`（v1 没加 level，只拿到 16 行 W/E，
应用 info 日志全丢——2026-11-27 主人实测）
+ Electron `logs/main.log`（v3 用 `hdc shell -b <bundle>` 读应用私有目录，普通 shell 是 Permission denied）
+ `.runtime` / `bilibili-flags.conf` / `bridge_port.txt` + 设备/版本信息 + 构建源 asar md5，最后打 `tar.gz`。

**产出四份 hilog（v4 起）**：

| 文件 | 内容 | 什么时候看 |
|---|---|---|
| `hilog-app.txt` | 主进程 / ArkTS 行为（窗口、托盘、桥、fs-exit…） | **先看这个** |
| `hilog-render.txt` | 渲染子进程（`os_electron:Native_libadapter*`）全量 | 卡顿 / 解码 / GPU 问题 |
| `hilog-render-err.txt` | 上者的 E 级 | **卡顿排查首选** |
| `hilog-full.txt` | 原始全量 | 前三个都没线索时 |

> 🔴 **v4 修的是一个长期的观测盲区**（2026-12-06 发现）：
> 渲染子进程的进程名是 `os_electron:Native_libadapter1`，行首形如
> `E A00000/os_electron:Native_libadapter1/chromium: ...`，
> **既不含 "bilibili" 也不含 "Electron"**（是 `os_electron`，小写 s，且 `/` 前就截断），
> 所以 v3 及以前那条 grep 一条都匹配不到它。
> 实测同一份日志：原模式 55,248 行 → 加上 `os_electron` 后 547,696 行（**10 倍**）。
> 后果：`DequeueOutput failed`（OHOS 解码器僵死 = 播放卡顿根因）在 `hilog-app.txt` 里
> **0 条可见**、在 full 日志里 **101 条**。
>
> v4 起：单独出 `hilog-render.txt` / `hilog-render-err.txt`，**且出现 `DequeueOutput failed`
> 会主动打印报警行**（只数 `failed`，不数正常收尾的 `DequeueOutputBuffer ... End of stream`）。

**排查前先 `--start`，用完 `--stop`；事后 dump 只有 ~10 秒。**

## ⭐ asar_grep.py — 不解包直接搜 asar 内容（2026-11-28 新增）

```bash
# 只读：逐 entry 扫字节，命中打印「内部路径 + 大小 + 各模式出现次数」
python3 tools/asar_grep.py <app.asar> 'window/setFullScreen' 'leaveFullScreen' 'requestFullscreen'
```

用途：定位某个 IPC 通道/字符串到底在 `main/app.js` 还是 `render/assets/lib/core.js` 里，
避免把 77MB 的 asar 整包解到磁盘。看上下文用 `read_asar.py cat <内部路径> <输出>` 抽单个文件。

## ⭐ merge3.py — 上游三方合并（2026-11-27 从 /tmp/mig 沉淀）

```bash
# A=旧上游原版  B=我们的补丁版  C=新上游原版 → D=C+补丁
python3 tools/merge3.py <A> <B> <C> <D> <文件名>
# ⚠️ 第 5 个参数 <文件名> 必填！merge3.py:117 取 sys.argv[1:6]，只给 4 个会 IndexError
```

单行压缩 JS 的伪行 diff + 上下文锚点合并；**合并后必须逐项核对每个补丁标记出现次数**
（2026-11-27 踩过 `_initBridgePortFile` 定义被整体丢弃、调用点还在 → 启动 ReferenceError 的坑）。

## ⭐ verify_patches.py — 补丁锚点自检（2026-11-05 新增 · **改 asar 前后必跑**）

```bash
python3 tools/verify_patches.py                        # 校验当前构建源（63 项）
python3 tools/verify_patches.py --expect-md5 5e5c635d   # 顺便核对基线（当前）
python3 tools/verify_patches.py --quiet                # 只打失败项（适合脚本/SOP）
python3 tools/verify_patches.py --base <上游原始 asar>   # 额外断言「只有 7 个文件不同」
```

- **为什么有它**：1.20 迁移时按「有 `fix(`/`feat(` 标记」挑补丁，漏了 5 处**无标记暗补丁**
  （`app/getTheme`、A3 `getAllWindows`、`window/sendKey`、`debug/openUrl`、`renderLimit`），
  由主人复核才发现。这个工具把那 5 处 + 其余 25 项固化成断言（2026-11-05/06 又加 5 条：主题 3 + 播放窗裸页导航 1 + 关窗看门狗 1；close-fullscreen 两条随根治撤除），**缺一项就非零退出**。
- **只读**：只 parse/read，不写 asar、不改磁盘副本。可随时跑。
- **不绑死混淆名**：render 资产的 hash 每次发版都变，工具从 `render/index.html`、
  `render/player.html` 的 `<script>/<link>` **反查真名**，所以新版也能直接用。
- **顺带校验 preload 构建链**：`header.bin` 是否为 asar 内 preload 的精确前缀、
  `snippet` 是否等于 preload 尾部、`header+snippet` 能否还原、磁盘副本是否与 asar 一致。
  这四条一失败，说明有人绕过 snippet 改了 preload 本体 → **此时按下面的拼接流程会冲掉那处改动**。
- **已做负向测试**：故意删掉 A3 + getTheme 两个锚点 → 精准报 2 项失败、退出码 1。

## patch_asar.py — asar 单文件替换工具

**用途**：把 `app.asar` 内某个文件替换为新内容（就地替换，先自动备份+全流程校验）。

**为什么自建**：本机 npm 安装受限（symlink EACCES），asar 格式简单且已实测验证：
- 格式：`[u32×4 pickle 头][JSON header][数据区]`，数据区**无对齐、无间隙**（7839 文件全连续）；
- `integrity` = 整文件 SHA256 + 每 4MB 分块 SHA256（实测吻合）；
- 无 unpacked 节点（app.asar.unpacked/ 为历史残留）。

### 用法

```bash
cd codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources
python3 /storage/Users/currentUser/Documents/codes/bilibili_hmos/tools/patch_asar.py \
    app.asar main/assets/bili-preload.js <新文件路径> [--dry-run]
```

- 自动备份为 `app.asar.bak-<原md5前8位>`（已存在则跳过）；
- 校验：替换后重新解析 + 目标逐字节校验 + 3 个随机文件抽查 + offset 连续性 + integrity 抽查。
- `--dry-run` 只走全流程不写回（先跑这个确认）。

## 媒体桥（bili-preload.js）修改流程 ⭐

`app/main/assets/bili-preload.js` = **固定头部（61,267B） + `media-bridge-snippet.js`（当前 118,859B）拼接**，
合计 **180,126B**（2026-12-06 实测，基线 `5e5c635d`；历史值 106,387+61,267=167,654B、108,952+61,267=170,219B 均已过期）。
**头部与片段长度都随补丁变化，不要背死数字，
以 `verify_patches.py` 的「构建链」四条断言为准**。

改媒体桥功能的完整流程（以本次 v11 哨兵为例）：

```bash
cd codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources

# 1) 编辑片段源文件
vim app/main/assets/media-bridge-snippet.js

# 2) 语法校验（注意 unset NODE_OPTIONS）
(unset NODE_OPTIONS; node --check app/main/assets/media-bridge-snippet.js)

# 3) 重新拼接 preload = 头部 + 新 snippet
python3 -c "
h = open('/storage/Users/currentUser/Documents/codes/bilibili_hmos/tools/preload_header.bin','rb').read()
s = open('app/main/assets/media-bridge-snippet.js','rb').read()
open('/tmp/new_preload.js','wb').write(h+s)
print('生成', len(h)+len(s), 'B')
"
(unset NODE_OPTIONS; node --check /tmp/new_preload.js)

# 4) dry-run 校验 → 正式替换
python3 /storage/Users/currentUser/Documents/codes/bilibili_hmos/tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/new_preload.js --dry-run
python3 /storage/Users/currentUser/Documents/codes/bilibili_hmos/tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/new_preload.js

# 5) 同步磁盘副本（保持 asar/磁盘一致）
cp /tmp/new_preload.js app/main/assets/bili-preload.js

# 6) 记得记录新 asar md5（写进 docs/STATUS.md §一 + docs/LOGBOOK.md）
md5sum app.asar
```

- `preload_header.bin` = 固定头部留档（**2026-11-05 v1.20 重建：md5 `b7a9705d`，55695B**——
  上游 1.20 preload + 主题/persist 补丁段 + hook 扩展；旧 57538B 版备份
  `tools/backups/preload_header_119_57538.bin`；更早 54099B 为 HDR 版、39011B 为 v11 版，
  备份见 `tools/backups/preload_header_v11_39011.bin`）。
  ✅ **2026-11-05 18:50 复核**：`hide-pause v1/v2` 只改了 snippet，header 未变——
  `header == asar_pre[:55695]` 精确成立，`header + snippet == preload(134,079B)` 逐字节成立。
  即当前拼接链**安全**，重建不会冲掉 hide-pause。
  ⚠️ **每次头部被其他对话改动后，必须先重新拆分（header=preload 中 snippet 起点之前的部分），
  否则 header+snippet 拼接会冲掉别人的改动**。拆分后务必校验 `header` 是 asar 内 preload 的
  精确前缀（`asar_pre[:len(header)] == header`）。
- 构建：改完后走正常 hvigor 构建（**unset NODE_OPTIONS**）；`build/` 缓存会自动刷新，勿手动改。

## asar 备份链

| 版本 | 位置/说明 |
|---|---|
| d6545728 | `tools/backups/app.asar.bak-d6545728`（另有 `.workbuddy/tmp/asar_d6545728.bak`）— 断流修复前基线（功能线 v5 终版） |
| 01a92d54 | 已被后续覆盖（无独立备份）— + 断流自愈哨兵 T-GUARD（fix v11，10-16 晚） |
| ee4d406c / 10535a22 / febebba1 / f76beed3 / fc745b6f / 33165141 | 均已在 `tools/backups/`（10-17 各对话的主题/HDR/v12 中间版本） |
| b7f8ac27 | `tools/backups/` — HDR **全删**版（10-17 晚，他对话） |
| 71326b56 / a3079025 | `tools/backups/` — v12.1（本对话）/ 全窗口系统三键+小窗去关闭（他对话） |
| 1102f158 / 51bf8b90 / b588661c | `tools/backups/` — 哨兵 v11-fix2（10-17）/ 后续两轮（10-18 碰一碰 v4 等） |
| b3d42fd7 | b588661c + **`fix(pad-pause)`**（平板「窗口隐藏即暂停」+ `event=caps` 能力探针，10-18 晚） |
| 87aafb31 | + **`fix(tray-dedupe)` / `fix(quit-by-close)`**（index.js：托盘去掉客户端「退出应用」、主窗关闭时读 `getIsQuitByCloseMain` 决定是否 app.quit()） |
| 09db4174 | + `feat(pip)`（preload：播放页「小窗模式」→ `requestPictureInPicture()`）。**已验证无效**：
移植层 `requestPictureInPicture()` 既不 resolve 也不 reject，视频被摘走后黑屏 |
| 656bf293 | 09db4174 **删掉 `feat(pip)`**（回退到 B 站自带 mini：同窗缩尺寸 + 置顶） |
| e31700ff | 656bf293 + **`fix(diag-hide)`**（preload：右下角「解码诊断」按钮用开关收起，`DECODE_DIAG_BTN_ENABLED=false`，改 true 即恢复） |
| a7a93389 | e31700ff + `fix(live-mini v1)`（index.js：`bili/miniToggle` 缩窗 IPC；preload：拦网页 video PiP） |
| 01bd1eb9 | a7a93389 + `fix(live-mini v2)`（补拦 Document PiP + 同源 iframe 内 PiP）。**已验证无效**：
preload 跑在 contextIsolation 的隔离世界，改 `HTMLVideoElement.prototype` 页面根本看不到；
实测连 `probe=lmini` 都没有，Chromium 照样去开 PiP 窗口（`CreateWindow browser7 timeout`） |
| 0cccf90b | 01bd1eb9 **删掉整段 PiP 拦截**（含 1s 循环里的 iframe 兜底）；
小窗改由 ArkTS `fix(pipparent-v1)` 修系统浮窗创建路径承担 |
| **0bc4549c** | 0cccf90b + **`fix(close-fullscreen v1)`**（preload：收到 `window/willClose`
且当前全屏时主动 `window/setFullScreen(false)`，让客户端自己的 leaveFullScreen 回调去 forceClose） |
| 9988fe37 | **已作废（2026-11-05 上午）** — 上游 v1.20.0-1 首次迁移版：漏了 5 处补丁（app/getTheme / A3 getAllWindows / window/sendKey / debug/openUrl / renderLimit），**不得回滚到此版**：B 站前端 1.20.0.5175；7 个文件补丁全量重落（A1-A5 / dlnotify-v2 / tray 过滤 / quit-by-close / live-mini / splash-v4 / winbtn×2 / theme-fix×2 / preload 33 处）；render 资产换名：index.7f1a7596→index.566f641f、player.5202dd71→player.91b34bf1、player.c5b39db5.css→player.fe08700c.css。备份 `tools/backups/app.asar.bak-0bc4549c` |
| 84941670 | **v1.20.0-1 整改版（2026-11-05 12:xx）**：在 9988fe37 基础上补齐 5 处丢失补丁（app/getTheme 还原+支持主题键参数 / A3 `getAllWindows().length===0` / `window/sendKey` / `debug/openUrl` / `renderLimit` 懒渲染）；逐文件比对：7839 文件中**仅 7 个**与上游不同；preload = header 55,695 + snippet 75,182 = 130,877B 逐字节一致 |
| 59aef418 | `fix(hide-pause v1)`（宽版：隐藏即暂停，副作用是最小化也暂停；已被 v2 取代）preload 132,844B（header 55,695 + snippet 77,149）：① `pauseOnHidden` 从"仅平板"扩到 **PC 的播放窗**；② `hook()` 给 video 挂隐藏期 `play` 守卫（缓冲完自己起播立刻按回，解决冷启动关窗漏 ~1s）；③ `window/willClose` 里先 pause（关闭流程一开始就静音，不等 hideAbility）。备份 `app.asar.bak-84941670` |
| 68e751ae | **历史（2026-11-05 17:30）** — `fix(hide-pause v2)` 精确版：只对**关闭**生效。`closePausePending` 仅由 `window/willClose` 置位、窗口重新可见时清零；最小化播放窗不再暂停（保持原行为）。preload 133,774B（header 55,695 + snippet 78,079）。备份 `app.asar.bak-59aef418` |
| e1b59324 | **2026-11-05 18:43 — 性能线 `PERF_DIAG=false`**：`sampleProc`（每 15s 遍历 `/proc` 全表）与 `mediaCapsProbe`（mcap）默认关闭；preload 134,079B（header 55,695 + snippet 78,384）。备份 `app.asar.bak-68e751ae`；**回滚点为 `tools/backups/app.asar.bak-e1b59324`** |
| 3e16c9f9 | **历史（2026-11-05 19:54 / 77,750,325B）— bug 线攒批重打**：`e1b59324` + **`fix(renderlimit v1)`**（`render/assets/player.91b34bf1.js`：当前集 index>24 时 `renderLimit=max(25,index+5)`，修"从第 N 集打开时侧边栏看不到当前集"；**不删**懒渲染）+ **`fix(tray-warn v1)`**（`index.js`：托盘 label 未匹配时 warn 一次，不改变过滤行为）。asar 77,750,325B（较 `e1b59324` +1,379B）；preload 未动仍 134,079B。`verify_patches --expect-md5 3e16c9f9` → 30/30 |
| 8af93117 | **历史（2026-11-05 21:55 / 77,753,800B）— 主题四 bug 修复**：`3e16c9f9` + `fix(theme-race v1)`（写盘前强制重读 + 读写锁同一路径 + 解析改 localStorage 优先）+ `fix(theme-system v1)`（补 `config/getTheme("SystemTheme")`，1.20 新增 key）+ `feat(decor-theme v1)`（三键颜色随应用主题，POST `/probe?event=theme-decor`）+ 删除 `light_player` 死注入。preload 137,554B（header 59,170 + snippet 78,384）。`verify_patches --expect-md5 8af93117` → **33/33**。备份 `app.asar.bak-3e16c9f9` / `bak-fc0e24b7` / `bak-aa2e42c7` |
| d4bdd842 | **历史（2026-11-05 23:10 / 77,755,106B）— 全屏关窗补关**：`8af93117` + `fix(close-fullscreen v2)`（`media-bridge-snippet.js`：`setFullScreen(false)` 后 200ms 自己补一次 `window/forceClose`——移植层不回发 `window/leaveFullScreen`，B 站"等该事件再关"的逻辑永远等不到，导致全屏下第一次点关闭只退全屏）。preload 138,860B（header 59,170 + snippet 79,690）。`verify_patches --expect-md5 d4bdd842` → **34/34**。备份 `app.asar.bak-8af93117` |
| 9364f6be | **历史（2026-11-06 11:2x / 77,757,223B）— 托盘 14 项菜单 + nav 命令**：`d4bdd842` + `feat(tray-menu)`（`main/app.js` 托盘菜单 4→14 项三组）+ `feat(tray-nav)`（preload 加 `nav:` 分支，**限定 pathname 含 index.html 才执行**）+ render `goToPage` 补 4 个 case（MinePage/MineFavoritePage/MineWatchLaterPage/MessagePage）。备份 `tools/backups/app.asar.bak-9364f6be` |
| b83120c2 | **历史（2026-11-06 12:00 / 77,759,539B）— 窗口操作调用栈探针**：`9364f6be` + `feat(winprobe)`（`media-bridge-snippet.js`：包装 `ipcRenderer.invoke/send/sendSync`，命中 `window/{forceClose,catchClose,setFullScreen,closeWindow,setPlayerVideoSize,playerWindowMiniChange}` 时把调用栈前 3 帧经 `/probe?event=winop` 上报——起因：播放窗打开 0.6s 被关、全屏变浮动，`BrowserWindow.close` 的 hook 无栈）。preload 141,636B（header 59,170 + snippet 82,466）。`verify_patches --expect-md5 b83120c2` → **34/34** |
| fa9762bc | **历史（2026-11-06 12:25 / 77,760,040B）— 托盘菜单 12 项三组**：`b83120c2` + `fix(tray-menu2)`（`main/app.js`：① 关于→官网；② 删「退出应用」（系统自带）；③「静音」→「静音 / 取消静音」；④ 投稿改 `createOrFocusUploadWindow`；⑤ 私信改 DOM 点击 + 800ms 兜底 `shellOpenExternal(message.bilibili.com)`；⑥ 小窗选择器改 `.icon-mini` 的 `closest([class*=app_player--header-icon])`（旧版 `[class*=mini]` 会误命中））。菜单 12 项 + 2 分隔，配合 ArkTS `fix(tray-group)` 切成 3 个 `StatusBarGroupMenu`（系统画细横线）。`verify_patches --expect-md5 fa9762bc` → **34/34** |
| 8a5dcda4 | **历史（2026-11-06 15:20 / 77,761,753B）— 播放窗白屏止血 + 菜单精简**：`fa9762bc` + ① `fix(player-blank v1)`（`media-bridge-snippet.js`：播放页带参加载时把完整 URL 存 localStorage，**裸 `player.html` 加载时 location.replace 回去**——实测关闭播放窗后客户端用裸 URL 重建，之后复用该窗口永不导航 → 永久白屏）；② `feat(quickbar-reap-v2)`（`window/forceClose` 时立刻 `reportGone()`，关窗即回收进度条，不再等 12s 心跳超时）；③ `main/app.js` 删「私信」「投稿」两项（实测均不可用）。preload 144,015B（header 59,170 + snippet 84,845）。`verify_patches --expect-md5 8a5dcda4` → **34/34** |
| 23bdf546 | **历史（2026-11-06 15:1x / 77,760,716B）— 播放窗白屏根治**：`8a5dcda4` + ① `fix(player-nav v1)`（`main/app.js` → `createOrFocusPlayerWindow` 复用分支：窗口当前停在**裸 `player.html`**（无 query / `about:blank` / 空）时先 `loadURL` 到目标地址再 `show`；带 query 的播放页不动，避免把「页内切视频」变成整页重载）；② **撤掉** `fix(player-blank v1)`（改由主进程导航；页面自我恢复会让隐藏的预热窗自动加载上一个视频 → 起播/占带宽/可能漏音）；③ 创建分支加 `player-create: params=… stack=…` 日志，用于锁定「谁在关窗后 0.28s 用裸 URL 重建窗口」。preload 142,509B（header 59,170 + snippet 83,339）。`verify_patches --expect-md5 23bdf546` → **35/35**。备份 `app.asar.bak-8a5dcda4` |
| 4ec6b1e2 | **历史（2026-11-06 15:40 / 77,759,469B）— 关窗根治 v1**：`23bdf546` + `fix(close-owner v1)`（`main/app.js` close 处理器：非主窗关闭前 `setFullScreen(false)` → 0ms 后补发 `window/leaveFullScreen` + `window/fullScreenChange`（移植层不回发原生 `leave-full-screen`）→ 发完 `window/willClose` 挂 **1200ms 看门狗**，窗口既没销毁也没隐藏就按应用语义 hide）；**撤掉** preload `close-fullscreen v1/v2`（`closefs` 探针 + 200ms 盲补 forceClose），只留 `hide-pause v2`。preload 140,359B（header 59,170 + snippet 81,189）。`verify_patches --expect-md5 4ec6b1e2` → **35/35**。备份 `app.asar.bak-23bdf546` |
| 137749b9 | **历史（2026-11-06 15:52 / 77,759,850B）— 关窗 v3**：（2026-11-06 15:52 / 77,759,850B）— 关窗 v3**：`4ec6b1e2` → 性能线 `c65ba7f7`（v2：所有窗口无条件补发 `leaveFullScreen` + 看门狗覆盖主窗 + `__closeWd` 去重）→ v3 收敛：① 只对**非主窗**退全屏（主窗全屏→托盘→恢复要保持全屏）；② 主窗不补发 `leaveFullScreen`，播放类窗口仍无条件补；③ 主窗看门狗加判据「已 uncatch = 页面跑过 → 不接管」，避免踩掉主窗 `quitDialogPoped` 的合法拒绝分支。`verify_patches --expect-md5 137749b9` → **36/36**。备份 `app.asar.bak-c65ba7f7` / `bak-4ec6b1e2` |
| 9bacb06b | **历史（2026-11-06 16:05 / 77,760,306B）— 全篇审查收尾**：（2026-11-06 16:05 / 77,760,306B）— 全篇审查收尾**：`137749b9` + `fix(close-watchdog-pause)`（看门狗接管前 `executeJavaScript` 暂停页面 video，补上"页面没收到 willClose → 没人暂停 → 窗关了声还在"的缺口）；外加 `MediaSessionAdapter.ets` 的 `DL_PROBE=false`（dlnotify 四探针默认关，日志约减半；代码保留，复查改 true 重编）。`verify_patches --expect-md5 9bacb06b` → **37/37**。备份 `app.asar.bak-137749b9` / `MediaSessionAdapter.ets.bak-137749b9` |
| 3db1285c | **历史（2026-11-06 16:15 / 77,760,753B）— 收尾**：（2026-11-06 16:15 / 77,760,753B）— 收尾**：`ddc61b3b`（性能线 `sysfp-fork-err` + `metric-null-guard`）+ ① 给 `metric-null-guard` 补标记与断言（**无行为改动**）；② 撤回试加的 `applog-spawn-guard`（实测系统有 `/bin/tail`，无证据不留）。`verify_patches --expect-md5 3db1285c` → **39/39**。备份 `app.asar.bak-ddc61b3b` |
| 2b4bc6d0 | **历史（2026-11-06 16:58 / 77,760,788B）— 回退 player-nav**：`3db1285c` 构建后播放窗**全白**（导航后页面只有空壳 `total=51/video=0`，URL 参数对 1.20 播放页无效）→ 撤掉 `fix(player-nav v1)`，换成 `fix(player-emit-diag)`（记录 ready / 当时 URL / params，供下次白屏定位）。`verify_patches --expect-md5 2b4bc6d0` → **39/39**。备份 `app.asar.bak-3db1285c` |
| 824c77cd | **历史（2026-11-06 17:15 / 77,764,830B）— 播放器白屏取证**：`2b4bc6d0` + ① `fix(player-info-guard v1)`（`handleGetPlayerInfo` 全包 try/catch + `player-info: exists=/hashValid=` 日志——播放页引导第一步就 sync 取它，抛了就整页白）；② `fix(diag-net v1)`（`webRequest` 只记非 2xx/加载失败，去重上限 60 条，正常请求零日志）；③ `fix(blank-diag v1)`（preload 从 DOM `error`/`unhandledrejection` 捞页面错误 + 4s/10s `psnap` 快照）。preload 142,280B（header 59,170 + snippet 83,110）。`verify_patches --expect-md5 824c77cd` → **42/42**。备份 `app.asar.bak-2b4bc6d0` |
| ⚠️ 中间省略 | `824c77cd` 之后又走了 `ec26c436`（固定内置 core.js 治白屏）→ `676f5efc` → `41e3d9bb` → `77811580`（开屏抢前台）→ `b59e9b7d` → `90dc80a3`（quickbar 不复活 + head-mini-gap v4）→ `ea045f19`（`fix(mini-gap v1)` 小窗两键 96→90vp）。逐版说明见 `docs/LOGBOOK.md` 与 `tools/README.md` 下方的 md5 速查表 |
| e125e0b4 | **历史（2026-11-08 14:48 / 77,771,857B）— 播放器灰白加载罩屏蔽**：`ea045f19` + `fix(video-loading-hide v1)`（`media-bridge-snippet.js`：注入 `.app_video--loading{display:none!important}`。切上/下P、起播时那整片灰白是 **B 站前端组件**（`render/assets/index.78c1c5b5.css`），非移植层；灰的来源是 `html.bili_light .app_video--loading:not(.dark-loading) .app_video--loading-bg{background-color:#ffffffb3}` 叠在 `#000` 上。只隐藏视觉层，不动 Vue `v-show` 状态机与播放逻辑；开关 `VIDEO_LOADING_HIDE` 可一键回退）。preload 149,867B（header 61,267 + snippet 88,600）。`verify_patches --expect-md5 e125e0b4` → **46/46**。备份 `app.asar.bak-ea045f19` / `media-bridge-snippet.js.bak-ea045f19` |
| a9467c68 | **历史（2026-11-09 15:0x / 77,776,949B）— 应用分身适配**：`e125e0b4` + `feat(appclone)`（**纯 preload + ArkTS**，`main/app.js` 未动）：① `AppScope/app.json5` 加 `multiAppMode{appClone, maxCount:5}`（appClone 官方上限 5，创建入口在系统「设置 → 系统 → 应用分身」）；② `MediaSessionAdapter.ets` 端口按分身分段 `23333 + appIndex*10`（`ApplicationInfo.appIndex`，API 12），监听成功后把**实际端口**落盘 `filesDir/bridge_port.txt`；③ `media-bridge-snippet.js` 端口发现四级兜底 S1 `BILI_BRIDGE_PORT` 环境变量 → S2 读沙箱 `bridge_port.txt` → S3 `/proc/{cmdline,cgroup,maps}` 反推 `appcloneN` → S4 默认 23333；④ 加 `probe=bridgeport` / `probe=paths`（上报 userData/temp/HOME，用于验证 libelectron 是否按分身隔离数据）。⚠️ **为什么必须分段**：127.0.0.1 全机共享，两个分身都用 23333 会让 preload 打到**另一个分身**的 server（播控串台/碰一碰传错窗口）。preload 154,959B（header 61,267 + snippet 93,692）。`verify_patches --expect-md5 a9467c68` → **46/46**。备份 `app.asar.bak-e125e0b4` / `bak-e5c1216a` / `appclone-20261109/*` |
| 005f9656 | **历史（2026-11-11 12:21 / 77,784,867B）— `feat(adblock v2)` 首页广告卡片屏蔽**：`a9467c68` + 判据只认 `.picture-ad-card`、隐藏母容器 `.app_home--video-item`（连 `mb_x40` 一起消失，后面自动补位）；绝不能用 `stats--adicon`/`info--ad` 当"藏哪层"的依据（v1/v1.1 因此误杀视频卡）。preload **162,877B**（header 61,267 + snippet 101,610）。`verify_patches --expect-md5 005f9656` → **46/46**；HAP（11-11 12:23）内 asar 与之一致。备份：`bak-4318d71f`/`bak-952e8870`/`bak-43bff986`/`bak-a9467c68`。细节 → `topics/adblock-2026-11-10.md`；**完整交接 → `HANDOFF-DSH-2026-11-27.md`** |
| 017862c9 | **中间态（2026-11-27 16:26 / 77,788,582B，被 4c35829f 取代）— 第一轮 bug 修复 B1–B9（首版）**：`005f9656` + ① **B2 上游根因 backport**（`index.js`：`global.APP_HASH_CODE = randomBytes(16)`，同上游 `5dbaed5d`/v1.20.0-2；**撤掉** `fix(player-core-url v1)` 绕行，`main/app.js` 恢复官方 `handleGetPlayerInfo`）；② **B3 下载通知分身端口 + keep-alive**（`main/app.js`：端口读 `BILI_BRIDGE_PORT_FILE`→`bridge_port.txt`，共享 `http.Agent({keepAlive:true})`，成功发送日志默认关）；③ **B4 分身端口文件绝对路径**（ArkTS `WebAbility` 经 `--bili-bridge-port-file=` 传给主进程 → preload S2 优先读；snippet 的 env 候选提到 userData 之前）；④ **B9 托盘失效显式告警**（`index.js`：未命中标签从 warn 改 error，并检测"疑似托盘但整份未命中"）。ArkTS 侧 B1 托盘图标按密度缩到 ≤24vp、B5 空 URI 日志降噪、B7 资源表封顶/窗口销毁清理、B8 close-scope 5s 兜底。preload **163,513B**（header 61,267 + snippet 102,246）。`verify_patches --expect-md5 017862c9` → **49/49**；HAP（11-27 16:26）内 asar 与之一致（`verify_hap` 已核）。中间回滚点：`bak-005f9656`（改前）/ `bak-df2b75a5`（仅 index.js）/ `bak-e7bc5f19`（index.js+app.js）。验证清单 → 根目录 `REPORT-BUGFIX-2026-11-27.md` |
| 4c35829f | **中间态（2026-11-27 16:29 / 77,790,230B，被 8c61fd69 取代）— B4 加 IPC 保险（第一轮定稿）**：`017862c9` + ① `index.js` 注册同步 IPC `bili/bridgePortInfo`（preload 直接问主进程要端口，读文件发生在调用当下，不依赖 renderer 继承 `process.env`）② `media-bridge-snippet.js` 的 S2 先走该 IPC（`src=ipc`），拿不到再退回 env 路径 / userData / temp。preload **164,386B**（header 61,267 + snippet 103,119）。`verify_patches --expect-md5 4c35829f` → **49/49**；HAP（11-27 16:29 / 314,986,711B）内 asar 与之一致。中间回滚点：`bak-005f9656`（改前）/ `bak-df2b75a5`（仅 index.js）/ `bak-e7bc5f19`（index.js+app.js）/ `bak-017862c9`（首版 index.js）/ `bak-77f6979f`（首版 preload）。验证清单 → 根目录 `REPORT-BUGFIX-2026-11-27.md` |
| 8c61fd69 | **历史（2026-11-27 17:38 / 77,790,779B）— 第二轮：冷启动白色小窗**：`4c35829f` + ① `main/app.js` `fix(mini-stale v1)`：冷启动预创建播放窗不沿用遗留 mini 模式（并清持久化值）② ArkTS `AppWindowAdapter` `fix(win-show-early v4)`：主窗 `splashReady` 前一律 `STARTUP_HIDE`，0 尺寸窗口不早显 ③ `tools/gather-logs.sh` v2（`--level D` + 全量 hilog）④ ArkTS `fix(share-thumb-cleanup v1)`：`share_*.jpg` 保留最新 20 张（日志实见 555 张 / 52.4MB）。preload 未动（164,386B）。`verify_patches --expect-md5 8c61fd69` → **50/50**；HAP（11-27 19:48 / 314,996,145B）内 asar 与之一致。备份：`bak-4c35829f`（改前）/`AppWindowAdapter.ets.bak-20261127b` / `ShareMetaService.ets.bak-20261127c`。走查清单 → `REPORT-BUGFIX2-2026-11-27.md` |
| 652ad7c7 | **历史（2026-11-27 20:07 / 77,792,892B）— 追平上游 v1.20.0-3**：基线由 `8c61fd69` 换成上游 **v1.20.0-3** 原包（`.workbuddy/tmp/asar_1203/app/app.asar`，md5 `e9681e7b`，77,645,245B）；**7839 个文件里只有 `index.js` 变了（+2632B）**，其余 6 个补丁文件上游字节未动，直接沿用。上游两处运行时改动：① `global.APP_HASH_CODE = crypto.randomBytes(16).toString("hex")`（`5dbaed5d`，治播放器 `token=undefined` 白屏根因）② `BrowserWindow.contentView.on("bounds-changed")` → 单窗模式下重排 `layoutShownSurface/layoutPlayerFloat`（`83d8012a`）。**按「上游优先」：撤掉我们 B2 的 APP_HASH_CODE backport（改由上游实现承担）；`fix(player-core-url)` 绕行早已撤除。**迁移用三方合并（伪行 + 上下文定位），**踩到并修复一次静默丢失**：`appclone 端口文件` 补丁与 APP_HASH_CODE 同一 hunk，整体 MISS 后定义丢失而调用仍在（会 `ReferenceError`），已按原文补回。`verify_patches` 的 APP_HASH_CODE 断言改为语义判据（上游实现也算过），仍 **50 项**。`verify_patches --expect-md5 652ad7c7` → **50/50**；与上游原包比对「仅 7 个文件不同」。**HAP（11-27 20:07 / 315,004,336B）为 dsh 本机用 `devecocli build` 自构建**，`verify_hap` 已核一致。回滚点 `tools/backups/app.asar.bak-8c61fd69`。报告 → `REPORT-UPSTREAM-2026-11-27.md` |
| **3150fb1f** | **历史（2026-11-27 22:04 / 77,796,160B）— 播放卡顿专项 `fix(v11-nudge v1)`**：`652ad7c7` + ① **v11 断流哨兵加「seek 轻推」第一级**（`media-bridge-snippet.js`：`frozen≥4000 && buffered覆盖 && rs≤2 && pos≥1` 时 `currentTime += 0.15` 强制解码器重建解码路径，3s 内未推进才走原整页 `location.reload()`；每视频一次、换源重置、防循环上限保留）② **v12 起播阈值 15s→6s、重试间隔 10s→4s**（日志实证一次 `v.play()` 即可恢复，却白等 15s）。背景：`REPORT-STALL-2026-11-27.md`（不是网络慢，是 OHOS 解码器僵死：`DequeueOutput failed`+`wait for key`，元素 paused=false 但 currentTime 冻结 11s、rs=1、**buffered 覆盖**→数据在缓冲里，"下载几 k"是 MSE append 被堵后播放器不再请求分片的结果）。preload **167,654B**（header 61,267 + snippet 106,387）。`verify_patches --expect-md5 3150fb1f` → **52/52**（新增 2 条断言：轻推标记 + v12 阈值）；HAP（22:04 / 315,012,529B；**23:20 由 bug 对话复建 315,020,844B，含 ArkTS 复核补丁**）内 asar 与之一致（本机自构建）。回滚点 `tools/backups/app.asar.bak-652ad7c7`。复核报告 → `REPORT-REVIEW-2026-11-27.md` |
| d2857d34 | **历史（2026-11-28 23:04 / 77,799,199B）— `fix(fs-exit v1)`**：preload 监听 `fullscreenchange` 补发 `window/setFullScreen(false)` + `main/app.js` 留痕 + ArkTS `unMaximize` 改「recover→350ms 验→再 recover」+ `setBounds` 还原意图识别。55/55。回滚 `tools/backups/app.asar.bak-3150fb1f`。详见 `share/REPORT-FSEXIT-2026-11-28.md` |
| f6022c8c | **历史（2026-12-03 17:46 / 77,805,757B）— `fix(warm-show v1)`**：裸播放页（`isWindowNewOpen=true` 且 `video=0`）误显示自愈，preload 单文件。58/58。详见 `REPORT-WARMSHOW-2026-12-03.md` |
| 020ec196 | **历史（2026-12-05 23:16 / 77,808,195B）— `fix(guard v13)` + `fix(fs-exit v2)`**：暂停恢复自愈（frozen≥4000 && buffered 覆盖 && rs≤2 时 seek 轻推）+ 全屏退出二级复验。61/61。详见 `REPORT-GUARDV13-2026-12-05.md` |
| 17f4565d | **历史（2026-12-06 00:0x / 77,808,774B）— `fix(fs-exit v3)`**：不依赖不确定的 ArkTS 通道，主进程三级复验补发；实测 8/8 一级成功。62/62。详见 `REPORT-FSEXITV3-2026-12-05.md`。回滚 `bak-17f4565d` |
| **5e5c635d** | **⭐ 当前构建源（2026-12-06 14:04 / 77,809,685B）— `fix(guard v14)`**：`17f4565d` + 起播卡顿放行（`guardMaxPos<5` 时不再一律 return，改为要求 buffered 覆盖 + rs≤2 + 冻结≥8s 三重条件）。**63/63**；preload 61,267+118,859=**180,126B**；HAP 315,089,943B / 440 条目。详见 `REPORT-VERIFY-2026-12-06.md` |

## ⭐ verify_hap.py — 校验「HAP 里装的 asar」是不是当前构建源（2026-11-06 新增）

```bash
python3 tools/verify_hap.py                              # 校验默认输出路径的 signed.hap
python3 tools/verify_hap.py path/to/xxx.hap --expect-md5 3db1285c
```

- **为什么有它**：已出现两次「代码改了 / asar 重打了，但构建用的是旧包」——11-06 12:29 的 HAP 里是
  `fa9762bc`，当时构建源已是 `8a5dcda4`；结果拿新日志分析旧行为，白查一轮。
- **只读**：打开 zip 读 `resources/resfile/resources/app.asar`，算 md5/大小，与构建源比对；不写任何文件。
- **返回码**：0 = 一致；1 = 不一致（附两边 md5/大小/时间）；2 = 文件或条目不存在。
- **看日志前的第一步**：先跑它，把 HAP 的 asar md5 写在结论第一行（日志身份）。

⚠️ **构建源纪律（2026-10-16 实测）**：`web_engine/src/main/resources/resfile/resources/` 会被**整目录拷入 HAP**
（链：`web_engine/src/.../resfile/` → `electron/build/.../resfile/` → HAP 内 `resources/resfile/`）：

- **禁止**在该目录放备份/杂物——曾因 `app.asar.bak-d6545728` 留在该处，导致签名包（387MB）多携带 72MB 冗余；
- asar 备份统一放 `tools/backups/`（或 `.workbuddy/tmp/`），改包工具 `patch_asar.py` 的自动备份也应留意
  （如放回源目录需事后移出）。**2026-10-17 晚已批量清理 4 个残留备份（f76beed3/fc745b6f/b7f8ac27/33165141）→ 未来包体再减 ~288MB**。


## read_asar.py — asar 只读工具（2026-10-17 新增）

```bash
python3 tools/read_asar.py <asar> ls [路径前缀]      # 列文件
python3 tools/read_asar.py <asar> cat <内部路径> <输出>  # 抽单文件（会打印 integrity 是否吻合）
python3 tools/read_asar.py <asar> stat <内部路径>
```

⚠️ **数据区起点 = `16 + json_len + ((4 - json_len % 4) % 4)`**，
不是 `16 + v[1]`（用 v[1] 会整体偏移 8 字节，抽出来 sha256 对不上，容易误判 asar 损坏）。
定位方法：拿 `render/player.html` 的 integrity 哈希逐个候选偏移暴力比对，已实测确认。

## preload 构建链（2026-10-17 补记）⭐

`app/main/assets/bili-preload.js` = **`tools/preload_header.bin` + `media-bridge-snippet.js`**（字节级拼接）。

改动 HDR/主题这类「顶部块」→ 落在 **header**；改动媒体桥内部 → 落在 **snippet**。
**两边都要同步回源文件**，否则下一次从 header+snippet 重建会把改动冲掉（10-17 踩过）。
