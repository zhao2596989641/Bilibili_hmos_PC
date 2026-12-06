# 上游迁移报告 · v1.20.0-1 → v1.20.0-3

> **执行者**：dsh（主对话 / 上游跟进）
> **时间**：2026-11-27 20:0x
> **结果**：✅ 已追平并出包 —— 新基线 asar **`652ad7c7`**（77,792,892B / **50/50**），HAP **20:07 / 315,004,336B**，`verify_hap` 核验一致。
> **HAP 是本机自己构建的**（`devecocli build`，25 秒），这是本项目第一次不依赖 DevEco 手动出包。

---

## §0 一句话

上游从 v1.20.0-1 到 v1.20.0-3 虽然跨了两个版本、9 个 commit，但**落到 asar 里只改了 1 个文件：`index.js`（+2632 字节）**，内容是两处运行时修复：
**① 播放器白屏根因（`APP_HASH_CODE`）② 单窗模式下内容区尺寸恢复后的布局同步**。
其余 7838 个文件与我们手上的原包**逐字节相同**。

---

## §1 上游到底改了什么

### 1.1 全量比对结果（不是看 commit，是看产物）

下载 `bilibili-asar-v1.20.0-3.tar.gz`（62,746,743B，与 GitHub API 声明的大小一致）→ asar md5 **`e9681e7b`** / 77,645,245B。

对 **7839 个文件逐个 sha256** 比对 v1.20.0-1 原包：

```
文件数 A=7839 B=7839  仅A有=0  仅B有=0  内容变化=1
  Δ index.js  3,135,669 -> 3,138,301  (+2,632)
```

**只有 `index.js` 变了。** 渲染层资产（`index.<hash>.js` / `player.<hash>.js` / CSS）**hash 与内容都没变**——说明 B 站官方前端仍是 1.20.0.5175，上游只动了注入层。

### 1.2 改动一：`global.APP_HASH_CODE` —— 播放器白屏的根因（`5dbaed5d`，11-04，随 v1.20.0-2 发布）

**源码**：`src/inject/common/electron-tool.ts` + `src/globals.d.ts`

```ts
import { randomBytes } from "crypto";
export const initializeGlobalData = () => {
  global.isFiredByEntry = true;
  // 官方 main/app.js 用它给本地服务的请求签名（如 /player/core.js?token=）。
  // 未设置时 token=undefined，本地服务校验失败返回 400，下发的实验播放器无法加载，播放器黑屏。
  global.APP_HASH_CODE = randomBytes(16).toString("hex");
  ...
```

**为什么这一行能治白屏**：客户端 `main/app.js` 用这个全局值给**本地服务**的请求签名，至少三处：

| 请求 | 用途 |
|---|---|
| `/player/core.js?id=<exp.id>&token=<APP_HASH_CODE>` | 播放器内核（实验播放器） |
| `/local-img?imgPath=…&token=…` | 本地图片 |
| `/local-video?vpath=…&token=…` | 本地视频 |

没赋值时 `token=undefined` → 本地服务返回 `400 invalid call` → `core.js` 加载失败 → **播放窗白屏**。

**我们这边的历史**（都有日志实证）：
- 11-06 17:16 日志抓到过：`res=SCRIPT:http://localhost:22331/player/core.js?id=17&token=undefined`
- 当时（11-06）的解法是 `fix(player-core-url)`：拦掉坏 URL、固定返回内置 `./assets/lib/core.js`（日志里 `player-info: use bundled core.js (skip broken local url)` 就是它）
- bug 轮（11-27）已撤掉这个绕行并 backport 了上游实现
- **本轮迁移：改由上游实现承担，我们的 backport 已删除**（符合「上游优先」，代码更干净）

### 1.3 改动二：单窗模式下「内容区尺寸恢复后同步布局」（`83d8012a`，11-07，随 v1.20.0-3 发布）

**源码**：同一个 `electron-tool.ts` 的 `replaceBrowserWindow()`

```ts
const instance = new OriginalBrowserWindow(options);
// Wayland 的 restore 可能早于内容区恢复，后续布局又不触发窗口 resize。
// 跟随实际内容区变化，复用官方布局；旧版 Electron 没有 contentView。
const contentView = instance.contentView;
if (contentView) {
  const relayout = () => {
    if (instance.isDestroyed() || instance.isMinimized()) return;
    const biliApp = global.biliApp;
    const config = biliApp?.configService;
    if (config?.mainWindow !== instance || !config.isSingleWindowMode) return;
    const host = biliApp.windowService?.winHostService;
    host?.layoutShownSurface?.();
    host?.layoutPlayerFloat?.();
  };
  contentView.on("bounds-changed", relayout);
  instance.once("closed", () => contentView.off("bounds-changed", relayout));
}
```

