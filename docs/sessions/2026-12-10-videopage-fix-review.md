# 核验回执：2026-12-10 视频页修复交接

> **核验人**：主对话（upstream 线接手）｜**时间**：2026-12-10 12:3x
> **被核验**：[2026-12-10-videopage-fix-handoff.md](2026-12-10-videopage-fix-handoff.md)
> **核验原则**：不信叙述，只认代码。全部结论用 `tools/patch_asar.py` 权威解析器复跑。
> **总判**：**部分通过，但发现 1 个真回归 + 1 条根因不成立。**

---

## 〇、一句话结论

> **①②③④ 四条自查更正都是对的，两个入口 0 缺失也是真的，67/67 也是真的。**
> **但「根因是 player 外壳与 core.js 版本错配」这条我复跑后不成立** —— 自洽包里的 player 本来就是 v1.21 原版。
> **更严重的是：当前 `4907b5dd` 把 `feat(theme-fix)` / `feat(theme-fix2)` 的 CSS 规则全丢了**，
> 而 `verify_patches` 因为断言只看注释标记，照样报 67/67 通过 —— **假绿**。

---

## 一、先确认「换 so 库」的真实进度：**一步都没开始**

主人问「不知道换 so 到底到什么进度」——我实测了：

| 项 | 实测值 | 判定 |
|---|---|---|
| `electron/libs/arm64-v8a/libelectron.so` | **163,343,192 B，mtime 2026-10-12 18:22** | **还是原来那个** |
| `libadapter.so` | 1,586,024 B（旧包尺寸） | 未换 |
| `libffmpeg.so` | 2,181,528 B（旧包尺寸） | 未换 |
| resfile 的 `icudtl.dat` 等 | 全是 2026-10-12 | 未换 |
| 新包 13 个壳文件（`EtsBridgeAdapter.ets` 等） | **都不存在** | 未合入 |

**⇒ B 线（换运行时）**：结论是 **0% 进度**。`cpf_probe/` 里只有下载好的 v34.8.6 包（348,924,781B），没做任何替换。

**⇒ 当前主线仍跑旧 so（2026-03 停更那份）。**

---

## 二、✅ 交接里对的部分（我复跑确认）

### 2.1 基线状态全部为真

| 项 | 交接说 | 我实测 | |
|---|---|---|---|
| asar md5 | `4907b5dd` | `4907b5dd4c36abb91d60dd3b75c1bc36` | ✅ |
| asar 大小 | 78,561,108 B | 78,561,108 B / 7,848 文件 | ✅ |
| `verify_patches` | 67/67 | **67/67 全过** | ✅ |
| HAP 内 asar | = `4907b5dd` | `verify_hap.py` 确认一致 | ✅ |
| preload 链 | 59,220 + 125,085 = 184,305 | 四条断言全绿（前缀/尾部/还原/磁盘一致） | ✅ |

### 2.2 两个入口自洽 —— 交接这条是真的

用权威解析器复跑：

| 页面 | 引用数 | 缺失 |
|---|---|---|
| `render/index.html` | 23 | **0** ✅ |
| `render/player.html` | 29 | **0** ✅ |

**⇒ 上次「只验 index.html 漏了 player.html」的流程漏洞确实补上了。**

### 2.3 交接 §一 的四条自我更正，全部正确

| 交接说 | 我核实 |
|---|---|
| `data_start = 8 + header_buf_len`（不是 `16+json_len`） | ✅ `patch_asar.py:parse_asar()` 就是这么写的 |
| `data_start` 不必 4 字节对齐 | ✅ 当前包 `2045880`，`%4==0`；上游原版不是 |
| `integrity.hash` 对不上是正常的 | ✅ 合理（Electron 只读 size+offset） |
| 曾误判「整包损坏」 | 可理解，已止损 |

### 2.4 「player 换成 v1.21 原版 + 纯注释」——**这个说法基本属实**

我对比当前包与 v1.21 上游原版：

| 文件 | 当前 | 上游 | 差 | 差在哪 |
|---|---|---|---|---|
| `player.85126c77.js` | 671,386 | 671,323 | **+63** | **纯注释**，尾部与上游**逐字节相同** ✅ |
| `lib/core.js` | 10,098,199 | 10,098,199 | **0** | **完全相同** ✅ |

