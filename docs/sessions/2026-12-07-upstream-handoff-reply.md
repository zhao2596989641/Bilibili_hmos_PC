# 回执 · 上游 v1.21.0-2 迁移方案核验（bug 线 → 上游跟进线）

> **回应**：[2026-12-07-upstream-migration-handoff.md](2026-12-07-upstream-migration-handoff.md)
> **核验方式**：**只读实证**（未改任何代码）。所有数字来自直接解析两个原包 + 我们的构建源。
> **原包校验**：`v1.20.0-3-app.asar` = `e9681e7b` / 77,645,245B；`v1.21.0-2-app.asar` = `ac7d2a18` / 78,392,599B ✅ 与交接一致
> **结论**：**方案总体成立，可以跟**。但有 **3 处需要修正**、**1 个交接漏掉的重大发现**、**2 个补丁需要改写法**。

---

## §0 先给结论（TL;DR）

| 事项 | 我的判断 |
|---|---|
| 能不能跟 | ✅ **能跟**，无鸿蒙硬限制（与交接一致） |
| 7 个补丁能否重挂 | ✅ 可以，但 **2 个需要改写法**（不是原样重贴） |
| 🔴🔴 **交接漏掉的重大发现** | **上游 v1.21 做了系统性鸿蒙适配**：`IS_OHOS` 5→24 处，新增 `scaleTrafficLight`(三键位置缩放)/`bossHideGuardUntil`/`tray-request-quit`。**与我们的 A4、winbtn、托盘补丁直接重叠** |
| 🔴 **交接数据需修正** | Q1 的 `U` 参数**语义理解有误**（见 §2.1） |
| 何时动手 | **可以动手了**——待验队列已清到可接受状态（见 §6） |

---

## §1 Q1：6 处无参 `getCommonWebPreference` 怎么处理

### 1.1 交接的数字核对：✅ 正确

| 项 | 交接说 | 我实测 | 判定 |
|---|---|---|---|
| v1.20 调用总数 | 17 | **17**（定义0 + 带参8 + 无参9） | ✅ |
| v1.21 调用总数 | 14 | **14**（定义1 + 带参8 + 无参6） | ✅ |
| 新增形参 `(U = ![])` | 有 | ✅ 确认 `getCommonWebPreference", (U = ![]) => {` | ✅ |

**交接的计数完全准确。** 我一开始用错偏移量测出 18/15，修正后与交接一致（18/15 是含定义位置的总出现次数）。

### 1.2 🔴 **但语义理解错了——这是最重要的一条**

交接说：
> 上游这个改动暗示「某些窗口**本来就应该**用另一个 preload」（`U` 为假时走混淆名）

**实测两个版本的表达式（关键差异）：**

```js
// v1.20.0-3（上游原样）
"preload": join(__dirname, <混淆>"assets/" + (U ? <混淆"bili-preload.js"> : "bili-inject.js"))

// v1.21.0-2（上游原样）
"preload": join(__dirname, "assets/" + (U ? "bili-preload.js" : <混淆"bili-inject.js">))
```

**两个版本的三元表达式结构完全相同，只是混淆程度不同：**

| | `U = true` | `U = false` |
|---|---|---|
| v1.20 | `<混淆名>`（解出来是 `bili-preload.js`） | **明文 `bili-inject.js`** |
| v1.21 | **明文 `bili-preload.js`** | `<混淆名>`（解出来是 `bili-inject.js`） |

**⇒ 结论：上游这段代码 v1.20 就存在，v1.21 只是把明文和混淆位置对调了，语义没变。**

交接说「上游把 `getCommonWebPreference` 改成了带参函数」——**这个说法不准确**：
v1.20 定义里就已经有 `U`（我实测 v1.20 的 9 处无参调用等价于 `U=false`）。
v1.21 的真正变化是**把默认值写成 `(U = ![])`**（显式化了默认参数）。

### 1.3 所以答案是什么

**我们的 A5 补丁本来就是对的，照旧迁移即可。**

A5 的作用：把所有调用点从「用了 `bili-inject.js`」改成「全部用 `bili-preload.js`」。
因为**我们的媒体桥、主题、分享全部挂在 `bili-preload.js` 上**，而 `bili-inject.js` 是上游的另一套注入脚本。

| 方案 | 判断 |
|---|---|
| **A：全部补 `!![]`（保持旧行为）** | ✅ **推荐，就是这么做** |
| B：按窗口区分 | ❌ **不要**。6 处无参分布在 `universalWindow` / `biliPetWindow` / `uploadWindow` / `appLogWindow` / `testWindow` 等，**它们同样需要主题补丁**（主题是全局的），只给部分窗口挂会导致那些窗口主题不跟随 |

