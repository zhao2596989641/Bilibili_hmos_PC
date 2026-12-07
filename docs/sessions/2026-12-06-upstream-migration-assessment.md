# 上游评估 · v1.20.0-3 → v1.21.0-2

> **执行**：上游跟进对话 · 2026-12-06
> **状态**：⚠️ **只读评估，未改任何代码，未换包**
> **需要 bug 对话核验后再决定是否迁移**（主人指令）
> **核验重点见 §7**

---

## §0 一句话结论

上游从 v1.20.0-3 跳到 **v1.21.0-2**（跨一个大版本 + 3 次热修），**前端从 1.20.0.5175 升到 1.21.0.5282**。
7 个补丁载体文件**全部重编译**（混淆字符串表整体换新），但**锚点结构基本存活**。
迁移**可行但工作量中等**，主要风险在 `main/app.js`（+78KB，preload 选择逻辑被上游重写）和 `bili-preload.js`（-2KB，拼接点变了）。

**建议：先只读预演 + bug 线核验 5 个关键点，再决定动不动手。现在不动。**

---

## §1 上游到底发了几个版本

| 版本 | 发布日期 | 前端版本 | 相对上一版 |
|---|---|---|---|
| v1.20.0-3 | 2026-11-20 | 1.20.0.5175 | ← **我们当前基线** |
| **v1.21.0-1** | 2026-11-27 | 1.21.0.5258 | 前端大版本升级 + 移除 icursor-tool |
| **v1.21.0-2** | 2026-12-05 | **1.21.0.5282** | 前端再修一版（最新） |

> 上一轮我报"最新是 v1.21.0-1"是**错的**——当时只看了前 5 条 release。
> **v1.21.0-2 已于 12-05 发布**，这才是现在要评估的目标。

### 完整 commit 列表（v1.20.0-3 → v1.21.0-2，共 5 个）

| # | commit | 时间 | message | 进 asar? |
|---|---|---|---|---|
| 1 | `6e82dc0d` | 11-27 13:46 | `update: bilibili to v1.21.0.5252` | ✅ 前端 |
| 2 | `cde17105` | 11-27 18:44 | `fix: e2e` | ❌ 测试 |
| 3 | `9cf910de` | 11-27 18:48 | `update: bilibili to v1.21.0.5258` | ✅ 前端 |
| 4 | `051d2ec0` | 11-27 19:15 | `chore: 移除icursor-tool` | ❌ 工具 |
| 5 | `61aa4fab` | 12-05 16:51 | `update: bilibili to v1.21.0.5282` | ✅ 前端 |

**CHANGELOG 原文**：
```
# v1.21.0-2 / 2026-12-05
- bilibili: update to v1.21.0.5282

# v1.21.0-1 / 2026-11-27
- bilibili: update to v1.21.0.5258
- chore: 移除icursor-tool
```

> ⚠️ 上游 release notes **恒为空**（CI 自动构建），所有信息只能从产物反推。
> 上游自己新增了一个 `.claude/skills/update-bilibili/SKILL.md`（146 行），把升级流程写成了 AI 技能——
> 里面明确说：**"适配压缩变量名（每次升级最可能坏的一步）"**，历史变量名演进 `dj → k0 → k9 → mn`。

---

## §2 产物实测（已下载校验）

| 项 | 值 |
|---|---|
| 包 | `bilibili-asar-v1.21.0-2.tar.gz` |
| 大小 | 62,636,765 B |
| sha256 | `f2f23eb4f8aa975d0c10b135a25aec4ecf9629ebf1072640574d502a5c76bd4e` ✅ **与 release 记录一致** |
| 解出 asar | **78,392,599 B**（我们当前 77,809,685 B，**+582,914 B**） |
| 文件数 | **7,848**（我们 7,839，+9） |
| asar 内 package.json | `1.21.0` |
| `.appkey` | **变了**：`7fa01880…` → `f0a6c709e12b3064c5ab08b6a479ae6b.094b12fa484f206364` |

> 解包位置：**`resources/upstream-asar/v1.21.0-2-app.asar`**（2026-12-07 从 tmp 迁来，`resources/` 已 gitignore）

---

## §3 文件级差异（这才是真评估）

### 3.1 总体

| 项 | 数量 |
|---|---|
| 两版都有 | 7,760 |
| **新增** | **88** |
| **删除** | **79** |
| 内容变化（共有文件里） | **64** |

### 3.2 🔴 我们 7 个补丁载体：**全部重编译**