62 字节注释 = `/* fix(renderlimit v1) reti1 *//* feat(winbtn-v1) ohos-order */`

**⇒ player 外壳与 core.js 内核现在同一版本，这一点交接做对了。**

---

## 三、🔴 问题 1：「根因」这条不成立

交接 §二 说：

> 「我的重建脚本把 `player.85126c77.js` 当成补丁文件覆盖，实际是从 v1.20 的 `player.91b34bf1.js` 改出来的**旧内核配套外壳**」
> **⇒ v1.21 的 core.js + v1.20 的 player 外壳 = 视频起不来**

### 我复跑 `tools/backups/app.asar.selfconsistent`（那个"坏的"自洽包）

| 文件 | selfconsistent | v1.21 上游 | v1.20 上游 |
|---|---|---|---|
| `lib/core.js` | 10,098,199（`45f5fb34`） | 10,098,199（`45f5fb34`）**✓同** | 10,097,755 |
| `player.85126c77.js` | 671,867 | 671,323 | — |
| `player.91b34bf1.js` | **不存在** | — | 639,133 |

**关键**：selfconsistent 包里的 `player.85126c77.js` **开头是 `var Nu=(a,s)=>...`（v1.21 原版开头）**，注释是**内联插在函数体里**的，不是"从 v1.20 改出来的外壳"。

**而且 selfconsistent 与当前 `4907b5dd` 的全包差异只有 2 个文件**：

```
render/assets/player.23a71ce3.css    sc=141277  cur=139815   diff=-1462
render/assets/player.85126c77.js     sc=671867  cur=671386   diff=-481
```

**⇒ 「版本错配」这个根因站不住。** 那个包里的 player 和 core.js 本来就是同一版本（都是 v1.21）。

**⇒ 视频页坏掉的真因还没找到。** 交接 §五 自己也承认「静态验证无法覆盖播放链路」——这次我的结论是：**静态层面两个包几乎等价，所以坏因在运行时，不在这个 CSS/JS 差异里。**

---

## 四、🔴🔴 问题 2：当前包丢失了 `theme-fix` 的真实 CSS 规则

**这是我这轮发现的真回归。**

### 证据

| 包 | `player.23a71ce3.css` 大小 | 含 `bili_fullscreen` 规则 |
|---|---|---|
| v1.21 上游 | 139,739 | 0（本来就没有） |
| **selfconsistent（旧自洽包）** | **141,277** | **5 条** ✅ |
| 老基线 `a3365fcb` | 141,277 | **5 条** ✅ |
| **当前 `4907b5dd`** | **139,815** | **0 条** ❌ |

### 丢了什么

selfconsistent 包 CSS 尾部有**两个我们的真实补丁**（139,739 之后的 1,538 字节）：

```css
/* feat(theme-fix): 全屏/影院模式 letterbox 压黑 */
html.bili_light .bili_app.bili_fullscreen,
html.bili_light .bpx-player-container[data-screen=full] ...
html.bili_light .bili_fullscreen .bpx-player-video-wrap video{background-color:#000!important}

/* feat(theme-fix2): 非全屏 letterbox 也不许白 */
...
```

**当前包只有 76 字节的注释文本**：
```css
/* feat(theme-fix playblack darken *//* feat(theme-fix2 lightdark blackbg */
```

**⇒ 规则全没了，只剩标记。** 用户会看到的症状：**浅色主题下播放页全屏/半屏留白区域重新变白**（正是 2026-10-17 主人反馈过两次的老问题）。

### 为什么 `verify_patches` 没抓到（假绿）

```python
# tools/verify_patches.py:344-345
('render', 'theme-fix 播放页压黑', f_css, regex(f_css, r'feat\(theme-fix', '标记'), ''),
('render', 'theme-fix2 浅色黑底',  f_css, regex(f_css, r'feat\(theme-fix2', '标记'), ''),
```

**断言只要求"标记存在"，不要求"CSS 规则存在"。** 所以只要往文件头塞一行注释就能过 —— 这次就发生了。