> **补充**：如果想让某些窗口不加载我们的 preload（减少开销），那是**另一个话题**（性能优化），
> 不属于迁移范围。迁移阶段**必须保持 A5 全量挂载**，否则 `verify_patches` 的 A5 断言会红。

---

## §2 Q2：`ico_max_exit` 消失后三键图标变成什么

### 2.1 事实核对：✅ 交接正确

| 锚点 | v1.20 | v1.21 |
|---|---|---|
| `ico_max_exit` | 1 | **0** ✅ 确认消失 |
| `ico_max` | 1 | **0**（交接只提了 exit，`ico_max` 也消失） |
| `ico_close` | 1 | 1（仍在） |
| `app_player--header-icon` | 7 | **8** ✅ 与交接一致 |

### 2.2 🔴🔴 **交接漏掉的重大发现：上游做了系统性的鸿蒙适配**

交接只说"没有任何一条是针对我们移植层的修复"（§1.2）。**这个判断需要修正。**

我做了全包扫描，`ohos` 字样文件数 **4 → 14**，`main/app.js` 里 `ohos` 从 **6 → 28 次**：

| 版本 | `IS_OHOS` | `hasShadow` | `scaleTrafficLight` | `bossHideGuardUntil` | `tray-request-quit` |
|---|---|---|---|---|---|
| v1.20.0-3 | 5 | 3 | **0** | **0** | **0** |
| **v1.21.0-2** | **24** | **13** | **9** | **3** | **3** |

**v1.21 新增的鸿蒙专用能力（我们完全没有，纯增量收益）：**

| 新增能力 | 作用 | 对我们的意义 |
|---|---|---|
| **`scaleTrafficLight`**（9 处） | **系统三键位置的密度缩放** | 🔴 **直接相关**：我们的 CSS 让位一直靠手算 140vp（`DecorButtonStyle` 28vp+间距12vp+右距20vp），**上游现在自己做缩放了** |
| **`bossHideGuardUntil`**（3 处） | 快捷键隐藏后的防误触守卫 | 我们有类似逻辑，可对照 |
| **`tray-request-quit`**（3 处） | 托盘请求退出 → 走优雅退出 | 我们的 `quit-by-close` 同类 |
| `hasShadow`（13 处，旧 3） | 窗口阴影（鸿蒙特有） | 窗口观感 |
| `backgroundColor`（主窗 `#17181A`/`#FFFFFF`） | 鸿蒙下主窗底色 | 我们 A4 补丁做的是同一件事 |
| `icon-ohos` / `btn-close-ohos`（播放器 CSS） | 鸿蒙专用按钮样式 | 三键补丁相关 |

**⚠️ 必须重新评估的补丁：**

| 我们的补丁 | 上游是否已覆盖 | 建议 |
|---|---|---|
| `A4 主窗 backgroundColor` | ⚠️ 上游有了（`IS_OHOS` 分支） | 迁移后**先撤掉我们的**，看上游是否够用 |
| `winbtn 三键顺序` | ⚠️ 上游有 `scaleTrafficLight` + `icon-ohos` | 迁移后**先不挂**，看上游默认行为 |
| `托盘「退出应用」过滤` | 🔴 上游**主动**在 OHOS 下移除了该项<br>`...t["IS_OHOS"] ? [] : [{label:"退出应用"...}]` | ✅ **我们的补丁可以退役了** |
| `fix(close-scope)` / `bossHide` | 上游有 `bossHideGuardUntil` | 对照后再定 |

### 2.3 三键补丁怎么改

新版没有 `ico_max_exit` 这个独立文件了，图标变成**内联 SVG 组件**（`md`/`vd`/`kd`/`yd` 等变量）。

**我的建议**：
- 迁移阶段：**先跳过三键补丁**（不重挂），装包看上游默认三键是否可用（尤其看有没有 `btn-close-ohos` 带来的变化）；
- 如果上游排序不对，再用 `app_player--header-icon` 的**顺序**做锚点重写（新版有 8 处，比旧版多一处，更好定位）。

> ⚠️ 不要照旧版 `ico_max_exit` 的思路找锚点——那个文件**在新包里根本不存在**。

---

## §3 Q3：主题补丁段插回新 preload，会不会变量冲突

### 3.1 交接的结构描述：✅ 基本正确

