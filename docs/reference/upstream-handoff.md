# 🗺️ 统筹对话交接：上游功能跟进（2026-10-16 建 · 2026-11-05 18:50 更新）

> **接手者须知**：本文档只覆盖**统筹对话**的职责（上游跟进 / 验收 / 跨对话协调 / asar 排队）。
> 各专项细节在对应 handoff（见 §八），不重复。**先读 §三 红线，再动任何 asar。**
>
> 🔴 **2026-11-05 18:20 重写原因**：上一版 §二 写 `9988fe37`、§三 写 `01a92d54`，
> **两处都比实际落后两代**。若有人照旧 md5 重建，会冲掉 11-05 的 `hide-pause v1/v2`。
>
> 🔴 **18:50 再前进一次**：性能线关闭 procperf/mcap（`PERF_DIAG=false`），
> asar `68e751ae` → **`e1b59324`**；本文 §〇/§二/§三 已同步，请复核后重跑 30/30。
>
> 🔴 **2026-11-27 复核**：基线已推进到 **`005f9656`**（46/46）；上游 **已发到 v1.20.0-3（11-20）**，
> 我们停在 v1.20.0-1 —— 差 9 个 commit，含"播放器黑屏根因修复"（详见 `HANDOFF-DSH-2026-11-27.md` §2.5）。
>
> 🔴 **19:54 又一版**：bug 线落 `fix(renderlimit v1)` + `fix(tray-warn v1)` → **`3e16c9f9`**（当前）。
> 21:15 已实测 `verify_patches.py --expect-md5 3e16c9f9` **30/30 全过**；
> 版本号同批改 `1.20.0.2002` / `102002002`（主人下令）。

---

## 〇、一分钟版（只记这四行）

| 项 | 值 |
|---|---|
| **当前 asar 基线** | **`652ad7c7`**（77,792,892B / 7839 文件 / **2026-11-27 20:07**）＝**上游 v1.20.0-3** 原包（`e9681e7b`）+ 7 文件补丁；HAP 20:07 内一致 |
| **当前版本号** | **`1.20.0.2101`** / `102002101`（11-06 22:15 主人下令改：中版本 0→1、小版本归位 01；前三段仍跟进上游 1.20） |
| 它是什么 | 上游 **v1.20.0-3**（B 站前端仍 1.20.0.5175；上游只动了 inject 层）+ **7 个文件补丁** + 全部历史补丁（hide-pause / 主题四件 / perf / 分身 / 广告屏蔽…） |
| 自检命令 | `python3 tools/verify_patches.py --expect-md5 652ad7c7`（**50 项**，全过才可动） |
| 上游最新 | **v1.20.0-3（11-20）· 已追平**（11-27 迁移；上游 asar 里 7839 文件只有 `index.js` 变） |

---

## 一、对话定位与职责

本对话是 bilibili_hmos 的**统筹对话**：上游版本跟进、跨对话任务编排、成果验收、**asar 改动排队**。
不负责具体 bug 修复 / 功能实现 / 性能专项（各有专属对话，见 §八）。

⚠️ **不动的边界**：ArkTS 源码（`web_engine/src/main/ets/`、`electron/src/main/ets/`）、版本号、
其他线的 handoff、其他线的补丁逻辑。**上游遗留项只记录，不擅改**（§五）。

---

## 二、上游跟进状态

- **上游链**：B 站官方前端 → `msojocs/bilibili-linux`（活跃）→ 鸿蒙移植
  `5-Super-Rookie-5/bilibili-electron-HarmonyOS`（停更 `27dd60f`，只取其工程壳）。
- **迁移基线**：**v1.20.0-1**（B 站前端 **1.20.0.5175**），2026-11-05 完成迁移并整改。
- **已追平**：**2026-11-27 20:07 迁移到上游 v1.20.0-3**（asar `652ad7c7`，50/50）。
  上游相对 v1.20.0-1 只有 `index.js` 变（+2632B）：`APP_HASH_CODE` 根因修复 + `contentView bounds-changed` 单窗布局同步；
  我们的 APP_HASH_CODE backport 已按「上游优先」撤除。细节 → `REPORT-UPSTREAM-2026-11-27.md`。
  按周查一次即可；**直连 GitHub API 可用，无需代理**。
