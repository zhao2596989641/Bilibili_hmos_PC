# 交接文档 · 哔哩哔哩鸿蒙版（bilibili_hmos）

> 🟥 **历史快照（截至 2026-11-27（基线 652ad7c7 / 50 项））**
> 本文件**不再是状态源**，其中的基线 md5 / verify 项数 / 文件大小**全部过期**。
> 当前状态 → [`../docs/STATUS.md`](../docs/STATUS.md)　经验与坑 → [`../docs/PLAYBOOK.md`](../docs/PLAYBOOK.md)
> 架构、根因分析、SOP **仍然有效**，可当一手证据使用。

> **2026-11-27 20:1x 再更新（最新）**：**已追平上游 v1.20.0-3**。当前基线 **`652ad7c7`**（77,792,892B，**50/50**）＝上游 v1.20.0-3 原包（`e9681e7b`）+ 7 文件补丁；HAP（20:07 / 315,004,336B）由 dsh 本机 `devecocli build` 自构建并 `verify_hap` 核验一致。**上游原包相对 v1.20.0-1 只有 `index.js` 变了（+2632B）**；我们 B2 的 `APP_HASH_CODE` backport 已按「上游优先」撤除，改由上游实现承担；`fix(player-core-url)` 绕行维持撤除。迁移细节与走查清单 → `REPORT-UPSTREAM-2026-11-27.md`。**§2 的 `005f9656` 只是 15:50 快照，读 §2 时以本条为准。**
>
> **2026-11-27 19:55 更新**：基线曾到 **`8c61fd69`**（第一轮 B1–B9 + 第二轮冷启动白色小窗修复，50/50；HAP 19:48 / 314,996,145B；含 `share-thumb-cleanup v1`）。一键日志：`sh tools/gather-logs.sh`（用户系统终端，v2 已加 `--level D` + 全量 hilog）。

> **接任者**：dsh
> **交接人**：Fairy（WorkBuddy「上游功能跟进 / 统筹」对话）
> **交接时间**：2026-11-27 15:50
> **核实基准**：本文所有数字都在 2026-11-27 15:44–15:50 **现场实测**，不是抄旧文档。
> **上游实时核查**：2026-11-27 15:48 查 GitHub API —— **上游已发到 v1.20.0-3（11-20），我们落后两个版本**（详见 §2.5）。

---

## §0 怎么用这份文档

| 你有多少时间 | 读哪几节 |
|---|---|
| 5 分钟 | §2 状态快照 + §13 第一天清单 |
| 30 分钟 | §1 架构 + §3 目录 + §5 补丁体系 + §10 纪律 |
| 准备动手 | 全文 + §11 对应任务的 SOP + §12.2 文档地图（分清哪些文档已过期） |

**一句话现状**：鸿蒙 PC 版 B 站客户端（Electron 移植）已可用 —— 播放/播控/碰一碰/主题/关窗/托盘/广告屏蔽等均落地；
当前 asar `005f9656`（46/46 自检全过），版本 `1.20.0.2101`，HAP 已构建且包内 asar 与构建源一致。
**唯一悬在头上的事**：上游已到 v1.20.0-3，需评估是否追平（好消息：差距很小，且含一个能替我们补丁的官方修复）。

---

## §1 项目是什么

### 1.1 三层架构

```
┌─ ArkTS 壳（自研，133 个 .ets）────────────────────────────┐
│  web_engine/ : 浏览器能力层（WebAbility / 各种 Adapter）    │
│  electron/   : 应用壳（EntryAbility / Index.ets / 托盘 / Dock）│
└───────────────────────┬──────────────────────────────────┘
                        │ 通过 libelectron.so（**实测 155.8MB** C++ 黑盒，不可改）
┌───────────────────────▼──────────────────────────────────┐
│  app.asar（B 站官方 Electron 前端 + 我们的补丁）            │
│    index.js（主入口）· main/（主进程）· render/（渲染层 Vue3）│
└──────────────────────────────────────────────────────────┘
```

- **改行为的三条路**：① 改 asar 里的 JS（补丁体系，见 §5）；② 改 ArkTS（原生能力）；③ 改 libelectron（**不行**，黑盒）。
- **preload 是隔离世界**：`contextIsolation` 生效，改页面 JS 对象（`HTMLVideoElement.prototype` 等）**无效**，
  只有 DOM 事件、`contextBridge`、`webFrame` 能跨世界。踩过两次（PiP 拦截全废）。

### 1.2 上游链

```
B 站官方 Windows 客户端前端（1.20.0.5175）
   └─ msojocs/bilibili-linux      活跃，我们跟它   ← 当前已追平 v1.20.0-1
        └─ 5-Super-Rookie-5/bilibili-electron-HarmonyOS   停更（唯一 commit 27dd60f）
             └─ codes/bilibili-electron-HarmonyOS         我们的工程（= 该 commit + 全部改动）
```

### 1.3 产物与目标设备

- 产物：HAP（当前 300.4MB，其中 libelectron.so **155.8MB** + asar **74.2MB**）
- 目标：**鸿蒙 PC**（主人机器 MateBook Pro S，3120×2080）；平板模式另有 `fix(pad-*)` 系列适配
- 版本号规则见 §10.1（**只有主人能下令改**）

---

## §2 当前状态快照（2026-11-27 实测）

### 2.1 硬指标

| 项 | 值 | 怎么验的 |
|---|---|---|
| **当前 asar** | **`005f9656`** / 77,784,867B / 7839 文件 / 11-11 12:21 | `md5sum` |
| 它等于什么 | `a9467c68` + **`feat(adblock v2)`** 首页广告卡片屏蔽 | MEMORY + adblock 文档 |
| preload | 162,877B = header **61,267B** + snippet **101,610B** | verify_patches 构建链 |
| **补丁自检** | **46/46 全过** | `python3 tools/verify_patches.py --expect-md5 005f9656` |
| **版本号** | `versionName=1.20.0.2101` / `versionCode=102002101` | `AppScope/app.json5`（唯一源） |
| HAP | `electron/build/default/outputs/default/electron-default-signed.hap`，314,969,805B，**11-11 12:23** | `ls` |
| HAP 内 asar | **与构建源一致（`005f9656`）** ✅ | `python3 tools/verify_hap.py` |
| 备份链 | `tools/backups/app.asar.bak-*` **83 份 / 5.5GB** | `ls` |
| 工程代码 | ArkTS 133 个 `.ets`；git 只有 1 个上游 commit，**全部改动未提交** | `git log/status` |