| 文件 | v1.20.0-3 | v1.21.0-2 | 变化 |
|---|---|---|---|
| `index.js` | 3,138,301 | **3,132,326** | -5,975 |
| `main/app.js` | 806,051 | **884,232** | **+78,181** |
| `main/assets/bili-preload.js` | 37,168 | **35,121** | -2,047 |
| `main/index.js` | 284,916 | **321,493** | **+36,577** |
| `main/app.orgi.js` | 1,833,522 | **1,992,611** | **+159,089** |
| `main/.biliapp` | 3,667,076 | **3,985,254** | **+318,178** |
| `index.<hash>.js` | `index.566f641f` | **`index.2868c994`** | hash 变 |
| `player.<hash>.js` | `player.91b34bf1` | **`player.85126c77`** | hash 变 |
| `player.<hash>.css` | `player.fe08700c` | **`player.23a71ce3`** | hash 变 |

**⇒ 所有 7 个补丁文件都必须重新落锚，没有"直接沿用"的可能。**

### 3.3 新增 / 删除的文件（88 / 79）

**新增里有意义的部分**：

| 文件 | 大小 | 是什么 |
|---|---|---|
| **`main/assets/travel-trace-guest.js`** | 15,427B | 🔴 **新功能：UP主足迹地图**（加密混淆，`\x` 转义） |
| **`render/travel-trace-map.html`** | 997B | 上者的页面壳（`<title>UP主旅行足迹</title>`） |
| `render/assets/PageScaleTip.*.js/css` | 7,318B | 🔴 **新组件：页面缩放提示** |
| `node_modules/object-inspect/stringWidth*.js` | — | 依赖升级 |
| `node_modules/semver/internal/trim-comparator-whitespace.js` | — | 依赖升级 |

**删除的 79 个**：几乎全是 **render/assets 的旧 hash 文件**（350 → 353，但名字全换）。
另有 `ico_max_exit.*.js` **消失**（旧包 1 个，新包 0 个）——需确认三键补丁是否受影响（见 §5）。

---

## §4 🎯 上游这两个新功能是什么

### 4.1 旅行足迹地图（`travel-trace-map`）—— 全新功能

```
render/travel-trace-map.html      标题「UP主足迹」
main/assets/travel-trace-guest.js 加密的渲染逻辑（15KB）
render/assets/travel-trace-map.dbf69174.js  页面主脚本
```

- HTML 里有 `[data-travel-trace-preview-root]::part(map-layer)` 这种 **Shadow DOM part 选择器**，
  说明地图跑在 Web Component 里；
- 从 HTML 的 `<title>UP主足迹</title>` 判断：**看 UP 主的旅行轨迹地图**（B 站 2025 年的"足迹"玩法）；
- 加密方式还是同一套（`\x6f\x65\x78…` 转义 + 字符串表索引），说明**没有换加密方案**。

**⚠️ 对鸿蒙的影响**：未知。地图类功能通常依赖 `canvas` / WebGL / 远程瓦片，
**本项目历史上 HDR、PiP 都因 libelectron 黑盒受限**。这个功能能不能用，**必须实机验证**。

### 4.2 页面缩放提示（`PageScaleTip`）—— 新 UI 组件

- 7.3KB 的 Vue 组件，SVG 图标是"放大镜+箭头"形状；
- 从命名和图标判断：**页面缩放比例变化时的提示气泡**（Chromium 的 Ctrl+滚轮缩放）；
- 纯渲染层组件，**不涉及原生能力，风险低**。

---

## §5 🔴 锚点存活率评估（迁移难度核心）

### 5.1 `main/app.js`（风险最高，+78KB）

| 锚点 | v1.20.0-3 | v1.21.0-2 | 判定 |
|---|---|---|---|
| `defaultDownloadPath` | 1 | **1** | ✅ 存活 |
| `getPath"]("downloads")` | 15 | 14 | ✅ 存活 |
| `window-all-closed` | 1 | **1** | ✅ 存活 |
| `getAllWindows` | 6 | **6** | ✅ 存活 |
| `getIsQuitByCloseMain` | 5 | **5** | ✅ 存活 |
| `window/setFullScreen` | 1 | **1** | ✅ 存活 |
| `download/progressChange` | 1 | **1** | ✅ 存活 |
| **`com.bilibili.ohos_electron`** | 0 | **0** | 这是我们补丁加的（A2），原包本来就没有 → 正常 |
| **`getCommonWebPreference`** | 18 | **15** | ⚠️ **数量变了，见下** |

#### ⚠️ 最关键的变化：`getCommonWebPreference` 被上游重写了

**旧版（v1.20.0-3）**：定义在混淆的配置对象里，调用点 **17 处**（9 处无参 + 8 处带 `!![]`）。