**它在解决什么**：窗口恢复（restore）时内容区尺寸可能先变、布局后跟；后面又不触发窗口 resize，于是内容按旧尺寸排布。现在改成**跟着内容区实际变化重排**，且只在「主窗 + 单窗模式」时生效。

**对鸿蒙的映射**：最小化→恢复、最大化→还原、从后台切回时，主窗内容可能错位/留边；这条会兜住。

⚠️ **和我们 `fix(boot-smooth v1)` 有交集**：那个补丁在启动 15 秒内丢弃主窗的 `setBounds`。上游这段走的是 `contentView` 的 `bounds-changed`（不是 setBounds），理论上不冲突，但**冷启动的观感必须实机回归**（见 §4-3）。

### 1.4 其余 7 个 commit 文件：不进 asar（不用管）

| commit | 文件 | 说明 |
|---|---|---|
| `3c1e4988` | `src/globals.d.ts` | 纯类型声明（把 `biliApp` 布局类型挪到 global） |
| `8c31d99b` / `82d1a829` / `ca066a5a` / `27c49c54` | `tests/e2e/*`、`vitest.e2e.config.ts`、`.github/workflows/release.yml` | e2e 与 CI 修复 |
| `ddda1ff6` / `dbb88413` | `CHANGELOG.MD` | 发版文档 |
| — | `package.json` / `pnpm-lock.yaml` / `res/deepin/debian/control` | devDeps 加 `playwright-core`/`vitest`；**注意上游把版本写成 `1.20.0-2`（-3 忘了改）**，asar 自报版本因此是 -2，与我们的 `1.20.0.2101` 无关 |

---

## §2 我们这边做了什么

### 2.1 迁移方式：三方合并（不是"整包替换"，也不是"按标记挑补丁"）

```
A = 上游 v1.20.0-1 原版 index.js
B = 我们当前的 index.js（A + 9 处补丁）
C = 上游 v1.20.0-3 原版 index.js
→ D = C + 我们的补丁（A→B 的差异按上下文锚点搬到 C 上）
```

因为文件是**超长单行压缩 JS**（`main/app.js` 806KB 零换行），普通按行 diff 会整文件一个 hunk。做法是把它切成「伪行」（在 `; { } >` 处断，无损，可原样拼回），再做差异 + 上下文定位。

**先做自检**：把 C 换成 A（模拟"上游没改"），7 个文件的合并结果必须与当前文件**逐字节相同** → 7/7 通过。这证明合并没有引入任何意外改写。

### 2.2 六个文件直接沿用

上游对这 6 个文件**一个字节都没改**，所以我们的补丁版本直接可用：
`main/app.js`、`main/assets/bili-preload.js`、`render/index.html`、`render/assets/index.566f641f.js`、`render/assets/player.91b34bf1.js`、`render/assets/player.fe08700c.css`。

### 2.3 index.js：3 段自动合入 + 1 段 MISS

index.js 有 8 个差异段，合并成 4 个 hunk：3 个自动应用成功，1 个未命中。
未命中的正是 **`APP_HASH_CODE` 区域**——因为上游自己也加了同样的代码，上下文变了。**这是预期行为**（我们本来就要让位给上游）。

### 2.4 ⚠️ 踩到一个静默丢失（已修，必须记下来）

MISS 的那个 hunk 里**同时装着两个补丁**：`APP_HASH_CODE` backport 和 **`appclone 端口文件`（`_initBridgePortFile`）**。
hunk 整体 MISS → 后者**定义被丢弃，但调用点还在**（调用点所在的另一段 hunk 应用成功了）。
后果会是启动时 `ReferenceError: _initBridgePortFile is not defined` → **应用起不来**。

`node --check` 抓不到（语法合法），只有核对"标记出现次数"才发现（ours=2 → merged=0）。
已按原文补回定义（1540 字节），复查：定义+调用各 1 处，`--bili-bridge-port-file=` 2 处，`node --check` 通过。

