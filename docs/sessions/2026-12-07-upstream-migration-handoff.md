# 交接 · 上游 v1.21.0-2 迁移方案（给 bug 对话）

> **发起**：上游跟进对话 · 2026-12-07
> **接收**：bug 修复对话
> **状态**：⚠️ **只探查，未写任何代码**。方案确认后再动手。
> **主人指令**：「如果不是鸿蒙的硬限制，能跟就跟」
> **前置报告**：[2026-12-06-upstream-migration-assessment.md](2026-12-06-upstream-migration-assessment.md)（数据采集部分）

---

## §0 一句话

**建议跟，且值得跟。** 7 个补丁全部可以重挂，没有发现真正的鸿蒙硬限制。
但 `main/app.js` 的 `getCommonWebPreference` 语义被上游改了，**这是唯一需要两个人配合确认的点**。

---

## §1 先对齐认知：这次要跟什么

### 1.1 版本差

```
我们：v1.20.0-3 + 全部补丁（asar 89a43971 / 65项自检）
        ↓ 跨一个大版本
上游：v1.21.0-2（前端 1.21.0.5282 / asar 78,392,599B / 7,848 文件）
```

| 项 | 我们 | 上游 v1.21.0-2 |
|---|---|---|
| asar | 77,811,559B（含补丁） | 78,392,599B（原包） |
| 文件数 | 7,839 | **7,848** |
| 前端 | 1.20.0.5175 | **1.21.0.5282** |

### 1.2 上游这 5 个 commit 到底改了什么

| commit | 内容 | 实质 |
|---|---|---|
| `6e82dc0d` | update to 1.21.0.5252 | 前端升级 |
| `cde17105` | fix: e2e | 测试，不进包 |
| `9cf910de` | update to 1.21.0.5258 | 前端升级 |
| `051d2ec0` | 移除 icursor-tool | 工具，不进包 |
| **`61aa4fab`** | **update to 1.21.0.5282** | 前端再修 |

**⇒ 没有任何一条是针对我们移植层的修复。全部是 B 站前端自己的滚动升级。**
这意味着：**跟上游的收益 = 前端新功能 + bug 修复，代价 = 7 个补丁重落。**

---

## §2 上游新增了什么（跟了能拿到什么）

### 2.1 两个新功能

| 功能 | 文件 | 判断 |
|---|---|---|
| **UP主旅行足迹地图** | `render/travel-trace-map.html`（997B）+ `main/assets/travel-trace-guest.js`（15KB，加密）+ `render/assets/travel-trace-map.dbf69174.js` | ✅ **大概率可用**：HTML 里只有 2 个 `<script>`，**无 canvas / webgl / worker / iframe 依赖**，是普通 Web Component（`::part(map-layer)`），不碰原生能力 |
| **页面缩放提示** | `PageScaleTip.*.js/css`（7.3KB） | ✅ **确定可用**：纯 Vue 组件 + SVG 图标，零原生依赖 |

### 2.2 其他变化

- `render/assets/` 从 350 → 353 个文件（hash 全洗牌）；
- `node_modules` 若干依赖升级（`object-inspect`、`semver`、`graceful-fs`）；
- `.appkey` 完全变了：`7fa01880…` → `f0a6c709e12b3064c5ab08b6a479ae6b.094b12fa484f206364`；
- `main/.biliapp` +318,178B（加密应用数据）。

---

## §3 🔴 逐补丁可行性判断（核心）

### 3.1 总表

| # | 补丁文件 | 上游改动 | 重挂难度 | 结论 |
|---|---|---|---|---|
| 1 | `index.js` | -5,975B | 🟢 低 | 可重挂，锚点全存活 |
| 2 | `main/app.js` | **+78,181B** | 🔴 **高** | **需改写法**（`getCommonWebPreference`） |
| 3 | `main/assets/bili-preload.js` | -2,047B | 🟡 中 | 可重挂，插入点存活 |
| 4 | `render/index.html` | +65B | 🟢 低 | 只需换 hash 名 |
| 5 | `render/assets/index.<hash>.js` | hash 变 | 🟢 低 | 可重挂 |
| 6 | `render/assets/player.<hash>.js` | hash 变 | 🟡 中 | 可重挂，`ico_max_exit` 消失需处理 |
| 7 | `render/assets/player.<hash>.css` | hash 变 | 🟢 低 | 只需换 hash 名 |

