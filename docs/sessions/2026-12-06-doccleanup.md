# 2026-12-06（下午）· docs 大扫除 + 废弃 WorkBuddy 记忆 + 修日志抓取

> **执行**：上游跟进对话
> **主人三项指令**：① 修 `gather-logs.sh` 渲染进程盲区 ② v1.21 先不跟进 ③ 文档过时内容全部修正
> ④ 废弃 WorkBuddy 记忆机制
> **asar 未改动**（仍 `5e5c635d` / 63/63）

---

## §1 修 `gather-logs.sh` → `fix(gather-logs v4)`

### 改了什么

在 `hilog-app.txt` 之后新增两份产出：

| 新文件 | 内容 |
|---|---|
| `hilog-render.txt` | `os_electron:Native_libadapter*` 全量（渲染子进程） |
| `hilog-render-err.txt` | 上者的 E 级 |

并加了一条**主动报警**：出现 `DequeueOutput failed` 就打印
`[!!] 解码器僵死 DequeueOutput failed ×N —— 播放卡顿证据`。

### 为什么另出文件而不是合并

渲染子进程实测 **49 万行**，合并进 `hilog-app.txt` 会把主进程的关键信息（窗口/托盘/桥/fs-exit）
彻底淹没。分开存、`hilog-app.txt` 保持原口径，才是可用性最好的方案。

### 实测验证（用 12-06 那份真实日志跑）

| 项 | 结果 |
|---|---|
| 语法 | `sh -n` 通过 |
| `hilog-app.txt` | 55,248 行（不变） |
| `hilog-render.txt` | **492,769 行** |
| `hilog-render-err.txt` | **261,528 行** |
| `DequeueOutput failed` 命中 | **101**（且与 full 日志、render 日志三方一致） |

### ⚠️ 顺带纠正了我自己上一轮的错误

上一轮我报的是 **115 条**。复核发现 115 = **101 条 `DequeueOutput failed`（E 级，真故障）**
+ **14 条 `DequeueOutputBuffer ... End of stream`（W 级，正常收尾）**。

**教训**：统计故障必须带完整词。只 grep `DequeueOutput` 会把正常的流结束也算进去。
已把这个坑写进 `PLAYBOOK.md`，并已把全部文档里的 115 改成 101。

---

## §2 文档大扫除

### 2.1 先复核了审计结论，纠了 3 条

我先起了一个只读审计找出所有过时内容，但**没有照单全收**，逐条实测后发现审计有误：

| 审计说 | 实测 | 处理 |
|---|---|---|
| `python3 tools/xxx.py` 直跑会失败，必须 runpy | **直跑成功**（rc=0，63/63），4 个工具都正常 | 改为「先直跑，偶发失败再用 runpy」 |
| git 报 `dubious ownership`，safe.directory 缺仓库根 | **没有这个问题**，`git status` 正常 | 不采纳 |
| `.ets` 共 145 个（审计对）／但备份数说 169 | 备份实为 **181 文件 / 6.9GB**，asar 整包 99 份 | 用实测值 |

### 2.2 修掉的过时内容（按文件）