**新版（v1.21.0-2）**：变成了一个**带参数的函数**：

```js
c3(this, "getCommonWebPreference", (U = ![]) => {
  ...
  "preload": (0, I["join"])(__dirname, "assets/" + (U ? "bili-preload.js" : wj(1538, "mRae"))),
  ...
})
```

**这意味着**：
1. 上游现在**按参数决定用哪个 preload**（`bili-preload.js` 或其他）；
2. 调用点 **14 处**（6 处无参 + 8 处带 `!![]`）；
3. **无参调用时 `U = ![]`（假值）⇒ 走混淆的那个 preload**，不是 `bili-preload.js`。

**⇒ 我们的 A5 补丁（把无参调用改成 `(!![])`）依然必须做，且从 17 处变成 14 处（6 处需要改）。**

> 这条是本次评估**最重要的发现**：上游改了这个函数的语义，但**没有修掉"无参调用拿到错误 preload"的问题**。
> 如果照旧补丁机械套用（按"17 处"去数），会漏改/改错。

### 5.2 `index.js`（-5,975B）

| 锚点 | v1.20.0-3 | v1.21.0-2 | 判定 |
|---|---|---|---|
| `openExternal` | 1 | **1** | ✅ |
| `loadURL` | 3 | **3** | ✅ |
| `ipcMain` | 7 | **7** | ✅ |
| `app/getTheme` | 1 | **1** | ✅ |
| `Tray` / `nativeTheme` / `sendInputEvent` | 0 | 0 | 这两个词在混淆后的 asar 里本来就没有明文，需按实际锚点重找 |

### 5.3 `bili-preload.js`（-2,047B）

| 锚点 | 判定 |
|---|---|
| `HOOK biliBridgePc.callNativeSync` | ✅ 存活（1 次） |
| `biliBridgePc` | ✅ 存活（3 次） |
| `contextBridge` | ✅ 存活（5 次） |

#### 🔴 这里有个**必须先讲清楚的结构问题**（本轮新发现）

我一开始以为 `header` 就是"上游 preload 的前 N 字节"，**实际不是**。实测：

| 对象 | 大小 |
|---|---|
| 我们的 `tools/preload_header.bin` | 61,267 B |
| 旧上游 preload（v1.20.0-3） | 37,168 B |
| **新上游 preload（v1.21.0-2）** | **35,121 B** |

**header 比新上游整个 preload 还大 26,146 B** —— 前缀断言必然失败。

逐字节比对后搞清了真实结构：

```
我们的 header (61,267B) =
    [上游 preload 前 245 B]          ← 只有这 245B 是上游原文
  + [我们插入的主题/HDR 补丁段 ~24,000B]  ← feat(theme) 等
  ...
```

**公共前缀只有 245 字节**，之后立刻分歧：

```
header 在 245B 处：  ===== feat(theme): 播放窗颜色设置 + 播放窗右上角小太阳 (2026-10-17) =====
旧 preload 245B 处： HOOK biliBridgePc.callNativeSync
```

**⇒ 迁移含义（重要）**：
- `header` **不是**"上游 preload 的切片"，而是"上游 preload 的前 245B + 我们自己写的一大段"；
- 所以**迁移时不能简单地"重新切 N 字节"**；
- 正确做法是：把上游新 preload 完整替换进来 → 再把我们的主题补丁段**重新插入到同样的语义位置**（245B 处的 hook 点）。

#### ✅ 好消息：插入点存活（已实测）

| 位置 | 新 upstream preload | 旧 upstream preload |
|---|---|---|
| 与我们 header 的公共前缀 | **245 B** | 245 B |
| 245B 处开始的内容 | `HOOK biliBridgePc.callNativeSync` | **完全相同** |

**⇒ 245B 这个插入点在新包里一字不差地还在，我们的主题补丁段可以原样插回。**
这把 Q3 的风险从 🔴 降到 🟡。

### 5.4 render 层（3 个文件）

| 文件 | 新 hash | 锚点判定 |
|---|---|---|
| `index.<hash>.js` | `index.2868c994.js` | ✅ `isMaximize` x3、`close` x84、`maximize` x2 与旧版一致 |
| `player.<hash>.js` | `player.85126c77.js` | ✅ `slice(` x6、`loader` x10、`app_player--header-icon` 从 7→8 |
| `player.<hash>.css` | `player.23a71ce3.css` | 需重新定位 `feat(theme-fix)` 锚点 |