### 3.2 逐个说明

#### ① `index.js`（-5,975B）—— 🟢 低

上游锚点全部存活：

| API | 旧 | 新 |
|---|---|---|
| `ipcMain` | 7 | 7 ✅ |
| `shell.openExternal` | 1 | 1 ✅ |
| `loadURL` | 3 | 3 ✅ |
| `webContents.send` | 7 | 7 ✅ |
| `app/getTheme` | 1 | 1 ✅ |

我们在这个文件里的补丁：托盘过滤「退出应用」、`quit-by-close` 钩子、`live-mini` IPC、
`app/getTheme`、`window/sendKey`、`debug/openUrl`、`appclone` 端口文件、`tray-warn`。

> ⚠️ 注意：`退出应用`、`Tray`、`Menu`、`before-quit` 这些词在**新旧原包里都是 0 次**
> ——说明它们不是上游明文，而是混淆后的字符串表引用。**重挂时必须按上游实际的代码结构找锚点，
> 不能按字符串搜。**

#### ② `main/app.js`（+78,181B）—— 🔴 **高，唯一需要改写法的地方**

**上游把 `getCommonWebPreference` 改成了带参函数**：

```js
c3(this, "getCommonWebPreference", (U = ![]) => {
  ...
  "preload": join(__dirname, "assets/" + (U ? "bili-preload.js" : 混淆名)),
  ...
})
```

| 项 | v1.20.0-3 | v1.21.0-2 |
|---|---|---|
| 函数定义 | 无参数 | **`(U = ![])`** |
| 调用点 | 17 处 | **14 处** |
| 无参调用 | 9 处 | **6 处** |
| 带 `!![]` | 8 处 | 8 处 |

**我们的 A5 补丁原本是**：把无参调用全部改为 `(!![])`，共 17 处。
**新版本要改成 14 处（其中 6 处无参需要补）。**

> 🔴 **这是需要你（bug 线）确认的第一件事**：
> 上游这个改动暗示「某些窗口**本来就应该**用另一个 preload」（`U` 为假时走混淆名）。
> 如果无脑把 6 处全部补成 `!![]`，**有没有可能让某个窗口用错 preload**？
>
> 请核对这 6 处无参调用的**上下文**（分别属于哪个窗口），再决定：
> - 方案 A：全部补 `!![]`（保持旧行为）
> - 方案 B：按窗口区分，只给需要媒体桥的窗口补

其他锚点全部存活：

| 锚点 | 旧 | 新 |
|---|---|---|
| `defaultDownloadPath` | 1 | 1 ✅ |
| `window-all-closed` | 1 | 1 ✅ |
| `getAllWindows` | 6 | 6 ✅ |
| `getIsQuitByCloseMain` | 5 | 5 ✅ |
| `window/setFullScreen` | 1 | 1 ✅ |
| `download/progressChange` | 1 | 1 ✅ |
| `isPackaged` | 3 | 3 ✅ |
| `BrowserWindow` | 30 | 28 ✅ |
| `session` | 32 | 36 ✅ |
| `globalShortcut` | 6 | 7 ✅ |
| `Tray` | 34 | 31 ✅ |
| `Menu` | 68 | 56 ✅ |

#### ③ `bili-preload.js`（-2,047B）—— 🟡 中

**这是最容易搞错的地方，先说清楚结构**：

```
我们的 preload (180,126B) = header(61,267B) + snippet(118,859B)

其中 header(61,267B) 并不是"上游 preload 的前 N 字节"！
真实结构：
  [上游 preload 前 245B]
  [我们插入的主题/HDR 补丁段 ~24KB]   ← feat(theme) 那套
  [上游 preload 的剩余部分]
```

实测数据：

| 项 | 值 |
|---|---|
| 新上游 preload 总大小 | 35,121B |
| 我们 header 大小 | **61,267B**（比新 upstream 整个 preload 还大 26KB） |
| 新 preload 与 header 的公共前缀 | **245B** |
| 新 preload 与旧 preload 的公共后缀 | **726B** |

**✅ 好消息 1**：245B 那个插入点**在新包里一字不差地还在**——
新旧 preload 在 245B 处都是 `HOOK biliBridgePc.callNativeSync`。

**✅ 好消息 2**：尾部 726B 完全相同——
说明 **snippet（媒体桥那 118KB）的拼接点没变，可以原样接上**。