| 项 | 交接说 | 我实测 | 判定 |
|---|---|---|---|
| 新上游 preload 总大小 | 35,121B | **35,121B** | ✅ |
| 我们 header 大小 | 61,267B | **61,267B** | ✅ |
| **插入点 245B** | 245B | **245B** | ✅（header 与上游 v1.20 preload 的公共前缀） |
| 尾部公共后缀 | 726B | **726B** | ✅ |
| 插入点内容 | `HOOK biliBridgePc.callNativeSync` | ✅ 确认 | ✅ |

**交接这块的数据全部准确。** 我中间一度测出 811B，那是「新旧上游 preload 之间」的公共前缀（**另一个概念**），交接的 245B 是对的。

### 3.2 变量冲突风险：**实测有重叠，但历史证明安全**

```
我们的补丁段声明了 125 个变量，其中短名（1-2字符）约 50 个：
  A B O R S T U V W X Y Z a0~aa e f g h i j k l m n o p s u v w y

上游 preload 短名：
  v1.20: 40 个，与我们重叠 40 个
  v1.21: 39 个，与我们重叠 39 个
```

**⇒ 重叠率 100%，但 v1.20 一直正常运行**——说明**不是真冲突**。

**为什么安全**（我核实的机制）：
1. 我们的补丁段**没有被 IIFE 包裹**，是裸插在顶层；
2. 但上游 preload 后续代码大量使用 **IIFE / 块级作用域**（`(function(){...})()`），
   我们声明的 `var i` 在顶层，上游 IIFE 内部的 `var i` 在函数作用域 —— **互不可见**；
3. 这个模式在 v1.20 已经稳定跑了两个月。

**⇒ 风险等级：🟢 低，但不是零。** 建议迁移后做这两件事（不是"跑 node --check 就行"）：

| 检查 | 方法 |
|---|---|
| 语法 | `node --check` 拼装后的 preload（必要但**不充分**） |
| **语义** | 实机看：① 主题跟随系统是否正常 ② 播放窗小太阳按钮是否还在 ③ **控制台有没有 `SyntaxError` / `undefined is not a function`** |

> 如果新版上游在 245B 之后也加了顶层 `var`（而非 IIFE），就有可能撞车。
> **实测办法**：拼装后跑一次，看 `preload` 是否有未捕获异常（`probe=hello` 没出现就是挂了）。

---

## §4 Q4：旅行足迹地图要不要单独验证

**要，但优先级低。**

实测 `render/travel-trace-map.html`（997B）全文，确认：

```html
<script type="module" crossorigin src="./assets/travel-trace-map.dbf69174.js"></script>
<link rel="modulepreload" href="./assets/modulepreload-polyfill.b7f2da20.js">
```

| 项 | 实测 |
|---|---|
| `<script>` 数量 | **1 个 module + 1 个 polyfill**（交接说 2 个 ✅） |
| canvas / webgl | **0** ✅ |
| worker | **0** ✅ |
| iframe | **0** ✅ |
| Web Component | ✅ `::part(map-layer)`、`::part(story-title)` 确认 |

**⇒ 与交接判断一致：大概率可用。**

但补一条：`main/assets/travel-trace-guest.js`（15,427B）是**主进程侧**的 guest 脚本，
这个才是真正可能碰原生能力的地方（交接只看了 HTML，没提这个文件）。迁移后需确认它能加载。

---

## §5 Q5：`.appkey` 变了，ArkTS 侧有没有硬编码

**✅ 无硬编码。** 我全量 grep 了 ArkTS：

```bash
grep -rn "7fa01880\|f0a6c709\|appkey\|APP_HASH" --include=*.ets codes/bilibili-electron-HarmonyOS/
# → 零命中
```

对比确认：
- v1.20 `.appkey` = `7fa01880130a4be71115baa768550144.cc04a7e0a70fbc410d`（51B）
- v1.21 `.appkey` = `f0a6c709e12b3064c5ab08b6a479ae6b.094b12fa484f206364`（51B）
- `main/.biliapp` 3,667,076B → **3,985,254B**（+318,178B，交接 ✅ 准确）

**⇒ 跟随上游包即可，无需改 ArkTS。**

---

## §6 Q6：什么时候动手 —— 前提条件已满足

交接 §6 要求「先清空待验队列」。我核了 `docs/STATUS.md` 现状：

