# LOGBOOK · AI 活动流水账

> **目的**：给"谁在什么时候干了什么"留一条不间断的线。对话丢了、上下文压缩了，
> 看这一页就能知道项目经历过什么、最后一步是谁做的。
>
> **写法**：一行一件事，**只记事件 + 指针**，不写推理（推理写 `sessions/` 或 `REPORT-*.md`）。
> 新的记在上面（倒序），或者接在下面的表格尾部（顺序）——**本文件选顺序追加**，便于按时间读。
>
> **字段**：时间 · 线（谁）· 动作类型 · 一句话 · 产物/证据指针 · asar 变化
>
> 动作类型统一用：`diag`（诊断不改码）· `feat`（新功能）· `fix`（修 bug）· `perf`（性能）·
> `docs`（文档）· `build`（构建）· `verify`（验收）· `migrate`（迁上游）

---

## 2026-12-06 · 上游跟进对话（本对话）

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 11-29 → 12-06 | 上游跟进 | docs | 建立 `docs/` 体系（STATUS/TASKS/LOGBOOK/UPSTREAM/PLAYBOOK/sessions） | `docs/README.md` | 无 |
| 12-06 14:0x | 上游跟进 | verify | 现场复量基线：`5e5c635d` / 63/63 / HAP 内一致 | `docs/STATUS.md` §一 | 无 |
| 12-06 14:1x | 上游跟进 | diag | 分析 `export-20261206-135801`（55,248 行应用日志，覆盖 11:21–13:57） | `docs/sessions/2026-12-06-logreview.md` | 无 |
| 12-06 14:2x | 上游跟进 | diag | **重大发现 O-01**：`gather-logs.sh` 过滤掉渲染子进程（`os_electron:Native_libadapter*`），app 日志 55,248 行 vs 加上模式后 547,696 行；`DequeueOutput failed` 在 app 日志 0 次、full 日志 101 次 | `docs/TASKS.md` O-01 | 无 |
| 12-06 14:2x | 上游跟进 | diag | **重大发现 O-02**：报告里 7 个探针名根本不存在（`stall`/`v11`/`v12`/`share`/`pad-pause`/`boot-stale`/`renderlimit`），合法探针仅 27 个 | `docs/sessions/2026-12-06-logreview.md` §5.5 | 无 |
| 12-06 14:3x | 上游跟进 | docs | 记录日志中 9 条观察（O-01~O-09），**不改代码**，待与 bug 线商议 | `docs/TASKS.md` §三 | 无 |
| 12-06 14:4x | 上游跟进 | docs | 发现上游已发 **v1.21.0-1**（前端 1.21.0.5258），现有文档全部停在 v1.20.0-3 | `docs/UPSTREAM.md` | 无 |
| 12-06 14:5x | 上游跟进 | docs | 根目录 9 份 HANDOFF/REPORT 移入 `share/`（逐字节校验一致，纯归档）；README 基线更新为 `5e5c635d`/63-63 并指向 docs | commit `ab637e5` | 无 |
| 12-06 14:5x | 上游跟进 | docs | `share/README.md` 状态源降级为镜像，指向 `docs/STATUS.md` | commit `e35ec93` | 无 |
| 12-06 14:5x | 上游跟进 | docs | **双端推送成功**：GitHub `45c59af..e35ec93`（补推 5 个历史提交，LFS 311MB）+ GitCode 同步 | 两端 HEAD 均为 `e35ec93` | 无 |
| 12-06 15:0x | 上游跟进 | docs | 补记 LOGBOOK 后提交 `2f6bc60`，双端同步 | HEAD `2f6bc60` | 无 |
| 12-06 15:1x | 上游跟进 | **fix** | **`fix(gather-logs v4)`**：新增 `hilog-render.txt` / `hilog-render-err.txt`，解码器僵死主动报警。实测 render 49.3 万行、E 级 26.1 万行、`DequeueOutput failed` 101 次 | `tools/gather-logs.sh` | 无 |
| 12-06 15:1x | 上游跟进 | docs | 纠正上轮错误：`DequeueOutput` 115 → **101**（115 含 14 条 W 级 `End of stream`），全库改口 | `docs/PLAYBOOK.md` §4.2 | 无 |
| 12-06 15:2x | 上游跟进 | docs | **文档大扫除**：README / share/README / 3 份 HANDOFF / tools/README / docs 内部，共修 20+ 处过时数字与失效命令 | `docs/sessions/2026-12-06-doccleanup.md` | 无 |
| 12-06 15:2x | 上游跟进 | docs | **废弃 WorkBuddy 记忆机制**：topics 17 份 → `docs/reference/`，每日日志 23 份 → `docs/history/daily/`，MEMORY.md 拆解并入 docs，原目录留存根 | 迁移 0 字节差异（md5 校验） | 无 |
| 12-06 15:2x | 上游跟进 | docs | 主人定：**上游 v1.21.0-1 先不跟进** | `docs/STATUS.md` §六 | 无 |