### 2.2 已验收（主人实机确认过，可以当"能用"）

| 功能 | 关键补丁/模块 | 证据 |
|---|---|---|
| 播放 + 播控（系统媒体卡片） | preload 媒体桥 + `MediaSessionAdapter` | 媒体桥 9000+ 次交互零错误（11-05 日志） |
| 「上一集/下一集」注入 | `window/sendKey` + `sendInputEvent` | 链路已核；**实机 `keyinj` 仍未见**（见 §8 待验） |
| 碰一碰 / 隔空传送 | `feat(share-card)` + `ShareMetaService` | v5 实测通过（10-15） |
| 主题三态 + 持久化 + 三键颜色 | `theme-*` 系列 4 个补丁 | 主人在用 |
| 关窗（非主窗不带走主窗）+ 全屏关窗 | `fix(close-owner)` + 1200ms 看门狗 | 11-06 实测通过 |
| 托盘 12 项菜单 + 导航 | `feat(tray-menu2)` + `feat(tray-nav)` | 主人在用 |
| 下载圆环通知 | `fix(dlnotify-v6)` | ✅ 11-06 09:2x 验收（41 条 notify，pct 0→60 递进） |
| 广告卡片屏蔽 | `feat(adblock v2)` | ✅ 11-11 12:21 主人实机确认"后面元素自动补位" |
| 应用分身（多账号） | `feat(appclone)` | 已落盘，**待实机验**（见 §8） |
| 播放器白屏（关窗后） | `fix(player-core-url)` 固定内置内核 | 已治（但上游已修根因，见 §2.5） |

### 2.3 已落盘、**未经实机验证**（第一批要盯的）

- `fix(renderlimit v1)`：长列表定位兜底（跳到第 50 集列表是否自动定位）
- `perf(n26/n27-fix)`：`getWindowProperties()` 移进 16ms 节流（拖动是否仍顺滑）
- `fix(live-center v3.1)`：4px 死区 + 每窗最多 4 次（直播窗居中 + 5 秒内拖动不被抢回）
- `feat(appclone)`：分身端口分段 / userData 是否隔离（`probe=bridgeport`、`probe=paths`）
- `feat(quickbar)`：Dock 观看进度条
- `fix(video-loading-hide)`：灰白加载罩屏蔽（11-08 落盘）
- `fix(theme-race/theme-system/decor-theme)`：主题四 bug（11-05 23:10 落盘）

### 2.4 明确不做 / 搁置

| 项 | 状态 |
|---|---|
| HDR（AI-HDR） | ❌ **结案：无解**（10-17 全量删除，`HDR-结案报告-2026-10-17.md`） |
| 应用接续（PC 作源端） | ⏸ 暂放（平板端可用；PC 不被系统发现） |
| 系统级小窗 / 画中画 | ❌ 实测死路（PiP API 不 resolve；改原型无效——preload 隔离世界） |
| 通知点击跳转具体页 v2 / 桌面卡片 | 未排期 |
| 受控 A/B（120Hz vs 60Hz） | 取消（主人：华为新系统风扇已改善） |

### 2.5 ⚠️ 上游落后两代（**交接后第一优先议题**）

| 上游版本 | 发布日期 | 我们 |
|---|---|---|
| v1.20.0-1 | 11-01 | ✅ 当前基线（`005f9656` 基于它） |
| v1.20.0-2 | 11-05 | ❌ 未跟 |
| **v1.20.0-3** | **11-20** | ❌ 未跟（最新） |

**v1.20.0-1 → v1.20.0-3 共 9 个 commit / 9 个文件**，绝大部分是 CI 与 e2e，真正影响运行时的只有两条：

1. **`fix: 设置 global.APP_HASH_CODE，修复播放器黑屏 (core.js token=undefined)`**（11-04）
   —— **这正是我们 `fix(player-core-url v1)` 绕过的问题**！我们的补丁是"固定返回内置 `./assets/lib/core.js?v=BUILD_CODE`"；
   上游修的是根因（`APP_HASH_CODE` 为空 → `token=undefined` → `core.js` 加载失败 → 白屏）。
   → 迁移到 v1.20.0-3 后，**必须重新评估 `fix(player-core-url` 是否可以撤掉**（大概率可撤，撤掉更干净）。
2. `fix: sync single-window layout after restoring content bounds`（11-07）—— 窗口布局同步，可能与 `boot-smooth` 有交互，需回归。

其余：`src/inject/common/electron-tool.ts` +20、`src/globals.d.ts` +9、`package.json`、`pnpm-lock`、CI workflow、新增 e2e。
asar 包仍是 59.8MB（`bilibili-asar-v1.20.0-3.tar.gz`）。

**建议**：先按 §11.5 的 SOP 做一次**只读预演**（下载 + 解包 + `verify_patches --base` 对比），
确认 7 个补丁文件的锚点存活率，再决定何时迁移。**不要直接换包**。

---

## §3 目录地图与权威源

### 3.1 根目录六项

```
/storage/Users/currentUser/Documents/codes/bilibili_hmos/
├── codes/bilibili-electron-HarmonyOS/   ★ 唯一权威工程（构建的是它）
├── tools/                               ★ 工具链 + 备份链（83 份 asar 备份 / 5.5GB）
├── .workbuddy/
│   ├── memory/                          ★ 项目记忆（MEMORY.md + 17 份 topics + 每日日志 + _archive/_backup）
│   └── skills/                          鸿蒙开发 skill
├── share/                               跨线协作文件（7 份 .md，性能线与 bug 线的"信箱"）
├── logs/                                主人导出的 hilog（111 份 txt，最大 4.2MB）
└── resources/                           素材与外部参考（上游源码、安装包、图标、图片）
```

### 3.2 权威 / 历史 / 别碰