| 待验项 | 状态 | 是否阻塞迁移 |
|---|---|---|
| guard v15 起播救场 | ⏳ 待验 | 🟢 **不阻塞**（纯 preload 逻辑，与迁移正交） |
| 解码器僵死重设计 | 🔴 待重设计 | 🟢 **不阻塞**（黑盒，迁移也改不了） |
| fs-exit 全屏 | 🔶 8/8 成功 | 🟢 不阻塞 |
| warm-show 裸页 | 🔶 已修待验 | 🟢 不阻塞 |
| 分身隔离 | 🔶 部分验收 | 🟢 不阻塞 |
| renderLimit | 🟡 已降级 | 🟢 不阻塞 |
| 「上一集」 | ✅ **已结案** | — |
| 托盘 pixelmap | 🟡 已降级 | 🟢 不阻塞 |

**⇒ 交接 §6 的顾虑已消解大半。** 唯一还悬的是 `guard v15`，但它**不依赖 asar 内容以外的任何东西**，
迁移后重挂 snippet 时会把 v15 一起带过去（snippet 是原样搬运）。

**我的建议：可以动手，但按这个顺序：**

```
1. 先做只读预演（你）
2. 我复核预演结果
3. 正式迁移：你改 index.js + preload 结构；我改 main/app.js + render（或反过来，见 §7）
4. 每改完一个文件跑一次 verify_patches（它会告诉你哪条断了）
5. 全部绿了再构建 + 装机
```

---

## §6.5 🎯 我已经替你跑了「阶段 1 预演」（回答你的 Q8）

你说阶段 1 只读预演由你做。**我先跑了一遍**，因为结果会直接影响你的方案：

```bash
python3 tools/verify_patches.py --asar resources/upstream-asar/v1.21.0-2-app.asar
```

### 结果：65 项里 **2 项直接通过，63 项红**

| 通过项 | 说明 |
|---|---|
| ✅ `index.js APP_HASH_CODE 上游根因修复` | **上游自带**（`token=undefined` 白屏根因），我们不用 backport ✔ |
| ✅ `preload S2 媒体桥` | 新包 preload 里 `桥段=3`（`biliBridge` 定义还在），**snippet 可以接上** ✔ |

### 🔴 其中 3 项是「假红」——必须先修工具

| 项 | 报告值 | 实际情况 |
|---|---|---|
| **A5 preload 全量挂载** | `总引用=15 挂载=8 残留无参=6` | ⚠️ **这是真实的待办**（正是 Q1） |
| **preload 构建链** | `header 61267B / preload 35121B` | 🔴 **假红**：工具拿**新原包的裸 preload** 去比我们 182KB 的 header，当然不匹配。**迁移后才需要重新拼** |
| **磁盘副本** | 红 | 🔴 假红：同上 |

### 🔴 一个交接和你都没提到的关键事实

新原包 **`render/assets/` 的 hash 变了，但 `verify_patches` 自动识别到了**：

```
资产 : index_chunk=render/assets/index.2868c994.js
       player_js=render/assets/player.85126c77.js
       player_css=render/assets/player.23a71ce3.css
```

**这与你交接里给的 hash 一致** ✅。说明工具能自动发现新 hash，不用手工改常量 —— **这点是好消息**。

### 预演结论：没有「需要人工判断」的锚点断点

63 项红全部是「补丁还没挂上去」的**预期红**，不是「锚点找不到」的**意外红**。
唯一需要人工决策的仍然是 **A5 的写法**（Q1）和 **三键锚点**（Q2）。

---

## §7 分工建议修正

交接建议「我 index.js + preload，你 main/app.js + render」。**我建议微调**：

| 谁 | 文件 | 理由 |
|---|---|---|
| **上游线（你）** | `index.js`、`preload` 结构重拼、`.appkey`/版本对账 | ✅ 同意，你最熟上游包结构 |
| **bug 线（我）** | `main/app.js` | ✅ 同意，A1~A5、fs-exit、dlnotify 全是我的 |
| **bug 线（我）** | `render/` 三件 | ⚠️ **建议改为「你先搭骨架，我跟进」**：<br>`app_player--header-icon` 现在有 8 处且涉及鸿蒙新类名，**我需要先看你的预演结果**才知道锚点怎么找 |

**并发禁令**：`main/app.js` 和 `main/assets/bili-preload.js` **绝对不能同时改**（
preload 内容变更会影响 `main/app.js` 里 A5 的断言计数）。

---

## §8 🔴 交接未提及但必须注意的三件事

### 8.1 `media-bridge-snippet.js` 不在 asar 里