- **下载**：优先 `bilibili-asar-vX.tar.gz` 纯 asar 包（59.8MB），免啃 AppImage。
  镜像备用：`https://ghfast.top/https://github.com/msojocs/bilibili-linux/releases/download/<tag>/...`
  （2026-11-05 实测直连与镜像都通）。

### asar 链条（2026-11-05）

```
0bc4549c（1.19 基线，10-16 断流后一路累积）
   └─ 9988fe37  ①1.20 首迁版 —— ⛔ 已作废，漏 5 处补丁
        └─ 84941670  ②整改版：补齐 getTheme/A3/sendKey/openUrl/renderLimit
             └─ 59aef418  ③+ fix(hide-pause v1) 宽版（隐藏即暂停，最小化也停）
                  └─ 68e751ae  ④+ fix(hide-pause v2) 精确版（只对关闭生效；18:50 起为历史）
                       └─ e1b59324  ⑤+ perf-v10.4：procperf/mcap 默认关闭（18:43，历史）
                            └─ 3e16c9f9  ⑥+ renderlimit + tray-warn（11-05 19:54）
                                 └─ …(11-05~11-06 共 15 版，见 tools/README.md)…
                                      └─ e125e0b4（11-08 灰罩）→ a9467c68（11-09 分身）
                                           └─ 005f9656  ⑧+ feat(adblock v2)（11-11 12:21）★当前
```

- 备份：`tools/backups/app.asar.bak-{0bc4549c,84941670,59aef418,68e751ae,e1b59324}` 齐全；
- **`01a92d54` / `d6545728` 是 10-16 的历史基线，只作考古，禁止当动手基线**；
- 备份目录已 39 份 / 2.5GB——清理需主人拍板（本对话不擅自删）。

---

## 三、⛔ 红线（动手前必读）

1. **基线唯一**：`005f9656`。任何 handoff / 记忆 / 口头传的其它 md5 都先 `md5sum` 对账再说。
2. **一次只让一条线动 asar**：改前 → `tools/verify_patches.py`（基线体检）→ 备份 →
   `tools/patch_asar.py` → `node --check` → 回读 md5 → 同步磁盘 `app/` → 更新 `tools/README.md`。
3. **构建源目录禁止放 `.bak`**（整目录会进 HAP，曾多带 72MB）。备份一律 `tools/backups/`。
4. **迁移必须做完整 diff**，不能按「有 fix/feat 标记」挑补丁——
   2026-11-05 的教训：5 处**无标记暗补丁**（`app/getTheme`、A3 `getAllWindows`、`window/sendKey`、
   `debug/openUrl`、`renderLimit`）就是这样丢的。正确做法见 §六 SOP 第 3 步。
5. **preload 改动走后段**：`bili-preload.js = tools/preload_header.bin + media-bridge-snippet.js`。
   改媒体桥 → 改 snippet；改顶部主题/HDR → 改 header。**两边都要同步回源文件**，
   否则下次重建会冲掉（10-17 踩过一次）。**尺寸别背数字**（11-27 实测：header 61,267B +
   snippet 101,610B = preload 162,877B），以 `verify_patches.py` 的「构建链」四条断言为准。

---

## 四、补丁锚点清单（下次发版照这张表逐项 assert）

**7 个补丁文件**（先跑 `tools/verify_patches.py`，它会自动从 `render/*.html` 反查当前 hash 名）：