| 类别 | 位置 | 说明 |
|---|---|---|
| **权威** | `codes/bilibili-electron-HarmonyOS/` | 构建只认这里；`web_engine/.../resfile/resources/app.asar` 是补丁载体 |
| **权威（运行时）** | 同上 `.../resources/app/` 磁盘副本 | 必须与 asar 内一致（verify_patches 会查 preload） |
| 历史参考 | `resources/bilibili-linux/`（上游 1.19 源码）、`resources/bilibili_old/` | 只读，别改 |
| 历史参考 | `.workbuddy/tmp/` | 迁移中间态、参照 asar（`asar_120/app/app.asar` = 1.20 原包） |
| **别碰** | `electron/libs/arm64-v8a/libelectron.so` | **155.8MB** 黑盒，改不了 |
| **别碰** | 构建源目录里的任何 `.bak` | 会被整目录拷进 HAP（曾多带 72MB） |

### 3.3 🔴 git 致命提醒

```
git log  → 只有一个 commit：27dd60f "update Bilibili to the latest version 1.17.5.4682"（上游自带的）
git status → 几十个 M（全部是我们的改动，未提交）
```

**含义**：
- 我们的全部成果（ArkTS 修复 + asar 补丁 + 配置）**都不在 git 里**，只在工作区。
- **绝对不要** `git checkout .` / `git reset --hard` / `git clean -fd` —— 会一次性抹掉几个月的工作。
- `libelectron.so` / `app.asar` 显示 M 是 **LFS smudge 状态差异**，属正常（见 §9.4）。
- 若要备份：直接复制整个 `codes/bilibili-electron-HarmonyOS/`，别用 git。

---

## §4 构建、签名与安装

### 4.1 环境

| 项 | 值 |
|---|---|
| 构建工具 | DevEco Studio（主人手动构建）；命令行 hvigor 也可 |
| SDK | compileSdk / targetSdk **26.0.0**；compatibleSdk **6.0.0(20)** |
| 签名 | `build-profile.json5` → signingConfig `default`，证书在 `/storage/Users/currentUser/.ohos/config/default_bilibili-electron-HarmonyOS*`（自动签名已配好） |
| Node（校验 JS） | `~/.harmonybrew/bin/node` |
| git | `~/.harmonybrew/bin/git`（PATH 默认无） |

### 4.2 构建

```bash
# 关键：先清掉 WorkBuddy 的 node shim，否则 hvigor 批量删缓存会失败
unset NODE_OPTIONS
# 然后 DevEco Studio → Build Hap(s)；或命令行 hvigorw assembleHap
```

产物：`codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap`

### 4.3 构建后**必做**：核 HAP 里的 asar 是不是你以为的那版

```bash
python3 tools/verify_hap.py                     # 默认找 signed.hap
python3 tools/verify_hap.py <hap路径> --expect-md5 005f9656
```
> 为什么必须做：**已出现两次**「代码改了 / asar 重打了，但构建用的是旧包」，拿新日志分析旧行为，白查一轮。
> 返回 0 = 一致；1 = 不一致；2 = 文件/条目不存在。

### 4.4 安装与日志

```bash
hdc install -r <signed.hap>          # 覆盖安装
hdc hilog > /tmp/xxx.log             # 或让主人用系统「日志」App 导出后放 logs/
```

### 4.5 已知构建坑

1. **权限重复声明**（`module.json5` 里 requestPermissions 重复）→ 编译直接失败。
2. **ArkTS 严格模式**：`namespace` 不能当对象用、不允许动态属性、`any` 受限 —— 报错常常一次 6 条，逐条改。
3. **`.hvigor/` 缓存**：构建时自动刷新，**不要手改**；版本号也只改 `AppScope/app.json5`。
4. 构建源目录**不能放 `.bak`**（会进 HAP）。

---

## §5 asar 与补丁体系（最核心，务必读完）

### 5.1 asar 格式（自研工具的基础）

```
[ u32×4 pickle 头 ][ JSON header ][ 数据区 ]
                      ↑ 含每个文件的 offset/size/integrity
数据区起点 = 16 + json_len + ((4 - json_len % 4) % 4)     ← 千万别用 header 里的 v[1]（会偏 8 字节）
integrity = 整文件 SHA256 + 每 4MB 分块 SHA256
数据区无对齐、无间隙（7839 文件连续排列）
```

### 5.2 四个工具（都在 `tools/`，都有中文注释）

| 工具 | 用途 | 何时用 |
|---|---|---|
| **`verify_patches.py`** | **补丁锚点自检**：46 项断言 + preload 构建链 + md5 | **改 asar 前后必跑**；改完必须仍 46/46 |
| `patch_asar.py` | 单文件替换（自动备份 + 全量校验） | 写 asar 时 |
| `read_asar.py` | 只读（ls / cat / stat） | 看 asar 里到底有什么 |
| `verify_hap.py` | 校验 HAP 内 asar == 构建源 | **每次构建后、看日志前** |
| `png2tray.py` / `svg2traypng.py` | 托盘图标生成（PNG 规整 / SVG 光栅化） | 改托盘图标时（本机无 PIL/cairosvg/IMAGEMagick） |

`verify_patches.py` 的设计要点（别改坏）：
- **只读**，不写 asar；
- **不绑死混淆名**：render 资产 hash 每次发版都变，它从 `render/*.html` 的 `<script>/<link>` 反查真名；
- 支持 `--base <上游原始 asar>`：断言"只有 7 个文件不同"（迁移时最有用）；
- 缺一项就 **非零退出**（可直接进脚本）。

### 5.3 preload 双段构建链（最容易踩的地方）

```
bili-preload.js = tools/preload_header.bin  +  media-bridge-snippet.js
                  （61,267B，头部块）           （101,610B，媒体桥主体）
```

- 改**媒体桥/注入类**（广告屏蔽、主题、hide-pause、perf）→ 改 **snippet**；
- 改**顶部主题桥/hook** → 改 **header**；
- **两边都要同步回源文件**，否则下次重拼会冲掉（踩过两次）；
- 重拼后必须校验：`header == asar_pre[:len(header)]` 且 `header + snippet == preload`（verify_patches 会自动查这四条）。

