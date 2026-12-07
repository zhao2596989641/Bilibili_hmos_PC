# ⛔ 已作废 · 原「执行交接（照做即可）」

> **作废时间**：2026-12-07 23:4x
> **作废原因**：这份把 `main/app.js` 的迁移派给了 bug 对话，**分工错了**。
> 迁移是上游跟进线的职责，代码由上游跟进线自己写。
>
> 🔴 **请勿照本文件执行。**
> **现行版本 → [`2026-12-07-migration-handoff-corrected.md`](2026-12-07-migration-handoff-corrected.md)**
>
> 保留本文件仅作记录。它里面关于 **preload 245B 结构 / render 新 hash / 环境坑 / 红线**
> 的部分仍然正确，但**分工与 `app.js` 的执行方式已变**（实测 merge3 会静默丢 5 个补丁，
> 必须手工逐段重落，不能用三方合并）。

---

## ─── 以下为原始内容（已作废，仅供考古）───

> **发起**：上游跟进对话 · 2026-12-07 23:0x
> **接收**：bug 修复对话
> **状态**：🟢 **前置条件全部满足，可以直接开工**
> **本文件是执行手册**——每一步都有：做什么、跑什么命令、判定标准、出问题怎么办。
> **不需要再讨论方案**，方案已经三方（我 / bug 线 / 主人）确认。

---

## §0 开工前必读（3 分钟）

### 0.1 当前基线

| 项 | 值 |
|---|---|
| asar | **`0ef26f05`**（77,811,569B） |
| 补丁自检 | **66/66** |
| HAP | `315,100,685B` / 2026-12-07 14:52 |
| 版本号 | `1.20.0.2101` / `102002101` |
| 上游原包 | `resources/upstream-asar/v1.21.0-2-app.asar`（78,392,599B） |

### 0.2 环境（每条命令前都要设，很容易忘）

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
export PROJ=/storage/Users/currentUser/Documents/codes/bilibili_hmos
cd $PROJ
unset NODE_OPTIONS
```

> ⚠️ 不设 `HOME` → git 报 `publickey denied`
> ⚠️ 不 unset `NODE_OPTIONS` → 构建/`node --check` 会被沙箱 shim 污染

### 0.3 三条红线（违反就出事）

1. **`main/app.js` 和 `bili-preload.js` 绝对不能同时改**——preload 变了会影响 A5 断言的计数。
2. **每完成一步就跑一次 `verify_patches`**，别攒到最后（它精确告诉你哪条断了）。
3. **构建源目录禁止出现 `.bak`**——`patch_asar.py` 的自动备份会落在 `resources/`，
   不清走会被打进 HAP（曾导致 HAP 从 315MB 涨到 470MB）。

### 0.4 分工（已经定好，不要重新讨论）

| 谁 | 负责文件 | 阶段 |
|---|---|---|
| **我（上游跟进）** | `index.js`、`bili-preload.js` 结构重拼、render 三件搭骨架、`.appkey`/版本对账 | 阶段 A（第 1–2 步 + 第 5 步骨架） |
| **你（bug 线）** | `main/app.js`（A1~A5、fs-exit、dlnotify、mini-stale、player-emit） | 阶段 B（第 3 步），在阶段 A 完成后开始 |
| **两人 + 主人** | A4 / winbtn / 托盘过滤 是否退役 | 阶段 C（第 4 步，需实机证据） |

---

## §1 阶段 A：我做的部分（你只需了解，不用动手）

> 这一段是给你**对进度用的**，做完我会通知你。

| # | 内容 | 完成后状态 |
|---|---|---|
| A-1 | `index.js` 重挂 9 组补丁（托盘/quit-by-close/live-mini/theme/sendKey/openUrl/APP_HASH_CODE/appclone/tray-warn） | `verify_patches` 的 index.js 项转绿 |
| A-2 | preload 重拼：在 **245B** 处插入主题段 + 尾部接 snippet | 构建链 4 条断言绿 |
| A-3 | render 三件搭骨架（新 hash 已确认为 `index.2868c994` / `player.85126c77` / `player.23a71ce3`） | render 项转绿 |

**A 完成后的产物**：一个"半成品 asar"——index.js/preload/render 都是 v1.21 的，
但 `main/app.js` 还是 v1.20 的。**此时 verify 不会全绿**（app.js 那批会红），这是预期的。

---

## §2 阶段 B：**你的活**（`main/app.js`）

> **前提**：等我通知阶段 A 完成，你再开始。
> **为什么**：preload 变了会影响 A5 的计数，同时改会互相干扰。

### B-1 先把新原包的 `main/app.js` 拿出来

```bash
cd $PROJ
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa
raw,hdr,ds = pa.parse_asar('resources/upstream-asar/v1.21.0-2-app.asar')
for path,node in pa.collect_files(hdr):
    if path.lstrip('/')=='main/app.js':
        off=int(node['offset']); size=int(node['size'])
        open('/tmp/app_v1212.js','wb').write(raw[ds+off:ds+off+size])
        print('extracted', size, 'B -> /tmp/app_v1212.js')
