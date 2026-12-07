# 交接 · 上游 v1.21.0-2 迁移（**由上游跟进线执行，bug 线只做验证**）

> **发起**：上游跟进对话 · 2026-12-07 23:2x
> **接收**：bug 修复对话
> **分工更正**：⚠️ **迁移是上游跟进线的活，代码由我写。** 之前那份让 bug 线改 `main/app.js` 的交接作废。
> **本文件用途**：说明我会怎么做、做完之后你验证什么。

---

## §0 为什么分工改了

主人指出：**迁移是上游跟进的工作，本来就该我写代码。**

我原来的理由是"bug 线对 `app.js` 更熟"，但实测推翻了这个安排：

### 我实测了 `merge3.py`，它在这个项目上**不可靠**

```
python3 tools/merge3.py <A> <B> <C> <D> main/app.js
→ 15 处 MISS，5 个补丁标记全部丢失：
   feat(dlnotify-v2)    ours=1  merged=0  ❌
   fix(close-owner v3)  ours=2  merged=0  ❌
   fix(fs-exit v1)      ours=1  merged=0  ❌
   fix(fs-exit v3)      ours=2  merged=0  ❌
   fix(player-core-url v1) ours=1 merged=0  ❌
```

**根因**：`app.js` 是 **814,130 字符 / 只有 10 行** 的文件。`merge3` 靠"按 `;{}>` 和换行切伪行"工作，
在这种"整文件几乎一行"的形态下，上下文窗口（K=14）完全失效，整个文件被当成 1 个大块。

**这正是 11-27 那次翻车的翻版**——当时也是这样静默丢掉 5 处补丁，
而且 `node --check` 语法完全合法，抓不到。

**⇒ 结论**：`main/app.js` 的迁移**必须手工逐段做**，不能用 merge3。
这种"要逐段判断上游改了什么、我们补了什么"的工作，**恰恰需要最了解上游差异的人来做**，也就是我。

---

## §1 我的执行计划

### 1.1 目标产物

| 项 | 从 | 到 |
|---|---|---|
| asar | `0ef26f05`（v1.20 + 补丁） | 新的 `v1.21.0-2 + 全部补丁` |
| 前端版本 | 1.20.0.5175 | **1.21.0.5282** |
| verify_patches | 66/66 | **≥66 项全绿** |

### 1.2 五个文件的工作量（我先做只读摸底，再动手）

| # | 文件 | 手段 | 难度 |
|---|---|---|---|
| 1 | `index.js` | 手工重落 9 组补丁（锚点全存活） | 🟢 低 |
| 2 | `bili-preload.js` | 结构重拼：**245B 处插主题段 + 尾部接 snippet** | 🟡 中 |
| 3 | `main/app.js` | 🔴 **手工逐段重落 16 处**（11 个有标记 + 5 个 A1~A5 无标记） | 🔴 高 |
| 4 | `render/index.<hash>.js` | 换 hash + 重落 winbtn/splash | 🟢 低 |
| 5 | `render/player.<hash>.js` + `.css` | 换 hash + 重落 renderLimit/theme-fix | 🟡 中 |

### 1.3 `main/app.js` 的 16 处清单（**这轮要盯的核心**）

11 处有标记的（位置已定位，都是注释形式嵌在单行里）：

| # | 位置 | 标记 | 作用 |
|---|---|---|---|
| 1 | @81641 | `feat(dlnotify-v2)` | 下载进度→系统圆环通知 + 端口不再硬编码 |
| 2 | @236822 | `fix(sysfp-fork-err)` | 鸿蒙 execPath 无效导致 fork ENOENT（实测 124 次） |
| 3 | @349067 | `fix(player-core-url v1)` | ⚠️ 已撤除的绕行，只需保留注释说明 |
| 4 | @400049 | `fix(close-owner v3)` | 非主窗才退全屏 |
| 5 | @401381 | `fix(close-owner v3)` | 主窗已 uncatch 时尊重页面决定 |
| 6 | @401548 | `fix(close-watchdog-pause)` | 看门狗接管时先暂停 video |
| 7 | @447863 | `fix(resize-flash)` | 主窗 backgroundColor（**A4 同源**） |
| 8 | @451960 | `fix(player-emit-diag)` | 白屏现场诊断 |
| 9 | @692752 | `fix(fs-exit v1)` | setFullScreen 前后留痕 |
| 10 | @693204 | `fix(fs-exit v3)` | 三级复验 |
| 11 | @693471 | `fix(fs-exit v3)` | 2.6s 仍全屏则强制还原窗口 |

5 处**无标记**的（最危险——`grep fix(` 找不到）：

| # | 内容 | 旧原包 A | 我们 B | 新原包 C | 我要做的 |
|---|---|---|---|---|---|
| A1 | 下载路径 downloads 优先 | 1 | 1 | 1 | 核对内容是否已被上游实现 |
| A2 | 目录名 `com.bilibili.ohos_electron` | **0** | **1** | **0** | **必须重新插入** |
| A3 | `window-all-closed` 兜底 | 1 | 1 | 1 | 核对内容 |
| A4 | 主窗 `backgroundColor` | 2 | **4** | **4** | ⚠️ 上游 v1.21 已自带 2 处，**可能不用补了** |
| A5 | preload 全量挂载 `(!![])` | 18 | 18 | **15** | **补到无参=0**（v1.20 有 9 处无参，v1.21 有 6 处） |