**完整流程**（改 snippet 为例）：

```bash
cd codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources
# 1) 改 snippet
vim app/main/assets/media-bridge-snippet.js
# 2) 语法检查（先 unset NODE_OPTIONS）
(unset NODE_OPTIONS; node --check app/main/assets/media-bridge-snippet.js)
# 3) 重拼
python3 -c "
h=open('/storage/Users/currentUser/Documents/codes/bilibili_hmos/tools/preload_header.bin','rb').read()
s=open('app/main/assets/media-bridge-snippet.js','rb').read()
open('/tmp/new_preload.js','wb').write(h+s); print(len(h)+len(s))"
(unset NODE_OPTIONS; node --check /tmp/new_preload.js)
# 4) dry-run → 正式替换（自动备份到构建源目录，**记得移走**）
python3 ../../../../../../../tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/new_preload.js --dry-run
python3 ../../../../../../../tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/new_preload.js
# 5) 同步磁盘副本
cp /tmp/new_preload.js app/main/assets/bili-preload.js
# 6) 自检 + 记 md5
python3 /storage/.../tools/verify_patches.py
```

### 5.4 七个补丁文件（改 asar 只会碰这七个）

| # | 文件 | 内容 |
|---|---|---|
| 1 | `index.js` | 主入口：托盘过滤、quit-by-close、live-mini、`app/getTheme`、`window/sendKey`、`debug/openUrl` |
| 2 | `main/app.js` | 主进程：下载路径/包名/背景色/preload 挂载、dlnotify、托盘菜单、关窗看门狗、播放器内核 URL |
| 3 | `main/assets/bili-preload.js` | 注入层：媒体桥、主题、广告屏蔽、hide-pause、perf 采样、碰一碰 |
| 4 | `render/index.html` | splash 启动判色 |
| 5 | `render/assets/index.<hash>.js` | 主窗三键顺序 |
| 6 | `render/assets/player.<hash>.js` | 播放窗三键顺序 + renderLimit 懒渲染 |
| 7 | `render/assets/player.<hash>.css` | 播放页压黑（theme-fix / theme-fix2） |

> `main/.biliapp`（官方逻辑包，~3.6MB）**不要动**；`node_modules` 不要动。

### 5.5 备份链与纪律

- 备份统一放 `tools/backups/`，命名 `app.asar.bak-<原md5前8位>`；
- **构建源目录禁止出现 `.bak`**（`patch_asar.py` 会把自动备份写在那，改完必须移走）；
- 一次只让一条线改 asar；改前 `verify_patches`、改后 `verify_patches`（前后都必须 46/46，条目数随补丁增加）；
- 每次改完更新三处：`MEMORY.md §五`、`tools/README.md` 的 asar 链表、当日日志。

最近几版（完整链见 `tools/README.md`）：

```
... → e125e0b4（灰白加载罩屏蔽，11-08）
    → a9467c68（应用分身端口分段，11-09）
    → 43bff986（adblock v1，误判）→ 952e8870（v1.1 中间）→ 4318d71f（v1.1 有误杀）
    → 005f9656（adblock v2 定稿，11-11 12:21）★当前
```

---

## §6 补丁全清单（46 项断言，按文件分组）

> 这张表就是 `verify_patches.py` 的断言清单。**每一项都是一次真实 bug 的沉淀**，删任何一项前先读
> `topics/补丁归属与排查交接-2026-11-05.md`（写了"删除会破坏什么"）。

### 6.1 `index.js`（主入口，6 项）

| 断言 | 作用 | 删了会怎样 |
|---|---|---|
| `tray 过滤「退出应用」` | 托盘菜单去掉客户端自带"退出应用"，避免两个退出 | 托盘出现两个"退出" |
| `quit-by-close 钩子` | 主窗关闭按设置决定是否真退出 | 关窗行为不受控 |
| `live-mini IPC` | `bili/miniToggle` 缩窗备选通道 | 备选小窗失效（主路径不依赖） |
| **`getTheme 读系统深色`** | `app/getTheme` 支持 `PlayerWindowTheme`/`MainWindowTheme` | 深色下开屏白闪、播放页恒加 `bili_dark`（**注意：上游默认写死 `bili_light`**） |
| **`sendKey 播控按键注入`** | 播控「上一集/下一集」→ 真实按键（`isTrusted`） | 合集模式没有 prev 按钮 → 上一集失效 |
| `openUrl 诊断通道` | `debug/openUrl` 白名单新窗（chrome:// 诊断） | 解码诊断按钮静默失败 |

### 6.2 `main/app.js`（主进程，13 项）

| 断言 | 作用 |
|---|---|
| A1 `downloads` 优先 | 下载目录优先系统 Downloads（鸿蒙沙箱差异） |
| A2 `com.bilibili.ohos_electron` | 下载子目录包名 |
| A3 `getAllWindows().length===0` | window-all-closed 兜底（防误退） |
| A4 主窗 `backgroundColor` | resize 白闪（窗口层白底） |
| A5 preload 全量挂载（17/17） | 所有窗口都挂 bili-preload（少了就没有媒体桥） |
| `dlnotify-v2` | 下载进度直报主进程（`agent:false` 短连接，**别改 keep-alive**） |
| `player-emit 诊断` | 播放页就绪诊断日志 |
| **`player-core-url 固定内置内核`** | 治播放器白屏（**上游 v1.20.0-2 已修根因，迁移后可评估撤掉**） |
| 托盘静音音频层 | 托盘"静音/取消静音" |
| `close-owner 关窗看门狗` | 非主窗关闭：退全屏 → 补发事件 → 1200ms 看门狗 |
| `close-owner 去重句柄` | 防重复挂看门狗 |
| `close-watchdog 暂停兜底` | 看门狗接管前先暂停 video（防"窗关了声还在"） |
| `sysfp fork 错误兜底` / `metric 空值守卫` | 崩溃/空值防护 |

### 6.3 `preload`（注入层，18 项）