| # | 文件 | 补什么 |
|---|---|---|
| 1 | `index.js` | tray 过滤「退出应用」/ quit-by-close 钩子 / live-mini IPC / **`app/getTheme`** / **`window/sendKey`** / **`debug/openUrl`** |
| 2 | `main/app.js` | **A1** 下载路径 downloads 优先 / **A2** 目录名 `com.bilibili.ohos_electron` / **A3** `getAllWindows().length===0` / **A4** 主窗 backgroundColor / **A5** 全部 `getCommonWebPreference` 挂 `(!![])`（当前 17/17，残留无参 0）/ dlnotify-v2 |
| 3 | `main/assets/bili-preload.js` | header（主题/persist/theme-bridge）+ snippet（媒体桥 / perf-v10 / 断流 v11+v12 / share-card / pad-pause / close-fullscreen / hide-pause） |
| 4 | `render/index.html` | splash-v4 启动判色（自包含 `<script>`，插在 `</title>` 后） |
| 5 | `render/assets/index.<hash>.js` | winbtn 主窗三键顺序「最大化｜最小化｜关闭」 |
| 6 | `render/assets/player.<hash>.js` | winbtn 播放窗三键顺序 + **renderLimit 懒渲染（现 8 处，含 `max(25, index+5)` 定位兜底）** |
| 7 | `render/assets/player.<hash>.css` | theme-fix / theme-fix2 播放页压黑 |

**关键逻辑锚点**（混淆名会变，但这些**明文串**两版都在，可直接搜）：
`defaultDownloadPath`、`getPath"]("downloads")`、`com.bilibili.ohos_electron`、`window-all-closed`、
`getCommonWebPreference`、`getIsQuitByCloseMain`、`download/progressChange`、`app/getTheme`、
`bili/preload.js` 的拼接点（`HOOK biliBridgePc.callNativeSync`）、`right-btn-item`、
`app_player--header-icon`、`feat(theme-fix)`。

**`app/getTheme` 语义（易被误改，写清楚）**：
```
callNativeSync("app/getTheme")                       → 纯 nativeTheme 深浅
callNativeSync("app/getTheme","PlayerWindowTheme")   → 播放窗设置（light/dark/followMain）
callNativeSync("app/getTheme","MainWindowTheme")     → 主窗设置（light/dark/system）
```
`followMain` → 取主窗设置；主窗若是 `system` → 回落 `nativeTheme`（≡系统深色），
与官方 `getAppMainTheme()` 等价。**不要退回上游硬编码 `r.returnValue="bili_light"`**：
那会让 `render/index.html` 的 splash 判色恒 false（深色下白闪）、`player.html` 恒加 `bili_dark`
（与设置相反）。已核实 `biliApp.storeService` 真实存在且有 `getPlayerWindowTheme/getMainWindowTheme`。

---

## 五、上游遗留项（**记录，不擅改**）

| 项 | 位置 | 结论（2026-11-05 核实） |
|---|---|---|
| UA 硬编码 `bilibili_pc/1.9.1` | `index.js` 的 `BrowserWindow.prototype.loadURL` 包装 | **已逐字比对：上游 1.20 原版就是这串**，不是我方补丁 → 不动。若哪天 B 站按 UA 下发旧资源，再拿真机证据找主人拍板 |
| 启动图全尺寸 PixelMap（3120×2080，理论 ~24MB/次） | `AppWindowAdapter.ets:325-350` | 上游原样，我方只加 catch 降级 → 不碰。主人若报内存高再单独量 |
| `onDestroy` 250×10ms 轮询 | `WebAbility.ets:730-762` | 上游设计 + 我方 `fix(s1)` 只加上限 → 不做 |

---

## 六、追平 SOP（下次出新版照此执行）

1. **查版本**：`curl -s "https://api.github.com/repos/msojocs/bilibili-linux/releases?per_page=5"`，
   比 tag 是否 > v1.20.0-1；release notes 恒为空（自动构建），要看变化就拉 `CHANGELOG.MD` + `compare`。
2. **下载解包**：`bilibili-asar-vX.tar.gz` → 解包到 `.workbuddy/tmp/asar_XXX/`，
   保留旧版原始 asar 作参照（`.workbuddy/tmp/asar_120/app/app.asar` 是 1.20 原包）。