> **教训**：三方合并后不能只看"有没有 MISS"，必须**逐项核对每个补丁标记的出现次数**（这也是项目纪律里"迁移必须做完整 diff"的由来）。

### 2.5 完整差异审计（最终 index.js vs 上游新原版）

最终与上游新原版只有 **7 处**差异，逐条对得上我们的补丁：

| # | 差异 | 对应补丁 |
|---|---|---|
| 1 | 插入 `_initBridgePortFile` 定义（1540B） | `fix(appclone-portfile v1)` |
| 2 | 插入托盘告警块（1568B，含 `_wn`） | `fix(tray-warn v1/v2)` |
| 3 | 托盘菜单过滤「退出应用」+ 失效检测 | `tray 过滤「退出应用」` |
| 4 | 插入 `_qbc` 关窗钩子（2146B） | `quit-by-close 钩子` |
| 5 | `app/getTheme` 处理器加第二参数 `(r,k)` | `getTheme` |
| 6 | getTheme 实现改读 `nativeTheme`（1320B） | `getTheme 读系统深色` |
| 7 | 启动 IIFE 增加 `_initBridgePortFile(),` 调用 | `fix(appclone-portfile v1)` |

`APP_HASH_CODE` 只剩上游那一份（`global.APP_HASH_CODE=crypto.randomBytes(16).toString("hex")`），我们的 backport 已消失。✅

### 2.6 自检工具同步更新

`tools/verify_patches.py` 里 `APP_HASH_CODE 上游根因修复` 这条断言，原来认死我们的 backport 字符串（`global.APP_HASH_CODE=require("crypto").randomBytes(16)`），迁移后必然红。
改为**语义判据**：存在 `global.APP_HASH_CODE = …randomBytes(16)` 赋值即通过（不论 `require("crypto")` 还是 `crypto.` 解构导入）。
**断言总数仍 50 项**，没有为了让它绿而删检查项。

---

## §3 验证记录（本机可复现）

| 项 | 命令 | 结果 |
|---|---|---|
| 补丁自检 | `verify_patches.py --expect-md5 652ad7c7` | ✅ **50/50** |
| 与上游原包比对 | `verify_patches.py --asar <新> --base <上游 v1.20.0-3 原包>` | ✅ 仅 7 文件不同，全在白名单 |
| 语法 | `node --check index.js` | ✅ 通过 |
| 磁盘副本 | 7 文件与 asar 逐字节比对 | ✅ 6 个 SAME、`index.js` 已 SYNC |
| 构建源 `.bak` 残留 | `find … -name '*.bak*'` | ✅ 0 |
| HAP 构建 | `node <devecocli>/cli.js build --product default --build-mode debug` | ✅ `BUILD SUCCESSFUL in 25s` |
| HAP 身份 | `verify_hap.py --expect-md5 652ad7c7` | ✅ HAP 内 asar = 构建源 = 期望值 |

产物：`codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap`（**20:07 / 315,004,336B**）

---

## §4 主人要测什么（按优先级，附判据）

> 全程建议开着日志。装完先跑一次：`python3 tools/verify_hap.py --expect-md5 652ad7c7`，确认装的是这版。
> 出问题就 `sh tools/gather-logs.sh` 抓全量日志回传。

### 4.1 ⭐ 播放器白屏（最高优先，这次迁移的主要收益）

| 步骤 | 期望 |
|---|---|
| 首页点任意视频 → 进播放窗 | **正常起播，不白屏**；进度条/弹幕正常 |
| 连续切 3 个视频 | 每次都能正常加载 |
| 关播放窗 → 再点一个视频 | 再开正常（不残留白页） |

**日志判据**（这是这条修复的"指纹"）：
- ✅ 应看到 `localServer` 请求里 `token=` 后面是 **32 位十六进制**（如 `token=3f9c…`）
- ❌ 不应再出现 `token=undefined`
- ❌ 不应再出现 `player-info: use bundled core.js (skip broken local url)`（这是我们**旧绕行**的日志，已撤；若还出现说明装的是旧包）

### 4.2 ⭐ 窗口恢复后的布局（上游新功能，重点看会不会错位）

