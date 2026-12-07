# 交接 · 上游 v1.21.0-2 迁移已完成（待 bug 线复核 + 主人装机）

> **执行**：上游跟进对话 · 2026-12-07 23:5x
> **状态**：✅ **代码迁移完成，66/66 全绿，HAP 已构建**，等复核与装机
> **本次是真正把上游内容合进来了**（前端 1.20.0.5175 → **1.21.0.5282**）

---

## §0 一句话

**上游 v1.21.0-2 已完整迁移**：7 个补丁载体全部重落，**0 丢失**，`verify_patches` **66/66**，
HAP 已构建（版本号升到 `1.21.0.2101`）。请复核后装机走查。

---

## §1 产物（现场可验）

| 项 | 值 |
|---|---|
| **asar md5** | **`278f14ef`**（79,226,226B / **7,842 文件**） |
| 迁移前 | `0ef26f05`（77,811,569B / 7,839 文件） |
| **补丁自检** | ✅ **66/66**（`verify_patches.py --expect-md5 278f14ef`） |
| **HAP** | `electron-default-signed.hap` / **317,924,613B** / 2026-12-07 23:49 / **443 条目 / 0 个 .bak** |
| HAP 内 asar | ✅ 与构建源一致（`verify_hap.py` 已核） |
| **版本号** | `1.21.0.2101` / `versionCode=102102101`（主人令改） |
| 回滚点 | `tools/backups/app.asar.bak-0ef26f05` |

---

## §2 迁移了什么（逐文件）

| 文件 | 新原包 | 迁移后 | 补丁内容 |
|---|---|---|---|
| `index.js` | 3,132,326 | **3,139,131** | 9 组：托盘过滤/quit-by-close/live-mini/getTheme/sendKey/openUrl/APP_HASH_CODE/appclone/tray-warn + **IS_OHOS** |
| `main/app.js` | 884,232 | **893,083** | **16 处**：11 个有标记 + A1~A5 无标记 |
| `main/assets/bili-preload.js` | 35,121 | **179,953** | 上游 35,121 + 我方主题段 23,975 + snippet 120,733 |
| `render/assets/index.2868c994.js` | 529,915 | **530,168** | winbtn（改为标记） |
| `render/assets/player.85126c77.js` | 671,323 | **671,585** | winbtn + renderlimit（改为标记） |
| `render/assets/player.23a71ce3.css` | 139,739 | **141,277** | theme-fix + theme-fix2 |
| `render/index.html` | 18,502 | **19,166** | splash-v4 |
| `render/player.html` | 2,925 | 2,925 | 仅换 hash |
| `package.json` / `.appkey` | — | 上游新版 | 跟随上游 |

---

## §3 🔴 复核重点（**请重点看这 5 条**）

### 3.1 三个补丁「改为只留标记」，因为**上游已实现同款**

| 补丁 | 上游 v1.21 的做法 | 我的处理 |
|---|---|---|
| **winbtn（主窗+播放窗三键顺序）** | 用 `IS_OHOS` 分支实现「最大化｜最小化｜关闭」+ `window-btn-ohos`/`icon-ohos`/`btn-close-ohos` 类 | **只留标记注释**，排序交给上游 |
| **renderLimit（长列表懒渲染）** | **移除了整个懒渲染机制**（`renderLimit` 常量与切片全消失，改 videoList 全量渲染） | **只留退役标记**，根因不复存在 |

> 🔴 **复核要点**：这两条依赖「`IS_OHOS` 真的生效」。第 0 步已把 `IS_OHOS:!0` 下发（已装机验收），
> 但**上游那 23 处 ohos 分支从未在真机跑过**——装机时必须重点看三键顺序对不对。

### 3.2 🔴 `fix(resize-flash)` 覆盖了上游的一个 bug

上游主窗创建里有：

```js
...K["IS_OHOS"] ? {"backgroundColor": a0 ? "#17181A" : "#FFFFFF", "hasShadow": !![]} : {}
```

**`a0` 是类名字符串（`Z = class a0`），恒为真** ⇒ 上游取色永远返回深色 `#17181A`，**浅色主题下主窗会是深色底**。

