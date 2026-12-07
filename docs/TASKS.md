# TASKS · 任务台账

> **规则**：
> 1. 一个任务一行，**ID 永不复用**（`T-<日期>-<序号>`）。
> 2. 状态只有四种：`待办` / `在办` / `待验`（代码已落、等实机）/ `完成` / `阻塞` / `搁置`。
> 3. **每个任务必须有"通过判据"**——写不出判据的，说明这是个模糊想法，不该立项。
> 4. 认领时填 owner，并在 [STATUS.md](STATUS.md) §二 登记，避免撞车。
> 5. 完成时填"证据"（日志行 / 命令输出 / 报告 §号）。
>
> 最后更新：**2026-12-06 14:3x**（上游跟进对话）

---

## 一、在办 / 待办（有明确下一步）

| ID | 优先级 | 任务 | owner | 状态 | 通过判据 | 证据 |
|---|---|---|---|---|---|---|
| T-2026-12-06-01 | **P0** | ~~v1.21.0-1 只读预演~~ → **改为 v1.21.0-2**（上游 12-05 又发了新版） | 上游跟进 | ✅ **评估已完成** | 产出"锚点存活率表 + 迁移风险清单" | [`sessions/2026-12-06-upstream-migration-assessment.md`](sessions/2026-12-06-upstream-migration-assessment.md) |
| **T-2026-12-07-01** | **P0** | **bug 线核验迁移交接的 6 个问题**（Q1 preload 选择语义 / Q2 三键图标 / Q3 主题段冲突 / Q4 足迹地图验证 / Q5 appkey / Q6 动手时机） | **bug** | 待办 | 6 个问题逐条给结论 | [`sessions/2026-12-07-upstream-migration-handoff.md`](sessions/2026-12-07-upstream-migration-handoff.md) §7 |
| **T-2026-12-07-02** | **P0** | 🔴 **先清待验队列**（guard v15 / guard v14 / 全屏稳定性 / warm-show）——迁移前必须做，否则出问题分不清是迁移还是补丁 | bug + 主人 | 待办 | 上述项各有明确验收结论 | `STATUS.md` §三 |
| **T-2026-12-06-08** | **P0** | ✅ **迁移 v1.21.0-2 已完成**：7 载体全重落、0 丢失、asar `278f14ef`、66/66、HAP 已构建 | 上游跟进 | ✅ **代码完成** | verify 66/66 + HAP 核验 + 标记零丢失 | [`sessions/2026-12-07-migration-done.md`](sessions/2026-12-07-migration-done.md) |
| **T-2026-12-07-09** | **P0** | 🔴 **主人装机走查 v1.21**：P0 三键顺序（IS_OHOS 首次生效）→ P1 主题/主窗底色 → P2 功能回归 | 主人 | 待办 | 见交接 §6 清单 | 同上 §6 |
| **T-2026-12-07-10** | **P0** | **bug 线复核迁移**：§3 五条重点 + §5 工具改动是否可接受 | bug | 待办 | 复核结论 | 同上 §3/§5 |
| **T-2026-12-07-11** | P1 | `asar_add.py` 临时脚本在 `/tmp`，建议并入 `tools/` | 上游跟进 | 待办 | 工具入仓 | 同上 §4.3 |
| **T-2026-12-07-12** | P1 | `merge3.py` 对单行大文件不可用，记入 PLAYBOOK | 上游跟进 | 待办 | PLAYBOOK 有该条 | 同上 §4.1 |
| **T-2026-12-07-07** | P1 | **bug 线验证迁移结果**（V1 全量自检 / V2 补丁标记完整性 / V3 三补丁退役判定） | bug | 待办（等我通知） | 三项验证全过 | 同上 §2 |
| **T-2026-12-07-08** | P1 | 🔴 **`merge3.py` 在 app.js 上不可靠**（814KB 单行 → 15 处 MISS、5 个补丁标记全丢）——已确认必须手工逐段重落 | 上游跟进 | ✅ 已确认 | 记入 PLAYBOOK 避免再踩 | 同上 §0 |
| **T-2026-12-07-03** | **P0** | ✅ **迁移第 0 步 `feat(is-ohos v1)` 已完成**：根 index.js 补 `IS_OHOS:!0`，asar `0ef26f05` / 66/66，HAP 14:52 已构建 | 上游跟进 | ✅ 完成 | verify_patches +1 断言全绿 | `docs/STATUS.md` §一 |
| **T-2026-12-07-04** | **P0** | **主人装机验证第 0 步** | 主人 | ✅ **已验收（12-07 20:0x）** | ✅ `emit app/getInitInfo` × 7；主题/三键未被覆盖；4 小时无异常 | [`sessions/2026-12-07-log-analysis.md`](sessions/2026-12-07-log-analysis.md) §1 |
| **T-2026-12-07-05** | **P1** | **`fix(guard v15)` 起播分支仍无实机样本**（`startup_nudge=0`） | bug | 待办 | 出现「点开视频卡 0.x 秒」时日志有 `startup_nudge=1` | 同上 §5 |
| **T-2026-12-07-06** | P2 | **解码器僵死观测口径更新**：94 次 `DequeueOutput failed` 里只有 5 次对应真卡死（位置冻结），其余自行恢复 | — | ✅ 已记录 | 判据写入报告 | 同上 §3.4 |
| T-2026-12-06-02 | **P0** | **guard v14 装机验收**：装 12-06 14:04 的 HAP，复现"点开视频卡在 0.x 秒" | bug + 主人 | 待验 | 日志出现 `probe event=guard ... nudge=1`（v13 时被 `guardMaxPos<5` 全挡） | `../share/reports/REPORT-VERIFY-2026-12-06.md` §6 |
| T-2026-12-06-03 | P1 | 全屏退出长期稳定性观察（本次 8/8 一级成功，样本少） | bug | 待验 | 连续 N 天无 `fs-exit-stuck` / 无 `STILL` | `../share/reports/REPORT-VERIFY-2026-12-06.md` §2 |
| T-2026-12-06-04 | P1 | 与 bug 线商议本轮日志发现的问题（见 §三"日志观察"） | 上游跟进 + bug | 待办 | 每条观察有结论：修 / 不修 / 需更多证据 | `docs/sessions/2026-12-06-logreview.md` |
| T-2026-12-06-05 | P2 | `docs/` 体系接入日常：确认各线都开始写 LOGBOOK | 上游跟进 | 在办 | 连续 3 轮每轮都有 LOGBOOK 行 | 本文件 |