- `renderLimit` 的锚点（`slice(` / `loader`）**数量未变**，说明定位逻辑还在；
- ⚠️ **`ico_max_exit` 从 1 个变 0 个**：旧包有一个 `ico_max_exit.*.js`，新包没了。
  这可能是上游把"最大化/还原"图标内联了。**我们的三键顺序补丁需要重新定位图标引用。**

### 5.5 工具实测：新原包跑 `verify_patches` 的真实结果

```bash
python3 tools/verify_patches.py --asar resources/upstream-asar/v1.21.0-2-app.asar
```

| 结果 | 数量 |
|---|---|
| ❌ 失败 | **62** |
| ✅ 通过 | **2** |

> **这是预期结果，不是坏事**：新原包里本来就没有我们的补丁，所以 62 条锚点全红是正常的。
> **这 2 条"通过"反而值得注意**——可能是过于宽松的断言（在新原包里误判为通过）。
> 迁移时这些"天然通过"的项要单独确认，别让它们掩盖真实问题。

**工具表现正常**：
- ✅ 自动识别出新 hash：`index_chunk=render/assets/index.2868c994.js`、
  `player_js=render/assets/player.85126c77.js`、`player_css=render/assets/player.23a71ce3.css`；
- ✅ 正确报出 A5 的真实状态：`总引用=15 挂载=8 残留无参=6`。**这条与我手工核对的结论完全一致**
  （手工算的 14 = 8+6，工具算的 15 是含函数定义那一处），互相印证。

---

## §6 迁移工作量估算

| 步骤 | 工作量 | 风险 |
|---|---|---|
| 1. 下载 + 校验 | ✅ **已完成**（本次评估） | 无 |
| 2. 只读预演（`verify_patches --asar`） | 0.5 小时 | 低 |
| 3. `index.js` 重落 6 处补丁 | 1–2 小时 | 🟡 中（混淆名变了，要重新找锚） |
| 4. `main/app.js` 重落 13 处补丁 | **2–4 小时** | 🔴 **高**（+78KB，`getCommonWebPreference` 语义变了） |
| 5. preload 重切 header + 重拼 snippet | 1–2 小时 | 🔴 **高**（header 必须精确等于新 preload 前缀） |
| 6. render 三件（新 hash）重落 | 1–2 小时 | 🟡 中（`ico_max_exit` 消失） |
| 7. 全量自检 + 三方合并 | 1 小时 | 🟡 中 |
| 8. 构建 + 装机走查 | 1–2 天（含主人时间） | 🔴 高（回归面极大） |
| **合计** | **约 1–2 个工作日** | — |

---

## §7 🔴 需要 bug 对话核验的 5 个问题（**动手前必须回答**）

> 这 5 条我判断不了或不该拍板，请 bug 线核实后再定迁移方案。

### Q1. `getCommonWebPreference` 的新语义怎么处理？
上游现在 `(U = ![]) => { preload: U ? "bili-preload.js" : 混淆名 }`。
- 我们的 A5 补丁是把无参调用补成 `(!![])`；
- 新包有 **6 处无参**，补完是 14/14；
- **但要确认**：有没有调用点本来就该走"另一个 preload"？如果无脑全补 `!![]`，会不会有窗口本该用别的 preload 却用了我们的？
- **核验方法**：看这 6 处无参调用的上下文（是哪个窗口），对照上游 `wj(1538,"mRae")` 解出来是什么文件名。

### Q2. `ico_max_exit` 消失，三键补丁怎么重做？
- 旧包 `render/assets/ico_max_exit.f8468bfd.js`（1 个）；
- 新包**没有**这个文件；
- 我们的 `feat(winbtn)` 是改三键顺序（最大化｜最小化｜关闭），依赖这个图标组件的引用位置；
- **要确认**：新包里三键图标改成了什么（内联 SVG？还是别的 hash 文件？）。

### Q3. preload header 怎么处理？（**我原来的理解是错的，这里更正**）
- 我原以为 `header` = 上游 preload 的前 N 字节，**实测不是**；
- 实际结构 = `上游 preload 前 245B` + **我们自己插入的主题补丁段（约 24KB）**；
- 而且 header(61,267B) **比新上游整个 preload(35,121B) 还大**；
- **✅ 已实测确认：245B 插入点在新包里完全存活**（新旧 preload 在 245B 处都是 `HOOK biliBridgePc.callNativeSync`）；
- **仍需 bug 线确认**：我们的主题补丁段是"整段插在 245B 处"还是有更细的分段？重新插入后
  与新的 preload 剩余部分有没有变量名冲突（新包混淆表换了）。
- 历史教训：11-27 曾因 header 不是精确前缀导致重建冲掉补丁。