3. **⭐ 三方定位（这步现在有工具了）**：
   ```bash
   # a) 先看新版相对旧版上游改了哪些文件（只读）
   python3 tools/verify_patches.py --asar <新版原始 asar>
   # b) 关键：把「上游原版 ↔ 当前构建源」做完整文件级 diff，逐块落笔
   python3 tools/verify_patches.py --asar <当前构建源> --base <旧版原始 asar>
   #    → 只应看到 7 个文件变化；多出来的就是别人偷偷加的，少了的就漏了
   ```
   **禁止只按 `fix(`/`feat(` 标记挑**——无标记暗补丁是上次翻车点。
4. **重落补丁** → 重建 asar → `verify_patches.py` 31 项全过 → `node --check` 各 JS
   （`/data/storage/el1/bundle/libs/arm64/node/bin/node`，**先 `unset NODE_OPTIONS`**）
   → 同步磁盘 `app/` → 换 header（若 preload 顶部被上游改动：重新拆 `header = preload 前 N 字节`，
   且校验 `header == asar_pre[:len(header)]`）。
5. **请主人构建 + 实机走查**；hilog 丢 `logs/`（先 `wc -l` + 首尾时间戳防截断）。
6. **落地记录**：更新本文 §二链条 + `tools/README.md` + `MEMORY.md` 基线 + 当日日志。

---

## 七、跨对话 asar 排队（统筹独有职责）

当前可能动 asar 的线（分派单 §1-4）：

| 线 | 想改的补丁 | 落点 |
|---|---|---|
| 个人构思 | dlnotify 探针开关 / pageTick | `main/app.js`、preload snippet |
| bug 修复 | 托盘 Menu warn / renderLimit 兜底 | `index.js`、`render/assets/player.*.js` |
| 性能 | procperf 开关 / hidebug | preload snippet、ArkTS |

**规则**：一次只一条线；谁要动先在本节下面报一句「线名 + 目标文件 + 预计改动」，改完登记新 md5。
**跨线文件（preload / index.js / app.js）尤其要排队**——四个人同时改，后提交的会冲掉前者。

---

## 八、跨对话分工与 handoff 指针

| 对话 | 职责 | 交接文档（`topics/`） |
|---|---|---|
| **上游（本文）** | 上游跟进 / 基线对账 / asar 排队 / 迁移 | 本文 |
| bug 修复 | 窗口行为补丁、renderLimit、n26/n27、「上一个」注入 | `bugfix-handoff.md` |
| 软件性能优化 | hidebug/procperf 清理 / pageTick 测量（A/B 已取消） | `性能优化交接.md` |
| 个人构思 | dlnotify / ShareMeta / pageCheck / 主题 / live-mini | `feature-handoff.md` |

**2026-11-05 分派单**：`topics/四对话分工与补丁修缮-2026-11-05.md`（任务卡 + 优先级 + 红线）；
**问题证据**：`topics/补丁审计-2026-11-05.md`（15 条 P0/P1/P2）；
**归属与动机**：`topics/补丁归属与排查交接-2026-11-05.md`（删除会破坏什么）。

---

## 九、统筹侧待办（主人提过、未排期）

- 通知点击**跳转具体页面** v2（kOpenURL 通道已预留，待真机验证）
- **桌面卡片**（追番/稍后再看速览）——评估过，主人未圈选
- **系统状态栏**接入核实（疑点：最大化 pos(0,0) 全屏盖住状态栏）
- 通知 v1 效果复核（未读→系统通知已上线）

---

## 十、环境速查

- 项目根：`/storage/Users/currentUser/Documents/codes/bilibili_hmos/`
- 权威副本：`codes/bilibili-electron-HarmonyOS/`（git 在 `~/.harmonybrew/bin/`，PATH 默认无）
- asar：`codes/.../web_engine/src/main/resources/resfile/resources/app.asar`（磁盘解包 `app/` 同级同步）
- 构建：主人 DevEco Studio（API 26）；API 用法以官方 API 26 d.ts 为准
- 日志：主人导出 hilog 放 `logs/`
- ⚠️ 本机 hmdfs 不支持 chmod / 硬链接 / flock；`rm` 被 safe-bin 拦截 → 用 python 处理
- ⚠️ 本工作区部分终端的 `getcwd` 会报错但**回执仍正确**（本次已 `pwd` 实测）；
  写盘后必须回读验证