## 二、长期悬案（反复立项，需要一次性了结）

| ID | 优先级 | 任务 | owner | 状态 | 通过判据 | 证据 |
|---|---|---|---|---|---|---|
| ~~T-STALE-01~~ | ~~P1~~ | ~~「上一集/下一集」按键注入从未实测~~ | — | ✅ **已验收（2026-12-07）** | 主人实机确认**正常可用** | 主人 2026-12-07 口述 |
| T-STALE-02 | P2 | 应用分身 userData 隔离 | 待认领 | 🔶 **部分验收** | 主人 12-07：**下载目录、软件内单独设置均正常**；`userData` 具体路径主人不知在哪看，**未逐项确认** | 若要彻底确认：两分身各跑 `probe=paths` 比对路径 |
| T-STALE-03 | P2 | renderLimit 长列表定位 | 待认领 | 🟡 **降级** | 主人 12-07：**体感上感觉不出问题** ⇒ 可能本就不是缺陷，或修得够好 | 需一次"长番剧跳第50集"的定向验证才能结案 |
| T-STALE-04 | P2 | 托盘 pixelmap 超限 | 待认领 | 🟡 **降级** | 同上：日志有 `exceeds the limit` 但**主人无体感**（功能正常） | 判断：属日志噪音，非用户可感知缺陷。可降为"观察项" |
| T-STALE-05 | P2 | `main.log` / `renderer.log` 读不到 | 待认领 | 待办 | 这是**排查能力**问题，不是用户功能问题 | `-b` 分支对 `files/logs/` 无权限 |

## 三、日志观察（2026-12-06 导出，**未改代码**，待与 bug 线商议）

> 来源：[sessions/2026-12-06-logreview.md](sessions/2026-12-06-logreview.md)
> **纪律**：本节只记录"看到了什么"，不擅自修。确认后再升级成 §一 的正式任务。
> 该日志对应 asar **`17f4565d`**（非当前基线 `5e5c635d`）。