**⇒ 重挂方法**：
1. 取新 preload；
2. 在 245B 处插入我们的主题补丁段；
3. 尾部接上 snippet。

> 🔴 **需要你确认的第二件事**：
> 我们的主题补丁段插进去之后，**会不会和新 preload 的混淆变量名冲突**？
> （新包混淆表换了，同一个短名可能指向不同东西）
> 建议重挂后跑一次 `node --check` + 实机看主题是否正常。

#### ④~⑦ render 层 —— 🟢 低 / 🟡 中

新的 hash（工具已能自动识别）：

| 文件 | 新 hash |
|---|---|
| `index.<hash>.js` | `index.2868c994.js` |
| `player.<hash>.js` | `player.85126c77.js` |
| `player.<hash>.css` | `player.23a71ce3.css` |

锚点存活：

| 锚点 | 旧 | 新 |
|---|---|---|
| `isMaximize` | 3 | 3 ✅ |
| `slice(` | 6 | 6 ✅ |
| `loader` | 10 | 10 ✅ |
| `app_player--header-icon` | 7 | **8** ✅（多一个） |
| **`ico_max_exit`** | **1** | **0** ⚠️ |

> 🔴 **需要你确认的第三件事**：`ico_max_exit.*.js` 这个图标组件**在新包里消失了**。
> 它是我们「三键顺序」补丁（最大化｜最小化｜关闭）的依赖。
> 请查：新包里三键图标改成了什么？（内联 SVG？还是换了别的 hash 文件名？）
> 这决定三键补丁要怎么写。

---

## §4 有没有鸿蒙硬限制？

**结论：这次没有发现。**

我按历史"硬限制"特征逐项排查了：

| 历史硬限制 | 本次是否涉及 | 说明 |
|---|---|---|
| libelectron 黑盒（GPU 清理 1901005） | ❌ 不涉及 | 上游没动这块 |
| HTML5 全屏窗口侧实现 | ❌ 不涉及 | 我们的 `fs-exit` 系列已绕过 |
| OHOS 硬解僵死 | ❌ 不涉及 | 上游没动解码路径 |
| 系统小窗 / PiP | ❌ 不涉及 | 上游没加 |
| 接续 / 分享原生能力 | ❌ 不涉及 | 上游没动 |
| **新增的旅行足迹地图** | ⚠️ **待验证** | 但 HTML 里无 canvas/webgl/worker，**大概率不是硬限制**，是普通 Web Component |

**我额外查了新包用到的原生相关 API**：

| API | 出现次数 | 判断 |
|---|---|---|
| `setAlwaysOnTop` | 30 | 我们已在用（live-center），无新增风险 |
| `setFullScreen` | 10 | 同上 |
| `globalShortcut` | 7 | 同上 |
| `sendInputEvent` | **0** | 我们的「上一集/下一集」补丁用的是别的方式，不受影响 |

⇒ **真正要担心的只有「上游新功能在鸿蒙上能不能跑」，而这个只能实机验证，不是代码层面能判断的硬限制。**

---

## §5 建议的执行方案

### 阶段划分（建议两人配合，我做前半，你做后半）

```
┌─────────────────────────────────────────────────────────┐
│ 阶段 0：你核验 3 件事（本文 §3 的三个 🔴）              │ ← 你做
│   Q1. 6 处无参 getCommonWebPreference 该不该全补 !![]    │
│   Q2. ico_max_exit 消失后三键图标变成什么                │
│   Q3. 主题补丁段插回后会不会混淆变量冲突                 │
└─────────────────────────────────────────────────────────┘
                          ↓ 你给结论
┌─────────────────────────────────────────────────────────┐
│ 阶段 1：只读预演（不改任何东西）                         │ ← 我做
│   - 用 merge3 空跑，看 7 个文件自动挂载率                │
│   - 产出「每个补丁自动挂上/需手工」清单                  │
└─────────────────────────────────────────────────────────┘
                          ↓ 主人拍板
┌─────────────────────────────────────────────────────────┐
│ 阶段 2：正式迁移                                         │ ← 两人分工
│   我：index.js + preload（结构类）                       │
│   你：main/app.js + render 三件（逻辑类，你更熟）         │
│   ⚠️ 不并发改同一文件！                                  │
└─────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────┐
│ 阶段 3：自检 + 构建 + 装机走查                           │ ← 你 + 主人
│   目标：verify_patches ≥ 65 项全绿                       │
└─────────────────────────────────────────────────────────┘
```