媒体桥主体 `S2 媒体桥`、`perf-v10 采样器`（默认关）、`断流 v11 哨兵`、`断流 v12 自愈`、
`share-card 碰一碰`、`pad-pause 平板暂停`、`hide-pause 关闭即暂停`、
`theme-persist` / `theme-race` / `theme-system` / `decor-theme`（主题四件）、
`小窗控件跟随三键`、`三键占位按官方尺寸`、`页面错误取证`、`quickbar goneSent`、`video-loading 灰罩屏蔽`，
以及 **`feat(adblock v2)` 广告屏蔽**（断言以 snippet 中存在为准）。

> 广告屏蔽判断要点（**踩过两次错**）：判据**只认 `.picture-ad-card`**，隐藏**母容器 `.app_home--video-item`**；
> 绝不能用 `stats--adicon` / `info--ad` 当"隐藏谁"的依据（v1.1 因此误杀正常视频卡并留空白）。
> 细节 → `topics/adblock-2026-11-10.md`。

### 6.4 `render`（渲染层，6 项）

| 断言 | 作用 |
|---|---|
| `S1 splash-v4` | 启动瞬间的深浅色判色（防白闪） |
| `winbtn 主窗/播放窗` | 三键顺序改「最大化｜最小化｜关闭」（鸿蒙布局） |
| `renderLimit 懒渲染` | 列表只渲染 25 条 + 滚动 +25 + 当前集兜底（`max(25,idx+5)`） |
| `theme-fix` / `theme-fix2` | 播放页上下留白压黑（官方没修） |

---

## §7 ArkTS 侧

### 7.1 规模与目录

- `web_engine/src/main/ets/`：`ability/`（4）、`adapter/`（46，含 MediaSessionAdapter / AppWindowAdapter / QuickBar* / ContinuationShareAdapter）、`components/`（5）、`utils/`（6，含 ShareMetaService）、`jsbindings/`
- `electron/src/main/ets/`：`entryability/`、`pages/`（Index.ets 等）、`process/`
- 共 133 个 `.ets`

### 7.2 已改的关键模块（都带 `fix(...)` 注释，可 grep 溯源）