我的处理：在其后追加动态取色覆盖（后写覆盖前写）：

```js
...((function(){var _e=require("electron");return {"backgroundColor": 
   (_e.nativeTheme.shouldUseDarkColors)?"#17181a":"#ffffff"};})())
```

> 🔴 **复核要点**：装机后请**切浅色主题看主窗底色**是否正确。

### 3.3 A1/A2 改写（下载路径）

上游原本：`try { videos } catch { ~/.bilibili/BiliDownload }`
改成：`try { downloads } catch { try { videos } catch { 回退 } }`
并两处都带目录名 `com.bilibili.ohos_electron`（A2 从 1 处变 2 处，断言已同步）。

> **原因**：A1「downloads 优先」是我们的既定行为（Linux 惯例），不能因为迁移丢掉。

### 3.4 preload 结构重建（最复杂的一处）

我们原 header 不是「上游 preload 的前 N 字节」，而是：

```
header(61,267B) = 上游前245B + 我们的主题段(20,929B) + 上游片段 + 主题段 + 上游剩余
```

**我的重建方法**：把 header 拆成「上游片段」和「我们的插入块」，
在新原包对应的相同语义位置重新插入。

结果：`59,220(新header) + 120,733(snippet) = 179,953`，
`tools/preload_header.bin` 已同步为新的 59,220B。

> 🔴 **复核要点**：装机后看**主题跟随系统是否正常**、**播放窗右上角小太阳是否还在**。

### 3.5 补了一个上游没有的：托盘菜单 10 项

上游托盘只有 4 项（设置/意见反馈/官网/退出应用）。
我们把 10+ 项（播放暂停、小窗播放、静音、首页、动态、历史、稍后再看…）整体搬回，
并保留 OHOS 下的「退出应用」过滤。

---

## §4 我自己踩的坑（写下来免得别人重踩）

### 4.1 🔴 `merge3.py` 对 `main/app.js` 完全不可用

```
15 处 MISS，5 个补丁标记全部丢失（dlnotify/close-owner/fs-exit v1/v3/player-core-url）
```

**根因**：`app.js` 是 **814,130 字符 / 只有 10 行**。`merge3` 靠"按 `;{}>` 和换行切伪行"，
在这种形态下上下文窗口（K=14）完全失效，整个文件被当成 1 个大块。

**⇒ 结论**：这个文件必须**手工逐段重落**。已记入 PLAYBOOK 待办。

### 4.2 块提取必须包含 `catch`

我第一次提取补丁块时只截到 `try{...}`，把后面的 `catch(eON){}` 丢了，
导致 `SyntaxError: Missing catch or finally after try`。

**正确做法**：配平 `}` 后要**向后看是否紧跟 `catch`/`finally`**，一并纳入。

### 4.3 `patch_asar.py` 只能替换、不能新增

render 的三个新 hash 文件在旧 asar 里不存在，
`patch_asar.py` 报 `KeyError: 'index.2868c994.js'`。

**我临时写了 `/tmp/mig121/asar_add.py`** 支持新增文件。
> 📌 建议：把这个能力合并进 `tools/patch_asar.py`（或独立成 `tools/asar_add.py`），否则下次迁移还得重写。

### 4.4 注释里写代码关键词会骗过断言

我在退役注释里写了 `slice(0,renderLimit)`，结果 `verify_patches` 把它当成真实代码匹配到了。

**教训**：写退役/说明注释时，**不要照抄被断言匹配的代码片段原文**。

---

## §5 我改动的工具（**请复核是否符合预期**）

| 文件 | 改动 | 理由 |
|---|---|---|
| `tools/verify_patches.py` | **A1 断言**：从匹配 `else eX = ...` 改为「downloads 出现在 videos 之前」的语义判据 | 上游改写为 `const n = getPath(...)` 形式 |
| 同上 | **A2 断言**：`exact(...,1)` → `exact(...,2)` | A1 两级回退，两处都带目录后缀 |
| 同上 | **renderlimit 断言**：新增「退役」分支（`has_fix && c<=1 && !has_slice` 即通过） | 上游移除懒渲染机制 |
| `tools/preload_header.bin` | 61,267B → **59,220B** | 新 preload 结构 |