| 编号 | 观察 | 严重度 | 建议动作 | 状态 |
|---|---|---|---|---|
| **O-01** | **`gather-logs.sh` 过滤器漏掉渲染子进程**：app 日志 55,248 行，加上 `os_electron` 模式后 **547,696 行**（10 倍）。渲染子进程名是 `os_electron:Native_libadapter1`，不含 "bilibili"/"Electron"，被 `gather-logs.sh:139` 的 grep 全部丢弃。后果：`DequeueOutput failed` 在 app 日志 **0 次**、full 日志 **101 次** | 🔴 **最高** | ✅ **已修（`fix(gather-logs v4)`）**：新增 `hilog-render.txt` / `hilog-render-err.txt`，出现僵死会主动报警 | **已修复，待实机验证** |
| **O-02** | **报告口径污染：7 个探针名根本不存在**（`stall`/`v11`/`v12`/`share`/`pad-pause`/`boot-stale`/`renderlimit`，以及 `player-info`/`currentTime`）。合法探针只有 27 个 | 🔴 高 | 固化"合法探针名清单"，禁止把 0 次当失效证据 | 待商议 |
| **O-03** | **`close-watchdog` 无日志埋点**：300ms 看门狗代码存在，接管时一行不打，出事无法取证 | 🟡 中 | 补 1 行埋点 | 待商议 |
| **O-04** | **状态栏 pixelmap 超限 26 次**（`StatusbarManager`，非托盘路径）：几乎每次 `menu refreshed for player state` 都跟一次 | 🟡 中 | 查 `statusBar` 模块是否漏了托盘 v2/v3 的同款修复 | 待商议 |
| **O-05** | `GetBrowserCloseResponse timeout after 250 cycles` 1 次（关 universal 窗后 2.7s 超时） | 🟡 中 | 确认是 `fix(s1)` 正常兜底还是异常 | 待商议 |
| **O-06** | `Failed to move the window. Cause:{"code":1300010} window status:3` 1 次（紧跟在全屏退出后） | 🟢 低 | 历史只有现象无错误码，此码可作 `fs-exit` 参考 | 待商议 |
| **O-07** | `boot-early-show` 开第二窗口时 `t+7929873ms`（2h12m 后仍走 early 分支） | 🟢 低 | 确认 `boot-smooth` 15s 几何锁是否受影响 | 待商议 |
| **O-08** | `1901005` GPU 清理错误本轮**归零**（历史记为"黑盒不可修"） | 🟢 低 | 确认是修好了还是没触发；或从"不可修"移除 | 待商议 |
| **O-09** | 预热裸播放窗（11:21:50 建、11:24:33 才加载真实内容） | ✅ 非问题 | 这是**官方预热设计**，`found`+`hooked` 正常 | 已排除 |

### ✅ 本次确认健康（不必再查）

全屏退出 **8/8 一级成功**（零 retry/stuck/STILL）、媒体桥 5 窗口全正常（`port=23333`）、
`status received` 1,474 次节流正常、广告屏蔽 5 次、隐藏即暂停 4 次、分享接续 37 行、
无 crash / ANR / render process gone / ECONNREFUSED。

## 四、已完成（保留最近 20 条，便于回溯）

| ID | 完成时间 | 任务 | 结果 | 证据 |
|---|---|---|---|---|
| T-2026-12-06-06 | 12-06 14:0x | `fix(guard v14)`：起播卡顿放行（v13 的 `guardMaxPos<5` 挡死 33% 场景） | asar `5e5c635d` / 63/63 | `../share/reports/REPORT-VERIFY-2026-12-06.md` §3 |
| — | 12-05 23:58 | `fix(fs-exit v3)`：全屏退出主进程三级复验补发 | asar `17f4565d` / 62/62 | `../share/reports/REPORT-FSEXITV3-2026-12-05.md` |
| — | 12-05 23:19 | `fix(guard v13)` + `fix(fs-exit v2)` | asar `020ec196` / 61/61 | `../share/reports/REPORT-GUARDV13-2026-12-05.md` |
| — | 12-03 17:48 | `fix(warm-show v1)`：裸播放页误显示自愈 | asar `f6022c8c` / 58/58 | `../share/reports/REPORT-WARMSHOW-2026-12-03.md` |
| — | 12-03 16:55 | `diag(boot-stale-player)`：白屏播放页诊断（无代码改动） | — | `../share/reports/REPORT-BOOTSTALE-2026-12-03.md` |
| — | 11-28 23:04 | `fix(fs-exit v1)`：双击退全屏窗口不缩 | asar `d2857d34` / 55/55 | `../share/REPORT-FSEXIT-2026-11-28.md` |
| — | 11-27 20:07 | 上游 v1.20.0-1 → **v1.20.0-3** 迁移 | asar `652ad7c7` / 50/50 | `../share/REPORT-UPSTREAM-2026-11-27.md` |
| — | 11-11 12:21 | `feat(adblock v2)` 首页广告卡片屏蔽 | 主人实机确认 | `topics/adblock-2026-11-10.md` |