| 场景 | 期望 |
|---|---|
| 主窗**最小化 → 恢复** | 内容铺满，不出现"只画了左上角一块"、不偏移、不留黑边 |
| 主窗**最大化 → 还原** | 内容跟随新尺寸重排，不残留最大化时的排版 |
| 主窗切到后台 → 切回 | 同上 |
| 打开/关闭播放窗后再操作主窗 | 主窗内容位置正确 |
| 单窗模式下切页面（首页/动态/历史） | 每次切换内容区对齐 |

> 如果这里出问题，优先怀疑上游新功能（`contentView bounds-changed` 重排）与我们的窗口补丁交互——回滚对比就能定位。

### 4.3 ⭐ 冷启动（看上游新功能与 `boot-smooth` 有没有打架）

| 步骤 | 期望 |
|---|---|
| 冷启动 | 不出现"主窗尺寸连跳三次"的割裂感；不出现白色小窗 |
| 冷启动后立刻点视频 | 播放窗正常打开、不是空白壳 |
| 冷启动 → 立刻最小化再恢复主窗 | 布局正常（这是 4.2 的"启动期"版本，最容易踩） |

### 4.4 回归项（我们的补丁在新 index.js 上重落过，必须过一遍）

| # | 项 | 判据 |
|---|---|---|
| 1 | **上一集/下一集** | 多P视频播到第 2P 以后，系统播控中心点「上一个/下一个」能切；日志 `via=keyinj` |
| 2 | **托盘菜单** | 右键托盘：首页/动态/历史记录/稍后再看/个人主页/设置/官网 + 播放类三项；点「首页」等能跳页 |
| 3 | **托盘图标** | 不应再刷 `JsStatusbarManager: The size of the pixelmap exceeds the limit.`（B1 的修复） |
| 4 | **主题** | 深色/浅色/跟随系统切换正常、重启后记住；播放页上下压黑在 |
| 5 | **关窗** | 关播放窗不带走主窗；全屏下点关闭不挂死；关播放窗声音立即停 |
| 6 | **应用分身** | 两个分身同时开、各自登录态互不影响；下载时只有对应分身弹通知 |
| 7 | **下载通知** | 下载视频时系统通知栏有圆环进度 |
| 8 | **闹钟式检查** | 连续用 10 分钟，无闪退、无 ANR、托盘不消失 |

### 4.5 不用测的

- 上游的 CI / e2e / devDeps 改动（不进 asar）
- B 站前端本身（1.20.0.5175 没变，渲染层一个字节都没动）

---

## §5 回滚

```bash
# 回到迁移前（8c61fd69，50/50）
cp tools/backups/app.asar.bak-8c61fd69 \
   codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar
python3 tools/verify_patches.py --expect-md5 8c61fd69
# 然后重新构建
```

- 上一版 HAP（19:48 / 314,996,145B）我备份在 `/tmp/mig/hap-prev-8c61fd69.hap`（**/tmp 可能被清，别当唯一依赖**）；权威回滚点是 asar 备份。
- 迁移前的**上游原包**留档：`.workbuddy/tmp/asar_1203/app/app.asar`（`e9681e7b`）。
- 合并中间产物（最终 index.js / 旧新原版 / 自检脚本）在 `/tmp/mig/`，可复现整个合并过程。

---

## §6 后续建议

1. **上游节奏**：v1.20.0-3 是 11-20 发的，距今一周；按周查一次 API 即可。下次如果只是 CI/e2e 类改动，可以**只做只读比对**不动基线（就像这次：9 个 commit 里只有 1 个文件真进包）。
2. **本次遗留的 P2（bug 对话登记、未修）**：ShareMeta prefetch 失败退避、`live-mini` 3120×1961 硬编码兜底、`winRects` 清理、`boot-smooth` 15s 几何锁、托盘中文 label 依赖。
3. **如果 §4.2/4.3 出问题**：那是上游新功能与我们的窗口补丁交互，建议**先回滚 8c61fd69 确认旧包无此问题**，再决定是"给上游逻辑加开关"还是"改用我们的实现"。
4. **工具沉淀**：三方合并脚本目前是临时脚本（`/tmp/mig/merge3.py`）。如果以后每次迁移都要用，建议移进 `tools/`（下一步可以做，本轮没动）。

---

> **一句话总结**：上游这两个版本对我们来说就是「一行 `APP_HASH_CODE` + 一个布局监听」，但这一行正是困扰了两个月的播放器白屏根因；
> 现在基线干净地站在 v1.20.0-3 上，自己的补丁一个没丢，还顺手把本机构建链路打通了。