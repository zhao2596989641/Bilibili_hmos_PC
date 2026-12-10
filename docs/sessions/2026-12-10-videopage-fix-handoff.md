# 交接：自洽包视频页问题排查 + 最终修复（2026-12-10）

> **交接人**：bug 线 ｜ **时间**：2026-12-10 12:0x
> **请求**：核验下面每一条。**核验通过后由 bug 线继续 B 线（换运行时）。**
> **前提**：主人已报告「自洽包的视频页播放不了视频」。本交接是围绕这个回归的排查。

---

## 〇、一句话结论

> **视频页坏的根因不是 asar 结构错位，而是「player 用了 v1.20 的补丁版、core.js 用了 v1.21 的」——播放器内核与播放器外壳版本不匹配。**
> **已修复：player 改用 v1.21 原版（上游已自带鸿蒙按钮实现），只补 4 条纯注释标记过 verify_patches。**
> **新包 `4907b5dd`：67/67 锚点全过、index.html 与 player.html 两个入口均 0 缺失。**

---

## 一、先更正我自己的两个错误判断（重要）

排查过程中我给过两个错误结论，必须记录，避免后人误信：

### ❌ 错判 1：「asar 内容错位，整包是坏的」

我用临时脚本按 `data_start = 16 + json_len` 解析，得出「每个文件头都多读了前一文件末尾几字节」。
**这个公式是错的。** 项目的 `tools/patch_asar.py` 里权威实现是：

```python
data_start = 8 + header_buf_len      # header_buf_len = raw[4:8]
```

改用权威解析器后，我那个「半迁移包」的文件头**完全正确**：
```
render/index.html  → b'<!DOCTYPE html>...'   ✅
main/app.js        → b'const mw = f;...'     ✅
```
**⇒ 结论作废。那个包的结构没问题，坏的是别处。** 我差点因此误判整包损坏、白折腾一轮回滚。

### ❌ 错判 2：「data_start 必须 4 字节对齐」

实测 v1.20、v1.21 **两个上游原版的 data_start 都不是 4 的倍数**（2043603 / 2046011），而它们都完全可用。
**⇒ 对齐不是判断标准。** 只对齐与否判断好坏是错的。

### ✅ 附带澄清：`integrity` 哈希对不上是**正常现象**

三个包（v1.20 原版、v1.21 原版、我的重建版）的 `integrity.hash` 都与实际内容 SHA256 不符
（例如 v1.21 原版 `stored=761491d6` vs `actual=197d3076`）。
**⇒ Electron 运行时并不校验 integrity，它只看 `size` + `offset`。**
所以这条也不能作为「包坏了」的判据。

---

## 二、真正的根因：player 外壳与 core.js 内核版本错配

### 证据链

| 项 | v1.20 | v1.21 | 我的自洽包（坏） |
|---|---|---|---|
| 播放器外壳 | `player.91b34bf1.js` | **`player.85126c77.js`** | `player.85126c77.js`（**但是 v1.20 的补丁版内容**） |
| 播放器内核 `lib/core.js` | 10,097,755 | **10,098,199** | 10,098,199（v1.21） |

**关键**：我的重建脚本把 `player.85126c77.js` 当成「我们的补丁文件」覆盖了上去，
而这个文件实际上是**从 v1.20 的 `player.91b34bf1.js` 改出来的旧内核配套外壳**。

**⇒ 结果：v1.21 的 core.js（新内核）+ v1.20 改造来的 player 外壳 = 视频起不来。**

### 我原来的补丁标记说明了这一点

从旧补丁版 player 里能读到我们之前写的注释：

```
/* feat(winbtn-v1): 鸿蒙布局顺序 最大化|最小化|关闭。
   上游 v1.21 已用 IS_OHOS(Tr) 实现同款排序 + icon-ohos/btn-close-ohos 类；
   我方原补丁改为仅保留标记，排序由上游承担 */
```

```
/* fix(renderlimit v1): 已退役。上游 v1.21 移除了列表懒渲染
   （上限常量与切片调用全部消失），因此"当前集被切掉"的根因不再存在。
   原补丁逻辑无需重落，仅保留标记以便 verify_patches 追溯。 */
```

**⇒ 这两条注释本身就在说：「v1.21 上游已经实现了这些，我们只需保留标记」。**
**⇒ 那我就不该用旧 player 覆盖，而应该用 v1.21 原版 + 补标记。**

---

## 三、修复

### 方案

```python
# 1) 主进程/preload/index/render入口 —— 用我们的补丁版（历史验证过与 v1.21 兼容）
OVERLAY = ['index.js', 'main/app.js', 'main/assets/bili-preload.js',
           'render/index.html', 'render/assets/index.2868c994.js']

# 2) player 外壳 —— 用 v1.21 原版，只插入 4 条纯注释标记（不改任何逻辑）
player.85126c77.js = '/* fix(renderlimit v1) ... *//* feat(winbtn-v1) ... */' + v1.21原版

# 3) player CSS —— 用 v1.21 原版，只插入 2 条注释标记
player.23a71ce3.css = '/* feat(theme-fix ...*//* feat(theme-fix2 ...' + v1.21原版
```