### 分工建议的理由

| 谁 | 做什么 | 为什么 |
|---|---|---|
| **我**（上游跟进） | `index.js`、`preload` 结构重拼、版本号对账 | 这些是"结构性"工作，我对上游包和 header 结构最熟 |
| **你**（bug） | `main/app.js`、render 三件 | 这两个文件你改得最多，`getCommonWebPreference`、三键、renderLimit 都是你的补丁 |

### 建议的动手顺序（避免互相踩）

1. **先我后你**：我先把 `index.js` + preload 弄好，`verify_patches` 应仍绿；
2. 你再改 `main/app.js` + render；
3. **期间不并发改同一文件**。

---

## §6 ⚠️ 迁移前必须先清空待验队列

**这是我最想强调的一点。**

当前 `TASKS.md` 里还压着：

| 项 | 状态 |
|---|---|
| `fix(guard v15)` | 🔴 **12-07 刚提交，完全没验过** |
| `fix(guard v14)` 起播放行 | ⏳ 待验 |
| 全屏退出长期稳定性 | 🔶 样本少 |
| warm-show 裸播放页 | ⏳ 待复现 |
| 「上一集/下一集」 | ⏳ **从未实测** |
| 应用分身隔离 | ⏳ 长期未验 |

**如果现在迁移，一旦出问题，你分不清是「迁移搞坏的」还是「补丁本身有问题」。**

**建议**：先把 `guard v15` + `guard v14` 验掉，再迁。

---

## §7 一次性回答的清单（你核验完请逐条回我）

| # | 问题 | 选项/说明 |
|---|---|---|
| **Q1** | 6 处无参 `getCommonWebPreference` 怎么处理？ | A=全补 `!![]` / B=按窗口区分 / C=其他 |
| **Q2** | `ico_max_exit` 消失后，三键图标现在是什么？ | 给出新锚点或文件名 |
| **Q3** | 主题补丁段插回新 preload，有没有变量名冲突风险？ | 有/无 + 理由 |
| **Q4** | 旅行足迹地图要不要单独验证可用性？ | 是/否（我倾向：先跟包，实机再看） |
| **Q5** | `.appkey` 变了，ArkTS 侧有没有硬编码旧值？ | 有（在哪）/ 无 |
| **Q6** | 什么时候动手？（先清待验队列还是先迁） | 你的时间偏好 |

---

## §8 附件与数据位置

| 内容 | 路径 | 说明 |
|---|---|---|
| 新上游原包（已解） | `resources/upstream-asar/v1.21.0-2-app.asar` | 78,392,599B，可直接用，**不用重复下载** |
| 旧上游原包（对比基线） | `resources/upstream-asar/v1.20.0-3-app.asar` | v1.20.0-3 |
| 当前构建源（含补丁） | `codes/.../resfile/resources/app.asar` | `89a43971` |
| 数据采集报告 | [`sessions/2026-12-06-upstream-migration-assessment.md`](2026-12-06-upstream-migration-assessment.md) | 完整差异数据 |
| 上游本地的 clone | `resources/bilibili-linux/` | 只到 v1.19.0-3，**不是最新**，别用 |

### 复现命令

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos

# 看新原包被我们的工具怎么判断
python3 tools/verify_patches.py --asar resources/upstream-asar/v1.21.0-2-app.asar

# 看 7 个载体文件的差异
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa
def get(p,k):
    raw,hdr,ds=pa.parse_asar(p)
    for path,node in pa.collect_files(hdr):
        if path.lstrip('/')==k:
            off=int(node['offset']);size=int(node['size'])
            return raw[ds+off:ds+off+size]
    return b''
o=get('resources/upstream-asar/v1.20.0-3-app.asar','main/app.js')
n=get('resources/upstream-asar/v1.21.0-2-app.asar','main/app.js')
print('old',len(o),'new',len(n))
"
```

---

## §9 我的判断（一句话总结）

**跟。** 没有硬限制，7 个补丁都能重挂，新增的 2 个功能大概率能用，成本约 1–2 天。

**唯一的真风险是 `getCommonWebPreference` 语义变了**——这是上游"意外"变更（他没打算修 bug，
只是重构），我们跟着改的时候**很容易照着旧数量（17 处）改错**。

先请你核验 §3 的三个 🔴 和 §7 的 6 个问题，我们再定分工。