> 🔴 **A2 和 A5 是必做项**，A4 可能可以省（等实机确认上游够用）。

### 1.4 关键防呆（我会做的检查）

```bash
# 每个文件改完，检查补丁标记数不能少
python3 -c "
import re
b=open('<我们的旧版>').read(); d=open('<新版>').read()
tags=sorted(set(re.findall(r'(?:fix|feat)\([a-z0-9 .-]+?(?:v[0-9.]+)?\)', b)))
for t in tags:
    if d.count(t) < b.count(t): print('❌ 丢失:', t)
"
```

> **教训（11-27）**：不看 MISS 数，看**每个补丁标记的出现次数**。
> 空跑自检 + 逐标记计数，两个都要做。

### 1.5 时间预估

约 **1–2 个工作日**（`main/app.js` 占大头，16 处要逐段核对语义边界）。

---

## §2 你（bug 线）要做的验证

> **我不需要你写代码**，只需要你在我做完后验证以下几项。

### 2.1 等我的通知

我会在 `docs/LOGBOOK.md` 和 `docs/STATUS.md` 写"迁移完成，待验证"，
并把新 asar md5 告诉你。**在那之前你不用动。**

### 2.2 你要验的三件事

#### V1. 全量自检通过（最重要）

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos

python3 tools/verify_patches.py --expect-md5 <我给的新md5>
# 期望：≥66 项全绿
```

**如果红了**：把红的条目发我（它会明确说是哪个文件哪个补丁）。

#### V2. 补丁标记完整性（防静默丢失）

```bash
# 对比迁移前后的补丁标记数量，任何一个变少都是丢补丁
python3 -c "
import sys; sys.path.insert(0,'tools')
import patch_asar as pa

def getfiles(p):
    raw,hdr,ds = pa.parse_asar(p)
    out={}
    for path,node in pa.collect_files(hdr):
        k=path.lstrip('/')
        if k in ('main/app.js','index.js','main/assets/bili-preload.js'):
            off=int(node['offset']); size=int(node['size'])
            out[k]=raw[ds+off:ds+off+size].decode('utf-8','replace')
    return out

old=getfiles('tools/backups/app.asar.bak-0ef26f05')  # 迁移前
new=getfiles('codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar')

import re
for f in old:
    tags=set(re.findall(r'(?:fix|feat)\([a-z0-9 .-]+?(?:v[0-9.]+)?\)', old[f]))
    miss=[t for t in tags if new.get(f,'').count(t) < old[f].count(t)]
    print(f'{f}: 标记 {len(tags)} 种, 丢失 {len(miss)}')
    for t in miss: print('   ❌', t)
"
```

#### V3. 实机判定三个自研补丁能否退役

迁移装机后，看这三项（**必须实机，不能凭代码推断**）：

| 自研补丁 | 看什么 | 通过（可退役） |
|---|---|---|
| **A4 主窗 backgroundColor** | 主窗 resize/还原时**是否白闪** | 不白闪 → 可撤我们的 |
| **winbtn 三键顺序** | 三键是否 `最大化｜最小化｜关闭` | 顺序对 → 可撤我们的 |
| **托盘「退出应用」过滤** | 托盘里**还有没有**「退出应用」 | 没了 → 可撤我们的 |

> 依据：第 0 步已把 `IS_OHOS` 真正下发了（12-07 实机验收通过），
> 上游这些分支**第一次真正生效**——但从未在真机跑过，所以必须实机看。

---

## §3 风险与应对

| 风险 | 可能表现 | 我的应对 |
|---|---|---|
| **`app.js` 补丁静默丢失** | `verify` 绿但功能没了 | 逐标记计数（§2.2 V2）+ 16 处逐段人工核对 |
| **preload 拼接位置错** | 主题丢失 / 媒体桥失效 | 必须先验证 245B 插入点，再看构建链 4 条断言 |
| **A5 计数搞错** | 部分窗口主题不跟随 | 补到「无参 = 0」再用脚本核对 |
| **`.bak` 混进 HAP** | HAP 从 315MB 涨到 470MB | patch 后立刻 `mv app.asar.bak-* tools/backups/` |
| **上游 23 处 ohos 分支首次生效** | 三键样式/阴影行为不符预期 | 单独装机走查（§2.2 V3） |

---

## §4 我会同步更新的文档

每完成一个文件，我都会更新：

| 文档 | 更新内容 |
|---|---|
| `docs/STATUS.md` | 基线 md5、verify 项数、HAP、待验项 |
| `docs/LOGBOOK.md` | 一行一条（做了什么 + 产物） |
| `docs/sessions/` | 迁移过程细节（遇到的坑） |
| `docs/PLAYBOOK.md` | 新踩的坑 |

**全程 git 提交 + 双端推送**（gitcode 优先，github 不通就跳过）。

---

## §5 一句话

**迁移我来做，你做验证。** 之前那份让你写 `main/app.js` 的交接作废——
实测证明 `merge3` 在这个单行巨型文件上会静默丢 5 个补丁，这种活必须由最熟上游差异的人手工做。

我做完会通知你，届时你跑 §2.2 的 V1/V2 两条命令 + V3 的实机三项即可。