> ⚠️ 如果复核认为断言不该放宽，请指出来——我可以把补丁恢复成真正实现而不是只留标记。

---

## §6 装机走查清单（按优先级）

> 共通前提：先 `verify_hap.py --expect-md5 278f14ef` 确认包内 asar。

### P0 · IS_OHOS 首次真正生效（**最重要**）

| 看什么 | 通过 | 不通过说明什么 |
|---|---|---|
| **主窗三键顺序** | 最大化｜最小化｜关闭 | 上游 ohos 分支没生效，需恢复我们的 winbtn 补丁 |
| **播放窗三键顺序** | 同上 | 同上 |
| **三键样式** | 带 `window-btn-ohos` 效果 | — |

### P1 · 主题与视觉

| 看什么 | 通过 |
|---|---|
| 切深/浅色，主窗底色跟随 | ✅ 浅色不该是深底（见 §3.2） |
| 播放页全屏/影院模式上下留白 | 黑色（theme-fix） |
| 非全屏视频区背景 | 黑色（theme-fix2） |
| 启动 splash 深浅色是否闪白 | 不闪 |
| 播放窗右上角小太阳按钮 | 还在 |

### P2 · 功能回归

| 功能 | 判据 |
|---|---|
| 托盘菜单 | 10+ 项都在，OHOS 下**没有**「退出应用」 |
| 托盘「播放/暂停」「静音」 | 点了有效果 |
| 下载路径 | 落到 `~/Download/com.bilibili.ohos_electron` 之类 |
| 关窗不带走主窗 | 关播放窗后主窗还在 |
| 双击退全屏缩窗 | 700ms 内恢复 |
| 起播卡顿自愈 | 卡住时能出 `nudge`/`startup_nudge` |
| **新增：UP主旅行足迹** | 打开能加载（上游新功能） |
| **新增：页面缩放提示** | Ctrl+滚轮缩放时有提示 |

### P3 · 观察

- 播放是否正常（解码器僵死 94 次/13 簇是常态，只有位置冻结才是真卡）
- 无崩溃 / 无启动失败

---

## §7 我的复现命令

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
export PROJ=/storage/Users/currentUser/Documents/codes/bilibili_hmos
cd $PROJ && unset NODE_OPTIONS

# 基线
md5sum codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar
python3 tools/verify_patches.py --expect-md5 278f14ef
python3 tools/verify_hap.py --expect-md5 278f14ef

# 补丁标记完整性（防静默丢失）
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa, re
raw,hdr,ds=pa.parse_asar('codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar')
for p in ['main/app.js','index.js','main/assets/bili-preload.js']:
    for path,node in pa.collect_files(hdr):
        if path.lstrip('/')==p:
            t=raw[ds+int(node['offset']):ds+int(node['offset'])+int(node['size'])].decode('utf-8','replace')
            tags=sorted(set(re.findall(r'(?:fix|feat)\([a-z0-9 .-]+?(?:v[0-9.]+)?\)', t)))
            print(f'{p}: {len(tags)} 种标记')
            for x in tags: print('   ', x, t.count(x))
"
```

---

## §8 下一步

1. **bug 线复核**：§3 的 5 条重点 + §5 的工具改动是否可接受；
2. **主人装机**：§6 的 P0→P2；
3. 若 P0 不通过（三键顺序不对）→ 我恢复 winbtn 真正实现；
4. 若 P1 主窗浅色是深底 → 检查 §3.2 的覆盖是否生效。

---

## §9 遗留

| 项 | 状态 |
|---|---|
| `merge3.py` 对单行大文件不可用 | 已确认，待记入 PLAYBOOK |
| `asar_add.py` 临时脚本在 `/tmp` | 建议并入 tools/ |
| `fix(guard v15)` 起播分支 | 仍无实机样本（迁移一起带过去了） |
| 上游 v1.21 的 23 处 ohos 分支 | 首次真正生效，装机是第一次验证 |