## 2026-12-05 ~ 12-06 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 12-05 23:19 | bug | fix | `fix(guard v13)` 暂停恢复自愈 + `fix(fs-exit v2)` | `REPORT-GUARDV13-2026-12-05.md` | `020ec196` (61/61) |
| 12-05 23:58 | bug | fix | `fix(fs-exit v3)`：不依赖不确定的 ArkTS 通道，主进程三级复验补发 | `REPORT-FSEXITV3-2026-12-05.md` | `17f4565d` (62/62) |
| 12-06 14:04 | bug | verify+fix | 验收 `17f4565d`：fs-exit 8/8 成功；发现 `guardMaxPos<5` 挡死起播卡顿 → `fix(guard v14)` | `REPORT-VERIFY-2026-12-06.md` | `5e5c635d` (63/63) |

## 2026-12-03 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 12-03 16:55 | bug | diag | `diag(boot-stale-player)`：打开软件蹦白屏播放页 = 遗留隐藏播放窗 + 页面前端已死（无代码改动） | `REPORT-BOOTSTALE-2026-12-03.md` | 无 |
| 12-03 17:48 | bug | fix | `fix(warm-show v1)`：裸播放页误显示自愈（推翻上一份的"页面已死"结论） | `REPORT-WARMSHOW-2026-12-03.md` | `f6022c8c` (58/58) |

## 2026-11-28 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 11-28 22:2x | bug | diag | 核 22:22 日志身份：**该日志里没有全屏动作**（流式抓取 19:19 就断了） | `REPORT-FSEXIT-2026-11-28.md` §1 | 无 |
| 11-28 23:04 | bug | fix | `fix(fs-exit v1)`：preload 监听 fullscreenchange + 主进程留痕 + ArkTS `unMaximize` 自愈校验 | 同上 §3 | `d2857d34` (55/55) |
| 11-28 23:13 | bug | build | HAP 315,043,343B / 440 条目 / 无 `.bak` | 同上 §6 | — |

## 2026-11-27 · 上游迁移 + bug 修复

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 11-27 20:07 | 上游 | migrate | 从 v1.20.0-1 → **v1.20.0-3**（三方合并，7 文件补丁重落；撤掉 `fix(player-core-url)`） | `share/REPORT-UPSTREAM-2026-11-27.md` | `652ad7c7` (50/50) |
| 11-27 22:04 | bug | fix | 关窗/全屏关窗/托盘/META 等一轮修复 | `share/REPORT-BUGFIX-2026-11-27.md` | `3150fb1f` (52/52) |
| 11-27 22:06 | perf | diag | 播放卡顿根因：OHOS 解码器僵死（不是网络慢） | `share/REPORT-STALL-2026-11-27.md` | 无 |
| 11-27 23:23 | bug | fix | 托盘图标 v2/v3 + 菜单去重 + ShareMeta 预热带节流 | `share/REPORT-REVIEW-2026-11-27.md` | 无（只改 ArkTS） |

## 2026-11-28 · 交接 + git 初始化

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 11-28 10:58 | perf | docs | `HANDOFF-PERF-2026-11-28.md`（性能线交接，10 节） | 同名文件 | 无 |
| 11-28 11:11 | 基建 | docs | git 初始化并推送两端（初始 commit `a09e388`，1254 文件，LFS 管 asar/libelectron.so） | `share/README.md` 顶部 | 无 |

---

## 更早的历史（2026-10-12 ~ 2026-11-11）

> 这一段没有逐条流水账，只有阶段性记录。**原始素材**在 `.workbuddy/memory/YYYY-MM-DD.md`，
> 结构化的在 `share/HANDOFF-DSH-2026-11-27.md` §12.1 时间线。

| 阶段 | 时间 | 内容 |
|---|---|---|
| 立项 | 10-12 | 接手 27 文件修复 + 三轮审查（n1~n27） |
| 播控/开屏 | 10-13 | 播控转译链 v3→v3.9、开屏五层配色、性能 v10（keep-alive + 长轮询） |
| 断流/HDR | 10-16~17 | 断流 v11 哨兵 / v12 自愈；HDR 结案（无解） |
| 平板 | 10-18 | 801 闪退、返回暂停、小窗 |
| 1.20 迁移 | 11-05 | v1.19.0-3 → v1.20.0-1（7 文件补丁重落、5 处补救、自检工具 `verify_patches.py`） |
| 关窗/白屏/托盘 | 11-06 | 关窗 v3、播放器白屏定案、托盘 12 项、Dock 进度条、三键 |
| 视觉 | 11-08 | 灰白加载罩屏蔽 |
| 分身/广告 | 11-09~11 | 应用分身、首页广告屏蔽 v2 |

---

## 维护约定

1. **每轮结束必须追加一行**，哪怕这一天什么也没改成（写 `diag` 或 `docs` 也算）。
2. **asar 列**：改了写新 md5 前 8 位 + verify 项数；没改写"无"。
3. **指针列**：写相对路径，别写绝对路径（换机器会失效）。
4. 一行不超过一句话。写不下 → 开 `sessions/<日期>-<主题>.md`，这里只留指针。
5. 时间精确到分钟即可（`12-06 14:04`），但**日期必须完整**。