"
```

### B-2 三方合并（不是整包替换）

```bash
# A=旧上游原包  B=我们的补丁版  C=新上游原包  →  D=结果
# ⚠️ 第 5 个参数是"文件名标识"，必填（merge3.py:117 取 sys.argv[1:6]）
python3 tools/merge3.py \
  <旧原包的 main/app.js>  <我们当前的 main/app.js>  /tmp/app_v1212.js  /tmp/app_merged.js  main/app.js
```

**A 和 B 怎么取**：

```bash
# A = 旧上游原包（v1.20.0-3）的 main/app.js
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa
raw,hdr,ds = pa.parse_asar('resources/upstream-asar/v1.20.0-3-app.asar')
for path,node in pa.collect_files(hdr):
    if path.lstrip('/')=='main/app.js':
        off=int(node['offset']); size=int(node['size'])
        open('/tmp/app_v1203.js','wb').write(raw[ds+off:ds+off+size])
        print('A extracted', size, 'B -> /tmp/app_v1203.js')
"

# B = 我们当前的构建源（含全部补丁）
cp $PROJ/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app/main/app.js /tmp/app_ours.js
```

### B-3 🔴 防呆检查（**这步比合并本身重要**）

```bash
# 1) 空跑自检：C←A，输出 D 必须与 B 逐字节相同
python3 tools/merge3.py /tmp/app_v1203.js /tmp/app_ours.js /tmp/app_v1203.js /tmp/app_selftest.js main/app.js
cmp /tmp/app_selftest.js /tmp/app_ours.js && echo "✅ 合并器可信" || echo "❌ 合并器有问题，停止"

# 2) 关键：核对 A5 的调用形态
python3 -c "
s=open('/tmp/app_merged.js',encoding='utf-8',errors='replace').read()
import re
total=len(re.findall(r'getCommonWebPreference\"\]', s))
bare=len(re.findall(r'getCommonWebPreference\"\]\s*\(\s*\)', s))
print('总调用:', total, ' 无参:', bare, ' 带参:', total-bare)
print('期望: 总 14 / 无参 0（全部补成 !![]）')
"
```

> 🔴 **A5 是本轮最容易翻车的地方**：v1.20 有 17 处（9 无参），v1.21 只有 **14 处（6 无参）**。
> **照旧数量改会改错。** 必须补到「无参 = 0」。

### B-4 A5 补丁怎么做（bug 线回执已确认方案）

**方案 A（唯一正确方案）：把所有无参调用补成 `(!![])`**

理由（已实测确认）：
- 上游 `getCommonWebPreference(U)` 里 `U` 为假时走 `bili-inject.js`，为真时走 `bili-preload.js`
- **我们的媒体桥 / 主题 / 分享全挂在 `bili-preload.js` 上**
- 那 6 处无参调用分布在 `universalWindow` / `biliPetWindow` / `uploadWindow` / `appLogWindow` / `testWindow`
- **这些窗口同样需要主题补丁**（主题是全局的），只给部分挂会导致那些窗口主题不跟随

```js
// ❌ 不要按窗口区分（会导致部分窗口主题失效）
// ✅ 全部统一成：
this["getCommonWebPreference"](!![])
```

> 如果想让某些窗口不加载我们的 preload（省开销），那是**性能优化话题**，不属于迁移范围。

### B-5 其余补丁按原有逻辑重挂

`main/app.js` 里我们的东西（按 `verify_patches` 的断言逐条对）：

| 断言 | 内容 | 备注 |
|---|---|---|
| A1 | 下载路径 downloads 优先 | 锚点存活 |
| A2 | 下载目录名 `com.bilibili.ohos_electron` | 这是我们加的，原包本来没有 |
| A3 | `window-all-closed` 兜底 | 锚点存活 |
| A4 | 主窗 `backgroundColor` | ⚠️ **上游 v1.21 已有 IS_OHOS 分支做同一件事**，见阶段 C |
| A5 | preload 全量挂载 | 见 B-3/B-4 |
| dlnotify | 下载通知（v2） | 锚点存活 |
| dlnotify | 分身端口 + keepalive | 读 `bridge_port.txt` |
| mini-stale | 冷启动小窗 | 锚点存活 |
| player-emit | 白屏诊断 | 锚点存活 |
| fs-exit v1/v3 | 退全屏留痕 + 三级复验 | 锚点存活 |
| close-owner v2/v3 | 关窗看门狗 | 锚点存活 |

### B-6 语法检查 + 自检

```bash
unset NODE_OPTIONS
node --check /tmp/app_merged.js && echo "✅ 语法通过"

# 写回 asar
cd $PROJ/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources
python3 $PROJ/tools/patch_asar.py app.asar main/app.js /tmp/app_merged.js --dry-run
python3 $PROJ/tools/patch_asar.py app.asar main/app.js /tmp/app_merged.js

# 同步磁盘副本
cp /tmp/app_merged.js $PROJ/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app/main/app.js

# ⚠️ 立刻把自动备份移出构建源！
mv app.asar.bak-* $PROJ/tools/backups/ 2>/dev/null || true