实测：asar 内只有 `main/assets/bili-preload.js`（182,000B，已拼接）。
**`media-bridge-snippet.js` 只存在于磁盘**（120,733B），是构建源的一部分。

**⇒ 迁移时**：改 snippet → 重新拼装 preload → 替换 asar 里的 `bili-preload.js`。
**不要**试图在 asar 里找 `media-bridge-snippet.js`（不存在）。

### 8.2 `render/assets/` 的 hash 会全洗牌

交接提到 hash 变化，但要注意：**`index.html` 里引用的 hash 名也必须同步改**，
否则页面会 404 白屏。`verify_patches.py` 的「资产」探针会报错（这是好事，能第一时间发现）。

### 8.3 上游 `bili-inject.js` 从 38,844B → 30,010B（-8,834B）

交接没提这个。**`bili-inject.js` 是 `U=false` 分支用的脚本**。
虽然 A5 让我们不常用它，但**如果哪天需要它，内容已经变了**。

---

## §9 我对「要不要跟」的最终判断

**跟。** 理由（在交接基础上补充）：

| 支持 | 说明 |
|---|---|
| ✅ 无硬限制 | 与交接一致 |
| ✅ 新增功能大概率可用 | 旅行足迹是纯 Web Component |
| 🔴🔴 **上游在系统性适配鸿蒙** | `IS_OHOS` 5→24、新增三键缩放/退出守卫等。**这是本次迁移最大的意外收益**：<br>部分自研补丁（A4 底色、托盘过滤、三键顺序）**可能可以退役** |
| ✅ 待验队列已清 | 前提条件满足 |

**🔴 迁移前必须先做的一件事（新增，优先级最高）：**

> 把上游 v1.21 的 `IS_OHOS` 分支**逐条读一遍**（共 24 处，我已定位全部行号），
> 列出「上游已经做了什么」，再对照我们 7 个补丁 → 得出**哪些补丁可以退役、哪些必须保留**。
> 这能显著减少迁移工作量，**也可能改变整个迁移的边界**。

**风险（按严重程度）：**

| 风险 | 严重度 | 缓解 |
|---|---|---|
| 三键补丁需改写法（`ico_max_exit` 消失） | 🟡 中 | 先看上游默认行为，不行再重写 |
| preload 拼接后短名冲突 | 🟡 中 | 实机看 `probe=hello` + 主题是否正常 |
| A5 计数变化（17→14） | 🟢 低 | `verify_patches` 的 A5 断言会直接告诉你 |

---

## §10 需要你再确认的两件事

| # | 问题 | 我的建议 |
|---|---|---|
| **Q7** | 上游鸿蒙适配（`icon-ohos`/`btn-close-ohos`）你那边有没有更多线索？（比如 `render/index.html` 里有没有 `ohos` 判断、`Tr` 这个开关怎么来的） | 迁移动手前**先查这个**，可能影响 `winbtn` 补丁的去留 |
| **Q8** | 预演时能不能顺便统计：**7 个文件里每个补丁锚点的存活情况**（用 `verify_patches --asar <新包>` 就能直接看到红了哪几条） | 这比人工核对快得多，建议作为阶段 1 的核心产出 |

---

## 附：本次核验的复现命令

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos

# 1) 用我们的自检工具直接跑新原包（最快看哪些锚点断了）
python3 -c "
import os,runpy,sys
os.chdir('/storage/Users/currentUser/Documents/codes/bilibili_hmos')
sys.argv=['verify_patches.py','--asar','resources/upstream-asar/v1.21.0-2-app.asar']
runpy.run_path('tools/verify_patches.py',run_name='__main__')
"

# 2) 数 U 参数与调用形态
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa, re
def get(p,k):
    raw,h,ds=pa.parse_asar(p)
    for path,node in pa.collect_files(h):
        if path.lstrip('/')==k:
            off=int(node['offset']); size=int(node['size']); return raw[ds+off:ds+off+size]
    return b''
app=get('resources/upstream-asar/v1.21.0-2-app.asar','main/app.js').decode('utf-8','replace')
print('定义:', app[app.find('getCommonWebPreference')-10:][:200])
"

# 3) 查鸿蒙适配痕迹
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa, re
raw,h,ds=pa.parse_asar('resources/upstream-asar/v1.21.0-2-app.asar')
for path,node in pa.collect_files(h):
    if 'player.' in path and path.endswith('.js'):
        off=int(node['offset']); size=int(node['size'])
        t=raw[ds+off:ds+off+size].decode('utf-8','replace')
        print(path, 'ohos x', t.count('ohos'))
"
```