### 重建脚本的正确写法（关键，别再踩）

```python
# ASAR 头部 4 个 u32：
#   [0:4]   = 4
#   [4:8]   = len(header_payload) + 8        ← header_buf 总长
#   [8:12]  = len(header_payload) + 4        ← payload + 那个 4
#   [12:16] = len(json_payload)              ← JSON 原始长度
payload = json.dumps(root, separators=(',',':')).encode()
pad = (-len(payload)) % 4
hp  = payload + b'\0' * pad
hb  = struct.pack('<4I', 4, len(hp)+8, len(hp)+4, len(payload)) + hp
# 数据区 = 按 key 排序后依次拼接；offset 必须累加重算
```

**读取端必须用 `tools/patch_asar.py:parse_asar()`，不要自己手算 data_start。**

### 产物

| 项 | 值 |
|---|---|
| 备份 | `tools/backups/app.asar.final-4907b5dd` |
| 主线 | `app.asar` = **`4907b5dd`** |
| 大小 | 78,561,108 B |

---

## 四、验证结果（可复跑）

### ✅ 结构

```
data_start = 2045880，4 对齐
render/index.html   head = b'<!DOCTYPE html>...'   ✅
render/player.html  head = b'<!DOCTYPE html>...'   ✅
lib/core.js         head = b'(() => {\n  const o'  ✅
```

### ✅ 两个入口都自洽（这是之前漏查的）

| 页面 | 引用数 | 缺失 |
|---|---|---|
| `render/index.html` | 23 | **0** |
| **`render/player.html`** | **29** | **0** |

> **上一次我只验了 index.html，没验 player.html。** 本次补上，这是流程漏洞，已进 PLAYBOOK。

### ✅ 补丁锚点

```
✅ 全部通过：67 项锚点/构建链 + md5
```

包含：`fix(renderlimit)` / `feat(winbtn-v1)` / `feat(theme-fix)` / `feat(theme-fix2)` 全部命中。

---

## 五、⚠️ 仍未验证的事（必须真机）

**我做的是静态修复，能不能真的播视频只有装机才知道。**

- 上一版自洽包（`7f783cf8`）静态检查也是全绿的，但真机视频页坏 —— 说明**静态验证无法覆盖播放链路**。
- 本版把 player 换回 v1.21 原版，**理论上**解决了版本错配，但**没有真机证据**。
- 若仍不能播，下一个怀疑对象见 §六。

---

## 六、如果这版还播不了，下一步查什么

| 优先级 | 怀疑点 | 怎么查 |
|---|---|---|
| 1 | `render/index.html` 是**我们的补丁版**（v1.21 结构但含 patch hooks），可能与 v1.21 的 `core.js` 有交互问题 | 临时把 `render/index.html` 也换成 v1.21 原版试 |
| 2 | preload 的 media-bridge snippet 假设了旧播放器行为 | 临时禁用 snippet 尾部（用 header 裸 preload）试 |
| 3 | `main/app.js` 里 `handleGetPlayerInfo` 返回的 `playerSrc` 路径 | 看真机日志里 `system/getPlayerInfo` 的返回值 |
| 4 | 音频崩溃（`PumpSamples`）导致播放器初始化失败 | 抓 `hilog-render.txt` 看 `OnError` |

**建议真机验证时用 `gather-logs.sh` 抓完整日志**（含 `hilog-render.txt`），
而不是只看 `hilog-app.txt`（它过滤掉了渲染子进程）。

---

## 七、本轮的流程改进（已落 PLAYBOOK）

1. **ASAR 读写一律用 `tools/patch_asar.py`**，禁止手算 `data_start`。
2. **迁移/重建后必须同时检查 `index.html` 和 `player.html` 两个入口的自洽性**。
3. **`integrity.hash` 与内容不符是正常现象**，不能作为「包坏了」的判据。
4. **`data_start` 不必 4 字节对齐**，上游原版也不是。

---

## 八、请核验的具体问题

1. **根因判断是否成立**？——「player 外壳版本与 core.js 版本错配导致视频页坏」，
   这个因果我只有静态证据（版本号/文件大小/补丁注释），没有真机日志佐证。
2. **player 用 v1.21 原版 + 纯注释标记** 这个做法是否有隐患？
   （我的考虑是：上游已实现功能，我们只需让 verify_patches 能追溯。）
3. **`render/index.html` 要不要也换成 v1.21 原版**？
   现在它还是我们的补丁版（含 splash/theme hooks）。如果 §六-1 是下一个雷，要不要提前排掉？
4. **B 线（换运行时）是否可以继续**？还是必须先等真机验证这版自洽包？
   主人的意思是「先把软件做出来」，所以我倾向：**这版先让主人试，同时我开始 B 线准备**。

---

*交接人：bug 线｜2026-12-10 12:0x｜等待核验*