# 跑自检
cd $PROJ
python3 tools/verify_patches.py --expect-md5 <新md5>
```

> ⚠️ **`main/app.js` 是 800KB 单行文件**：`node --check` 会把整行打出来，
> **只看末尾的错误摘要，不要 grep。**

---

## §3 阶段 C：要不要退役三个自研补丁（**需实机证据，不能凭代码推断**）

**前提**：迁移完成、装机跑通之后再做。

| 自研补丁 | 上游 v1.21 是否有 | 判断方法 | 如果退役 |
|---|---|---|---|
| **A4 主窗 backgroundColor** | ✅ 有（`IS_OHOS` 分支，`#17181A`/`#FFFFFF`） | 装包后看**主窗 resize 时是否白闪** | 撤掉我们的，看上游够不够用 |
| **winbtn 三键顺序** | ✅ 有 `scaleTrafficLight`(9处) + `icon-ohos`/`btn-close-ohos` | 装包后看**三键顺序对不对**（应为 最大化｜最小化｜关闭） | 顺序对就撤 |
| **托盘「退出应用」过滤** | ✅ 有 `IS_OHOS ? [] : [退出应用]` | 装包后看**托盘里还有没有「退出应用」** | 没有就撤 |

> 🔴 **这三条必须实机确认后才动**。`IS_OHOS` 现在真的下发了（第 0 步已验收），
> 上游这些分支**第一次真正跑起来**——但从未在真机验证过，可能行为不符预期。

---

## §4 完整执行顺序（照这个走，别跳）

```
阶段 A（我）
  1. index.js 重挂
  2. preload 重拼（245B 插主题段 + 接 snippet）
  3. render 三件骨架
     ↓ 我做 A-1/A-2/A-3 并通知你
阶段 B（你）
  4. main/app.js 三方合并 + A5 补到无参=0
     ↓
阶段 C（两人 + 主人）
  5. 全量 verify_patches 跑到 ≥66 项全绿
  6. 构建 + verify_hap + 装机
  7. 实机判定 A4/winbtn/托盘 是否退役
```

**每步结束都跑**：
```bash
cd $PROJ && python3 tools/verify_patches.py --expect-md5 <当前md5>
```
红的那几条会明确告诉你是哪个文件、哪个补丁——**别猜，看输出**。

---

## §5 常见问题速查

| 症状 | 原因 | 处理 |
|---|---|---|
| `header 是 preload 精确前缀` 红 | preload 重拼位置不对 | 检查是否在 **245B** 处插入主题段 |
| `snippet == preload 尾部` 红 | snippet 没接在尾部 | 拼接顺序必须是 `前245B + 主题段 + 上游剩余 + snippet` |
| A5 断言红（计数不对） | 没补到无参=0 | 重看 B-3 的核对脚本 |
| render 项全红 | hash 没换 | 新 hash：`index.2868c994` / `player.85126c77` / `player.23a71ce3` |
| HAP 突然变大 155MB | `.bak` 被打进去了 | `mv app.asar.bak-* $PROJ/tools/backups/` 后重建 |
| `git` 报 publickey denied | 没设 HOME | `export HOME=/storage/Users/currentUser` |
| `node --check` 报一堆错 | `NODE_OPTIONS` 没清 | `unset NODE_OPTIONS` |
| `merge3.py` 报 IndexError | 少传第 5 个参数 | 必须传文件名标识 |

---

## §6 有问题怎么找我

**不要停下来等**——按下面写，我下次会话直接接着做：

1. 在 `docs/TASKS.md` 加一条带 `[BLOCKED]` 的任务，写清：卡在哪一步、报什么错、你试过什么；
2. 在 `docs/LOGBOOK.md` 加一行（时间 / 线 / 动作 / 一句话 / 指针）；
3. 详细过程写 `docs/sessions/2026-12-0X-migration-<阶段>.md`；
4. `git add -A && git commit && git push gitcode main`（github 不通就只推 gitcode）。

**主人的要求**：问题写进文件，不要靠口头传话。

---

## §7 参考资料（按需查，别全读）

| 文档 | 什么时候看 |
|---|---|
| [`2026-12-07-upstream-handoff-reply.md`](2026-12-07-upstream-handoff-reply.md) | 你之前写的核验回执，§11 是原始清单 |
| [`2026-12-06-upstream-migration-assessment.md`](2026-12-06-upstream-migration-assessment.md) | 完整的文件级差异数据 |
| [`2026-12-07-log-analysis.md`](2026-12-07-log-analysis.md) | 12-07 两份日志分析（含第 0 步验收） |
| [`../PLAYBOOK.md`](../PLAYBOOK.md) | 环境坑 / asar 操作 / 测量陷阱 / 合法探针清单 |
| [`../STATUS.md`](../STATUS.md) | 当前基线（动手前后各改一次） |

---

## §8 一句话总结

**方案已定、数据已核、工具已验证。按 §4 的顺序走，每步跑 verify，别跳步、别同时改 preload 和 app.js。**

我这边的阶段 A 随时可以开始——你收到这份交接后回一句「收到，开工」，我就动手。