### Q4. 两个新功能（旅行足迹 / 页面缩放提示）要不要跟？
- 旅行足迹：`travel-trace-map.html` + 加密的 15KB JS，**未知能否在鸿蒙跑**（地图/Canvas/WebGL 类）；
- 页面缩放提示：纯 Vue 组件，风险低；
- **不跟的后果**：功能缺失（不是 bug）；**跟的代价**：可能白做，还可能引入新崩溃。
- **建议**：先跟包，实机验证后再决定要不要为它们单独补救。

### Q5. `.appkey` / `.biliapp` 变了要不要同步 ArkTS？
- `.appkey`：`7fa01880…` → `f0a6c709…`（完全不同的 key）；
- `main/.biliapp`：+318,178B（这是加密的应用数据）；
- **要确认**：ArkTS 侧有没有硬编码旧 appkey / 依赖 `.biliapp` 结构？如果有，换包后会崩。

---

## §8 我的建议（供主人决策）

### 推荐路径：**分两步，先预演后迁移**

```
第 1 步（0.5 天）：只读预演
  - 用新原包跑 verify_patches --asar，拿到真实的锚点存活率表
  - bug 线回答 §7 的 Q1/Q2/Q3
  - 产出「迁移可行性结论」
  ↓ 主人拍板
第 2 步（1–2 天）：正式迁移
  - 三方合并 → 重落 7 文件 → 全量自检 → 构建 → 装机走查
```

### 现在不建议直接动手的理由

1. **待验队列还压着 5 项**（`TASKS.md`）：guard v14、全屏长期稳定性、warm-show、
   还有其他长期悬案。迁移会重落全部补丁，**出问题分不清是迁移导致还是补丁导致**。
2. **`main/app.js` 风险高**：+78KB 且 `getCommonWebPreference` 语义被上游改了，
   我们最核心的 A5 补丁要改写法。
3. **两个新功能未知**：旅行足迹可能根本跑不了，先跟包再验证更稳妥。
4. **版本号要动**：迁到 1.21 则 `versionName` 应改 `1.21.0.2101`——**这只有主人能下令**。

---

## §9 本轮做了什么 / 没做什么

### 做了
- ✅ 查清上游真实最新版本（**v1.21.0-2**，纠正上一轮"v1.21.0-1"的错误）
- ✅ 下载 + sha256 校验新 asar 包
- ✅ 解包并做**真实的文件级对比**（7,848 vs 7,839，新增 88 / 删除 79 / 变化 64）
- ✅ 逐项验证 7 个补丁文件的锚点存活率
- ✅ 识别出上游 2 个新功能
- ✅ 发现 `getCommonWebPreference` 语义变更这个**最关键风险**

### 没做（按要求）
- ❌ **未改任何代码**（asar 仍 `5e5c635d` / 63/63）
- ❌ **未换包**
- ❌ **未提交任何 asar 改动**

---

## §10 复现命令

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos

# 1. 查上游（注意 per_page 要够大，否则会像我上一轮一样漏掉 v1.21.0-2）
curl -s "https://api.github.com/repos/msojocs/bilibili-linux/releases?per_page=10" \
  | grep -o '"tag_name":"[^"]*"'

# 2. 下载 + 校验（若 resources/upstream-asar/v1.21.0-2-app.asar 已存在，可跳过这步）
cd resources/upstream-asar
curl -L -o bili-asar-1212.tar.gz \
  "https://github.com/msojocs/bilibili-linux/releases/download/v1.21.0-2/bilibili-asar-v1.21.0-2.tar.gz"
sha256sum bili-asar-1212.tar.gz   # 期望 f2f23eb4f8aa975d0c10b135a25aec4ecf9629ebf1072640574d502a5c76bd4e
tar -xzf bili-asar-1212.tar.gz    # 解出 app/app.asar，可直接改名为 v1.21.0-2-app.asar

# 3. 只读对比（本次评估用的就是这个）
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa
def fl(p):
    raw,hdr,ds = pa.parse_asar(p)
    return {path.lstrip('/'):(int(n['offset']),int(n['size'])) for path,n in pa.collect_files(hdr)}
new=fl('resources/upstream-asar/v1.21.0-2-app.asar'); old=fl('resources/upstream-asar/v1.20.0-3-app.asar')
print('新增',len(set(new)-set(old)),'删除',len(set(old)-set(new)))
"
```

---

> **给 bug 对话的话**：这份评估是**只读**的，没动任何代码。
> 请重点看 **§7 的 5 个问题**，尤其是 **Q1（getCommonWebPreference 语义变更）** 和
> **Q3（preload header 重切）**——这两条决定迁移会不会翻车。
> 你核验完给结论，主人拍板后我再动手。