| 文件 | 改了什么 |
|---|---|
| `ability/WebAbility.ets` | n8/n13/n17/n18/n21/n25 系列防护、`fix(s1)` 轮询上限、n26/n27 尺寸节流、close-scope |
| `adapter/AppWindowAdapter.ets` | `fix(boot-smooth)` 15s 几何锁、`fix(live-center v3/v3.1)` 死区+限次、`fix(center-up v4)`、`fix(pad-crash-*)`、`dropWindowCaches` |
| `adapter/SystemFloatingWindowAdapter.ets` | n27 浮动窗节流 |
| `adapter/MediaSessionAdapter.ets` | 媒体桥服务端（端口、长轮询、hidebug/PERF_SAMPLE、DL_PROBE） |
| `utils/ShareMetaService.ets` | 碰一碰元数据/缩略图（**在 utils/ 不是 adapter/**） |
| `adapter/ContinuationShareAdapter.ets` | 应用接续 / 分享投递 |
| `pages/Index.ets`（electron） | splash 层、400ms 交接定时器 |
| `adapter/QuickBarProgress.ets` / `adapter/QuickBarTasks.ets` | Dock 进度条 / 快捷任务（在 web_engine 侧，不在 electron/pages） |

### 7.3 编译与校验纪律

1. **API 用法以 API 26 官方文档/d.ts 为准**（`~/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/*.d.ts`），禁止凭记忆写。
2. 改完至少做：`tsc` 增量检查（预存在的 TS2307/TS2552 是既有噪音，看 **TS1xxx** 与新增错误）
   + 剥注释后括号平衡（`{`/`(`/`[`）。
3. 已知 SDK 陷阱：`getWindowStatus()` 同步返回；**没有 `setWindowRect`**，用 `moveWindowTo + resize`；
   避免 `arr.sort(回调)` / `TypedArray.slice` / `Map.forEach`。
4. **`libelectron.so` 不可改** —— 瓶颈在它（如零拷贝缺失）就记为"需上游配合"。

---

## §8 功能台账（逐项状态）

| # | 功能 | 状态 | 关键点 / 证据 | 文档 |
|---|---|---|---|---|
| 1 | 播放 + 播控 | ✅ | 媒体桥 5s/30s 节流；长轮询 25s | `bugfix-handoff.md` §2.1 |
| 2 | 「上一集/下一集」 | 🔶 链路完整、**未实测** | `keyinj` 全库 0 次；判定词 `exec&cmd=prev&via=keyinj` | `构建后验证清单` V1 |
| 3 | 碰一碰/隔空传送 | ✅ v5 | 主窗排除 + 非主窗自动注册 | `feature-handoff.md` |
| 4 | 下载圆环通知 | ✅ 11-06 验收 | `fix(dlnotify-v6)`：超时 6s 回收 | 同上 🅰 |
| 5 | 主题三态 + 持久化 | ✅ | `theme-*` 四补丁；三键颜色 | 同上 ⑤ |
| 6 | 窗口三键顺序 | ✅ | winbtn ×2 | — |
| 7 | 关闭播放窗不漏音 | ✅ | `hide-pause v2`（只认 `window/willClose`） | — |
| 8 | 全屏关窗 | ✅ | `close-owner` + 看门狗 | `bugfix-handoff.md` §十一 |
| 9 | 关窗不带走主窗 | ✅ | `close-scope`（仅主窗/末窗 onWebDestroy） | 同上 |
| 10 | 托盘 10 项 + 2 分隔线 + 导航 | ✅ | `feat(tray-menu2)`、`feat(tray-nav)`（2026-11-27 复核：现役模板是 10 项 + 2 个 separator，不是旧文档写的 12 项） | — |
| 11 | Dock 进度条 | 🔶 落盘待验 | `feat(quickbar)` + `fix(quickbar-reap)` | `feature-handoff.md` ⑦ |
| 12 | Dock 右键菜单 | ✅ | 用官方 `shortcuts_config.json`（上限 4 项） | 同上 ⑨ |
| 13 | 广告卡片屏蔽 | ✅ 11-11 验收 | 判据 `.picture-ad-card` → 藏母容器 | `adblock-2026-11-10.md` |
| 14 | 应用分身 | 🔶 落盘待验 | 端口 `23333+idx*10`；`bridge_port.txt` | MEMORY §五 + 11-09 日志 |
| 15 | 播放器白屏 | ✅ 已治（绕行） | `player-core-url` 固定内置内核 | 11-06 日志 17:30 |
| 16 | 灰白加载罩 | 🔶 落盘待验 | `video-loading-hide`（只隐藏视觉层） | 11-08 日志 |
| 17 | 断流自愈 | ✅ | v11 哨兵 + v12 自愈；`guardTick` 未触发即没断流 | `断流排查报告` |
| 18 | HDR | ❌ 结案删除 | 实测发灰无解 | `HDR-结案报告` |
| 19 | 应用接续 | ⏸ 暂放 | PC 作源端不被系统发现 | `feature-handoff.md` ④ |
| 20 | 平板适配 | ✅ | `fix(pad-crash-0..4)`、`fix(pad-pause)`、801 防护 | `平板模式闪退` / `平板交互适配` |

---

## §9 已知问题与风险

### 9.1 未解 / 待观察

1. **「上一个」从未实测**（最老的悬案）：链路完整，只缺一次多P视频实测。
2. **`renderLimit` 定位**：已加兜底，未实机验证长番剧第 50 集。
3. **应用分身是否真的隔离数据**：`probe=paths` 要对比两个分身的 `userData`；若相同 → Cookie 会打架
   （届时需 `app.setPath('userData', ...)` 加分身后缀，属 asar 改动）。
4. **分身托盘**：libelectron 的状态栏是单实例语义（`Multi-instance is not supported` 告警），可能出现两个托盘或只显示一个。
5. **`win-show-early` 启发式**：`firstNonMainSeen` 只豁免第一个非主窗，静态不可审计（窗口参数 key 已混淆）。

### 9.2 上游遗留（记录，不擅改）

| 项 | 说明 |
|---|---|
| UA 硬编码 `bilibili_pc/1.9.1` | **已逐字比对：上游原样**，不是我方补丁；不动 |
| 启动图全尺寸 PixelMap | `AppWindowAdapter` 按窗口尺寸建空 PixelMap（理论 ~24MB/次），上游原样 |
| `onDestroy` 250×10ms 轮询 | 上游设计 + 我方只加上限 |

### 9.3 性能结论（省得重查）

- **风扇主因 = 零拷贝缺失**：media-internals 显示 `GpuMemoryBuffers: Software only` → 每帧软件拷贝/上传；
  叠加 120Hz 面板合成。**属 libelectron 移植层，需上游配合，我们改不了**。
- 硬解**确实在用**（`MediaCodecVideoDecoder` + `kIsPlatformVideoDecoder=true`），"软解疑云"已证伪。
- 实测 CPU：动态页 ≈90-93%（`ive_libadapter2` 27-41% + Compositor + 子进程）、播放页 ≈90%。
  **1.19 时代就是这个量级**，非迁移回归。
- `pageTick` 每秒 hit-test **不是瓶颈**（JS 主线程 <0.2%），已决定不改。
- `procperf` / `hidebug` 两个采样器默认已关（`PERF_DIAG=false` / `PERF_SAMPLE_ENABLED=false`），代码保留可复测。

### 9.4 环境坑（本机特有，踩过多次）

| 坑 | 表现 | 对策 |
|---|---|---|
| **`getcwd` 报错** | 每条命令都有 `shell-init: error retrieving current directory` | 回执仍正确；写盘后必须回读验证 |
| **grep 或运算静默漏报** | `grep "a\|b"` 对确有匹配的文件返回空 | **一律拆成单关键词**，或用 Python `open+find` |
| **`SequenceMatcher` O(n²)** | 对 3MB 压缩文件比对 → 18 分钟跑满 CPU、RSS 504MB | 用"公共前缀 + 公共后缀"定位差异 |
| **77MB 全文回溯正则** | 卡 1 小时 13 分（回溯爆炸） | 用 `bytes.find()` 或先按 asar header 切段 |
| **hmdfs** | 不支持 chmod / 硬链接 / flock | 需要时用 python；`rm` 被 safe-bin 拦 |
| **NODE_OPTIONS** | 沙箱 node shim 污染 hvigor / 第三方 CLI | 构建、`node --check` 前一律 `unset NODE_OPTIONS` |
| **LFS** | `libelectron.so` / `app.asar` 在 zip 版里是 134B 指针 | 用 git clone 版；`git status` 的 M 属正常 |

---

## §10 工作纪律

### 10.1 主人明令（违反会被追责）

1. 🔴 **版本号只有主人能下令改**。唯一源 `AppScope/app.json5`，name/code 必须同步。
   规则：`1.20.0.2101` = 上游 major.minor.patch + 自编译段（大版本｜中版本｜小版本）。
   细则 → `topics/平板交互适配-2026-10-18.md` §四。
2. 🔴 **不画蛇添足**（2026-11-06 强调）：主人没报的问题可能根本不存在 → **没有证据不改**；
   只改被日志/代码证实的错误路径；正常路径（全屏、退出确认框、托盘、动画）一律不动；
   拿不准就保留原行为，改完要能说清"不修会坏在哪"。
3. 🔴 **先复现，再决定**：删任何"丑"补丁前，先复现它当年修的 bug。
4. 🔴 **一切 API 以官方文档 / d.ts 为准**，禁止凭记忆写。
5. 产物放 `codes/`；改文件先备份。

### 10.2 项目踩出来的（血泪，务必遵守）

1. **迁移必须做「上游原版 ↔ 当前构建源」完整 diff**，不能按 `fix(`/`feat(` 标记挑 —— 1.20 迁移因此漏了 5 处**无标记暗补丁**。
   → 有工具了：`verify_patches.py --base <上游原始 asar>`。
2. **preload 必须增量**：从 header+snippet 重建前，先确认 header 是现役 preload 的精确前缀。
3. **看日志先验身份**：第一行写清"该日志对应 HAP 里的 asar md5"（`verify_hap.py`），否则白查。
4. **构建源禁止 `.bak`**。
5. **注释即证据**：每处补丁带 `// fix(tag): 原因/现象`，tag 可 grep 溯源。

### 10.3 跨线协作协议（`share/`）

- `share/README.md` 是**跨线唯一状态源**（当前状态块每轮前后各改一次）；
- 与其他 AI/对话协作时，**用文件对话**：写明身份/时间/诉求，对方文末回复或另建留指针；
- **不并发改同一文件**；一次只一条线动 asar；
- 历史产物：`2026-11-06-关窗根因与交叉验证-给性能线.md`、`播放器白屏取证`、`全篇审查` 等 6 份，含大量一线证据，值得读。

---

## §11 常见任务 SOP

### 11.1 改媒体桥 / 注入逻辑（最常见）
见 §5.3 六步。**关键**：改 snippet → 重拼 → `node --check` → `patch_asar --dry-run` → 替换 → 同步磁盘 → `verify_patches`。

### 11.2 改 render 层 JS/CSS
- 只渲染层，**不涉及 preload 链**；改完 `node --check`（JS 是 ESM，需复制成 `.mjs` 再 check）。
- 改后 `verify_patches` 断言会查 `feat(winbtn-v1)` / `renderLimit` / `theme-fix`。
- ⚠️ 上游每次发版 hash 名都变，工具会自动反查；**不要硬编码文件名**。

### 11.3 改主进程（`main/app.js` / `index.js`）
- `main/app.js` 是 **~800KB 单行文件**：`node --check` 会把整行打出来，**只看末尾的错误摘要，别 grep**。
- 主进程改动影响面最大（窗口/托盘/下载），改完必须走完整回归（§2.3 + `构建后验证清单`）。

### 11.4 改 ArkTS
见 §7.3。改完不构建也能提交，但要在 handoff 里标"待构建验证"。

### 11.5 追上游（SOP）
```bash
# 1) 查（当前已落后两代：我们 1.20.0-1，最新 1.20.0-3）
curl -s "https://api.github.com/repos/msojocs/bilibili-linux/releases?per_page=5"
# 2) 看差了什么（release notes 恒空，用 compare）
curl -s "https://api.github.com/repos/msojocs/bilibili-linux/compare/v1.20.0-1...v1.20.0-3"
# 3) 下载纯 asar 包（59.8MB）
curl -L -o /tmp/up.tar.gz "https://github.com/msojocs/bilibili-linux/releases/download/v1.20.0-3/bilibili-asar-v1.20.0-3.tar.gz"
# 4) 解包 → 只读预演（不改任何东西）
python3 tools/verify_patches.py --asar /tmp/asar_1203/app/app.asar
python3 tools/verify_patches.py --asar <当前构建源> --base <旧上游原包>   # 应只有 7 个文件不同
# 5) 逐块重落 → 重建 → 46/46 → node --check → 同步磁盘 → 更新 header（如需）
# 6) 请主人构建 + verify_hap 核验 + 实机走查
```
**本次特有的注意**：v1.20.0-2 修了 `APP_HASH_CODE`（播放器黑屏根因），迁移后要评估**撤掉 `fix(player-core-url`**。

### 11.6 分析 hilog
1. `python3 tools/verify_hap.py` 确认日志对应的 asar；
2. `wc -l` + 首尾时间戳（**首尾 ≠ 会话起止，导出常截断**）；
3. **逐词 grep**（禁 `\|`）；关键字表见 `构建后验证清单` §4：`media bridge conn opened` / `status received` /
   `probe event:` / `live-center:` / `close-watchdog:` / `player-info:` / `perr` / `event=adblock`。
4. E/W 归因：`NETSTACK`（均匀少量属正常）、`PERF_SERVICE`（系统 XPERF 噪音）、`Ace`（FeatureManager 系统噪音，上万条也别慌）。

### 11.7 回滚
```bash
cp tools/backups/app.asar.bak-<md5前8位> <构建源>/app.asar   # asar 回滚
# ArkTS 回滚：tools/backups/*.ets.bak-<md5> 或 .workbuddy/tmp/
```

---

## §12 历史与文档地图

### 12.1 时间线（粗粒度）

| 阶段 | 时间 | 内容 |
|---|---|---|
| 立项 | 10-12 | 接手 27 文件修复 + 三轮审查（n1~n27） |
| 播控/开屏 | 10-13 | 播控转译链 v3→v3.9、开屏五层配色、性能 v10（keep-alive + 长轮询） |
| 断流/HDR | 10-16~17 | 断流 v11 哨兵 / v12 自愈；HDR 结案 |
| 平板 | 10-18 | 801 闪退、返回暂停、小窗 |
| 1.20 迁移 | 11-05 | v1.19.0-3 → v1.20.0-1（7 文件补丁重落、5 处补救、自检工具） |
| 关窗/白屏/托盘 | 11-06 | 关窗 v3、播放器白屏定案、托盘 12 项、Dock 进度条、三键 |
| 视觉 | 11-08 | 灰白加载罩屏蔽 |
| 分身/广告 | 11-09~11 | 应用分身、首页广告屏蔽 v2 |
| 静置 | 11-12 ~ 11-27 | 无活动（本文即其间产物） |

### 12.2 17 份 topics 文档状态（**先分清哪些过期**）

| 文档 | 状态 | 说明 |
|---|---|---|
| `upstream-handoff.md` | ⚠️ 基线过期（写 `3e16c9f9`） | 上游/SOP/锚点清单仍**有效**；基线以本文 §2 为准（我已同步） |
| `bugfix-handoff.md` | ⚠️ 基线过期（写 `90dc80a3`） | 32KB，关窗/白屏根因分析**极有价值**；§八/§九/§十/§十一必读 |
| `feature-handoff.md` | ⚠️ 基线过期（写 `a9467c68`） | 46KB，功能台账最全（含碰一碰四轮迭代、托盘逐条反馈） |
| `性能优化交接.md` | ✅ 结论有效 | 硬解/零拷贝/风扇断案；A/B 已取消 |
| `断流排查报告-2026-10-16.md` | ✅ 有效 | 28KB，v11/v12 的来龙去脉 |
| `平板模式闪退-2026-10-18.md` / `平板交互适配-2026-10-18.md` | ✅ 有效 | 801 根因、版本号规则（§四） |
| `HDR-结案报告-2026-10-17.md` | ✅ 有效 | 无解，别再试 |
| `播放窗白屏-交接-2026-11-06.md` | ⚠️ 部分过期 | 白屏最终定案是"exp URL 拼错"，见 11-06 日志 17:30 |
| `adblock-2026-11-10.md` | ✅ **唯一真相源** | 广告屏蔽；含两版错误教训 |
| `补丁审计-2026-11-05.md` | ✅ 有效 | 15 条 P0/P1/P2 全盘审计 |
| `补丁归属与排查交接-2026-11-05.md` | ✅ 有效 | **删补丁前必读**（删除会破坏什么） |
| `四对话分工与补丁修缮-2026-11-05.md` | 🔶 历史 | 四对话分工已不适用（现在只有 dsh），任务卡可作参考 |
| `构建后验证清单-2026-11-05.md` | ✅ 有效 | 构建后照它走 |
| `bilibili-hmos-交接文档.md` | ✅ 架构有效 | 27 文件修复清单、LFS 陷阱 |
| `图片协作约定.md` | ✅ | 截图走本地路径，别粘贴（会撑爆上下文） |
| `记忆规范.md` | ✅ | 写记忆/日志前读 |

### 12.3 记忆系统（`.workbuddy/memory/`）

- `MEMORY.md`：项目长期记忆（上限 3000 字符），**新对话自动注入** → 必须精炼；
- `YYYY-MM-DD.md`：每日日志（上限 8000 字符/天，只追加）；
- `topics/`：专项文档（无上限，越细越好）；
- `_archive/`：超期日志归档；`_backup/`：记忆备份。
- 规则全文 → `topics/记忆规范.md`。

---

## §13 dsh 的第一天（按顺序做）

1. **确认基线没被人动过**
   ```bash
   md5sum codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar
   # 期望 005f96568c1d50057aa55ee558ea8142
   python3 tools/verify_patches.py --expect-md5 005f9656      # 期望 46/46
   python3 tools/verify_hap.py                                 # 期望 ✅ 一致
   ```
2. **读三份**：本文 §2/§5/§10；`topics/构建后验证清单-2026-11-05.md`；`topics/adblock-2026-11-10.md`（最近一次改动）。
3. **跑一次只读确认环境**：`node --check` 任取一个 JS；`python3 tools/read_asar.py <asar> ls render/assets | head`。
4. **决定第一件事**：建议按下面优先级（找主人确认，别自己拍）：
   - **P0 上游差距**：v1.20.0-2/-3 只差 9 个 commit、含"播放器黑屏根因修复"，**先做只读预演**再决定；
   - **P1 未验证项**：§2.3 七项（尤其应用分身、renderLimit、live-center v3.1）；
   - **P2 「上一个」实测**：最老悬案，一次多P视频就能结案。
5. **任何改动前**：备份 → 自检 → 改 → 自检 → 同步磁盘 → 更新三处文档（MEMORY §五 / tools/README 链表 / 当日日志）。

---

## 附录 A 常用命令速查

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH

# 自检
python3 tools/verify_patches.py --expect-md5 005f9656
python3 tools/verify_hap.py

# 只读看 asar
python3 tools/read_asar.py <asar> ls render/assets
python3 tools/read_asar.py <asar> cat render/index.html /tmp/out.html

# 语法
(unset NODE_OPTIONS; ~/.harmonybrew/bin/node --check <file>)

# 备份链
ls -lat tools/backups/app.asar.bak-* | head
```

## 附录 B md5 速查（近 8 版）

| md5 | 说明 |
|---|---|
| **`005f9656`** | **当前**：adblock v2（11-11 12:21），77,784,867B |
| `4318d71f` | adblock v1.1 完成态（有误杀） |
| `952e8870` | adblock v1.1 中间 |
| `43bff986` | adblock v1（判据错，不生效） |
| `a9467c68` | 应用分身端口分段（11-09） |
| `e125e0b4` | 灰白加载罩屏蔽（11-08） |
| `ea045f19` | 小窗两键间距（11-06 22:12） |
| `90dc80a3` | 三键占位 + 进度条复活（11-06 22:05） |

## 附录 C 未验证清单（构建后按此验收）

> **已验收、不必再验**：广告屏蔽 v2（主人 11-11 12:21 实机确认"后面元素自动补位"）、
> 关窗 v3、白屏、抢前台、三键同步与还原（`share/README.md` R1.8 之前记录）。

| # | 项 | 判定 |
|---|---|---|
| 1 | 「上一个」按键注入 | 日志 `exec&cmd=prev&via=keyinj` 出现且切集成功 |
| 2 | renderLimit 长列表 | 长番剧跳到第 50 集，列表自动定位到当前集 |
| 3 | n26/n27 拖动节流 | 拖动/缩放不卡，无闪烁 |
| 4 | live-center v3.1 | 直播窗居中；5 秒内拖动不被抢回；`live-center-skip` 不泛滥 |
| 5 | 应用分身 | 分身出现在候选列表；`probe=bridgeport` 各走各端口；`probe=paths` userData 不同 |
| 6 | 灰白加载罩 | 切 P / 起播不再整片灰白；底层黑色 loading 正常 |
| 7 | Dock 进度条 | 播放时有进度；关窗 ~14s 内消失 |
| 8 | 主题四 bug | 切主题不闪回、`SystemTheme` 跟随系统、三键颜色随主题 |

**共通前提**：构建后先跑 `verify_hap.py` 确认包内 asar 是 `005f9656`，否则结论无效。

---

> **最后的交代**：这个项目的技术债不在代码，而在**信息**——四条线并行两个月，文档基线互相打架过三次。
> 我这一轮把所有能核的数字都现场重核了一遍（§2），并把过期处标了出来（§12.2）。
> 你接手后**唯一的铁律**：**任何数字先自己量一遍，再相信文档**。
>
> —— Fairy，2026-11-27