| 文件 | 主要问题 |
|---|---|
| `README.md` | asar `3150fb1f`→`5e5c635d`；52/52→63/63；preload `167,654`→`180,126`；`133 个 .ets`→145；目录树整体重写（加 docs/） |
| `share/README.md` | §二 整段是 11-05 的性能线快照（`3e16c9f9` / 30 项）→ 加过期警告；旧 node 路径；`7811`→`7839`；"唯一状态源"改为"排队入口" |
| `share/HANDOFF-DSH-*.md` | 加"历史快照"横幅；旧 node 路径 |
| `share/HANDOFF-PERF-*.md` | 加横幅（含"git 全部改动未提交"的过时说法） |
| `share/HANDOFF-BUGFIX-*.md` | 加横幅 |
| `tools/README.md` | 55 项→63；`d2857d34`→`5e5c635d`；preload 尺寸；`7811`→`7839`；**merge3 参数从 4 个改为 5 个**（第 5 参必填，否则 IndexError）；gather-logs 章节重写（v4 四份产出） |
| `docs/STATUS.md` | 删掉表格中途插入的重复表头；HEAD 更新；O-01 状态改"已修" |
| `docs/README.md` | runpy 示例的 `sys.argv[0]` 写法（占位 `'x'`）；目录树补 reference/、history/ |
| `docs/UPSTREAM.md` | 旧 node 路径；"全部文档都停在 v1.20"改为"当时" |
| `docs/PLAYBOOK.md` | python3 那条降级；备份数 6.5GB/147 → 6.9GB/181；**preload 拼装路径从 6 层相对路径改为绝对路径**（实测需 8 层，6/7 层都 FileNotFound）；新增 §5.0 硬性约束 |

### 2.3 值得单独说的两条

**① `merge3.py` 的文档错误会直接导致报错**
`tools/README.md` 只写了 4 个参数，但 `merge3.py:117` 是 `sys.argv[1:6]`，**第 5 个 `<文件名>` 必填**。
照着旧文档敲必报 `IndexError`。已修正。

**② preload 拼装的相对路径层数错了**
旧文档写 `../../../../../../tools/preload_header.bin`（6 层）。实测从 `resources/` 到 `tools/`
**需要 8 层**，6 层 7 层都是 FileNotFound。已改为绝对路径 `$PROJ/tools/preload_header.bin`，不再依赖层数。

---

## §3 废弃 WorkBuddy 记忆机制

### 主人理由
> 「workbuddy 的那个记忆机制可以废弃掉了，现在我已经建立了 docs 和 AI 工作的日志体系机制，
> 能基本取代 workbuddy 的记忆机制了，而且那本来也不是你们 dsh 的东西」

### 迁移方案（主人选：内容迁到 docs/，机制废弃）

| 原位置 | 新位置 | 数量 |
|---|---|---|
| `.workbuddy/memory/topics/` | [`docs/reference/`](../reference/) | 17 份 + 索引 |
| `.workbuddy/memory/2026-*.md` | [`docs/history/daily/`](../history/daily/) | 23 份 + 索引 |
| `.workbuddy/memory/MEMORY.md` | 拆解并入 STATUS / PLAYBOOK / reference 索引 | 1 份 |

**全部内容逐字节保留**（已用 md5 逐一校验，0 差异）。
原目录只留 [`README.md`](../../.workbuddy/memory/README.md) 存根，说明去向 + 不许再加文件。

### 迁移时踩的一个小坑

我一开始想给迁过去的 4 份文件加"node 路径已失效"的提示，结果破坏了"逐字节一致"。
**历史档案就该原样归档**——改为把警告写在索引 `reference/README.md` 里，
新增了一条纪律：**要更正事实写 PLAYBOOK/STATUS，不要改 reference/ 里的原文件**。

### MEMORY.md 里抢救出来的知识

有几条只存在于 MEMORY.md、还没进过任何文档，已补进 `PLAYBOOK.md` §5.0：

- **DevEco 26.0.1 约束**：`compileSdkVersion` 必须 `26.0.1`（target 仍 `26.0.0`），否则 hvigor `00303313`
- **系统三键尺寸**：`DecorButtonStyle` 28vp / 间距 12vp / 右距 20vp，`getTitleButtonRect()` = 140vp
- **播控封面**：`mediaImage` 只认本地 uri，必须转 PixelMap

`.workbuddy/tmp/`（2.7GB）**主人决定暂时保留**，不进 git。

---

## §4 本轮未做的事

- **没动 asar**（`5e5c635d` / 63/63 保持不变）
- **没跟进上游 v1.21.0-1**（主人定：先不急）
- **没改任何补丁代码**
- **没碰 log 观察 O-02~O-09 的修复**（等与 bug 线商议）