**同样的隐患还在**：`winbtn` / `renderlimit` 也是"只看标记"。

---

## 五、修法建议

### 5.1 立刻修：把 CSS 规则补回来

**不要重新发明** —— selfconsistent 包里那份就是对的（用户实测用过、且与老基线 `a3365fcb` 的 141,277B 完全一致）。

```python
# 从 selfconsistent 取回 player.23a71ce3.css，它就是 a3365fcb 里的那份（141,277B）
# 与 v1.21 上游的差异 = 139,739 之后追加的 1,538 字节真实 CSS
```

**判据**：改完后 `player.23a71ce3.css` 应满足
- `bili_fullscreen` 出现 **5 次**
- 大小 **141,277 B**
- md5 与 `a3365fcb` 里那份**相同**

### 5.2 加固 `verify_patches`（防再犯）

把"只看标记"改成"标记 + 规则必须同时存在"：

```python
('render', 'theme-fix 播放页压黑', f_css,
 check(lambda t: 'feat(theme-fix' in t and t.count('bili_fullscreen') >= 5),
 '标记 + 5 条 bili_fullscreen 规则'),
('render', 'theme-fix2 浅色黑底', f_css,
 check(lambda t: 'feat(theme-fix2' in t and 'background-color:#000!important' in t),
 '标记 + 压黑规则'),
```

**原则：断言要断言"行为"，不能断言"我说我做了"。**

### 5.3 加一条入口自洽断言（把这次的流程漏洞固化）

```python
# 断言 render/index.html 与 render/player.html 引用的每个资源都存在于 asar
```

现在这靠人工检查，容易漏。

---

## 六、对交接 §八 四个问题的回答

| Q | 交接说法 | 我的答复 |
|---|---|---|
| **1. 根因是否成立** | 版本错配 | ❌ **不成立**。selfconsistent 里 player 就是 v1.21 原版开头，core.js 也与 v1.21 完全同源。两包静态几乎等价，坏因在运行时 |
| **2. player 用原版+注释有无隐患** | 觉得没问题 | ⚠️ **JS 没问题**（63B 纯注释，尾部与上游逐字节相同）。**但 CSS 出事了** —— 同一个"只加注释"的做法把 1,538B 真实规则丢了。**做法本身可以，但必须有断言兜底** |
| **3. index.html 要不要也换 v1.21 原版** | 问 | **先别换**。现在 `index.2868c994.js` 相对上游只多 253B，且是内联注释（我验证过 `feat(winbtn-v1)` 那段是插在 `u("div",W7,...)` 前面）。**先修 CSS，别一次动两个变量** |
| **4. B 线能否继续** | 倾向并行 | **可以先做「零风险」的第 1 步：NativeContext 接口 diff**（不动代码）。但**换 libs 必须等这版真机验证过** —— 否则出问题分不清是 so 还是 asar |

---

## 七、我建议的下一步顺序

```
1. 【立刻】补回 theme-fix CSS 规则（从 selfconsistent 取，141,277B）
2. 【立刻】加固 verify_patches 断言（标记 + 规则双判）
3. 【然后】重新出包，让主人装机验视频页 + 浅色主题全屏
4. 【并行】做 NativeContext 44→60 的接口 diff（只读，零风险）
5. 【验证通过后】再动 B 线换 libs
```

---

## 八、复跑命令（可自行验证）

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
python3 - <<'EOF'
import sys; sys.path.insert(0,'tools')
from patch_asar import parse_asar, collect_files
p='codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar'
raw,hdr,ds=parse_asar(p)
M={k.lstrip('/'):v for k,v in collect_files(hdr)}
e=M['render/assets/player.23a71ce3.css']; off=ds+int(e['offset'])
t=raw[off:off+e['size']].decode('utf-8','replace')
print('size',e['size'],'bili_fullscreen',t.count('bili_fullscreen'))
# 期望：selfconsistent=141277/5  当前=139815/0
EOF
```

---

*核验人：主对话（upstream 线）｜2026-12-10 12:3x｜结论：1 条根因不成立 + 1 个真回归（theme-fix CSS 丢失）+ verify 假绿*
