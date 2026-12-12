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
| 12-06 23:0x | 上游跟进 | **diag** | **纠正上一轮错误**：上游最新不是 v1.21.0-1，而是 **v1.21.0-2**（12-05 发布，前端 1.21.0.5282） | `docs/UPSTREAM.md` §二 | 无 |
| 12-06 23:0x | 上游跟进 | **diag** | 下载 v1.21.0-2 纯 asar 包并校验 sha256（`f2f23eb4…` 一致）；解包得 78,392,599B / 7,848 文件 | `.workbuddy/tmp/v1212/`（gitignore） | 无 |
| 12-06 23:0x | 上游跟进 | **diag** | 真实文件级对比：新增 **88** / 删除 **79** / 内容变化 **64**；**7 个补丁载体全部重编译** | 评估报告 §3 | 无 |
| 12-06 23:0x | 上游跟进 | **diag** | 🔴 关键发现：上游把 **`getCommonWebPreference` 改成带参函数**（`U ? "bili-preload.js" : 混淆名`），但**没修"无参拿到错 preload"的 bug**；我们的 A5 要从 17 处改 14 处（6 处无参） | 评估报告 §5.1 / Q1 | 无 |
| 12-06 23:0x | 上游跟进 | **diag** | 🔴 纠正自己的错误理解：我们的 preload **header 不是"上游 preload 前 N 字节"**，而是「上游前 245B + 我们插入的 ~24KB 主题段」；**已实测 245B 插入点在新包完全存活** | 评估报告 §5.3 / Q3 | 无 |
| 12-06 23:0x | 上游跟进 | **diag** | 识别上游 **2 个新功能**：UP主旅行足迹地图（`travel-trace-map`，加密 15KB）、页面缩放提示（`PageScaleTip`） | 评估报告 §4 | 无 |
| 12-06 23:0x | 上游跟进 | **diag** | 用 `verify_patches --asar` 实测新原包：62 项失败 / 2 项通过（**预期**，新原包本就没我们补丁）；工具自动识别新 hash 正常 | 评估报告 §5.5 | 无 |
| 12-06 23:0x | 上游跟进 | docs | 产出**完整迁移评估报告**；UPSTREAM / STATUS / TASKS 同步；**未改任何代码、未换包** | `sessions/2026-12-06-upstream-migration-assessment.md` | 无 |
| 12-07 12:2x | 上游跟进 | **docs** | **废弃并删除 `.workbuddy/`（3.0GB）**：memory 内容已迁 docs，`skills/` 是通用模板（零项目特有）故不留，`tmp/` 里两个上游原包移至 `resources/upstream-asar/` | `.gitignore` 规则同步清理 | 无 |
| 12-07 12:2x | 上游跟进 | docs | 归档唯一有价值的历史文件：`_archive/2026-11/2026-11-05-full.md`（70KB 完整版迁移记录）→ `docs/history/full/`，md5 校验一致 | `docs/history/full/README.md` | 无 |
| 12-07 12:2x | 上游跟进 | **diag** | **逐补丁判定 v1.21.0-2 可迁移性**：7 个补丁**全部可重挂**，未发现鸿蒙硬限制。关键数据：preload 公共前缀 245B / 公共后缀 726B（snippet 拼接点存活）；`main/app.js` 全部核心 API 存活 | 交接文档 §3 | 无 |
| 12-07 12:2x | 上游跟进 | docs | 产出**给 bug 线的迁移交接**：分工方案 + 6 个待核验问题 + 阶段划分（先你核验→我再预演→两人分头迁移） | `sessions/2026-12-07-upstream-migration-handoff.md` | 无 |
| 12-07 12:4x | 上游跟进 | **verify** | 🎉 **最老悬案结案**：主人实机确认「上一集/下一集」**正常可用**（从未实测过，链路悬了 2 个月） | `docs/TASKS.md` T-STALE-01 | 无 |
| 12-07 12:4x | 上游跟进 | **verify** | 主人实机反馈：应用分身**下载目录 + 软件内设置均正常**（userData 路径未逐项确认）；renderLimit、托盘 pixelmap **体感无问题** → 两项降级 | `docs/STATUS.md` §三 | 无 |
| 12-07 12:4x | 上游跟进 | docs | 根目录 6 份 `REPORT-*.md` 收进 `share/reports/` + 建索引；批量修正 20 处引用，**死链清零** | `share/reports/README.md` | 无 |
| 12-07 12:4x | 上游跟进 | docs | PLAYBOOK 新增 §5.0.5「应用分身 userData 在哪看」（三种查法 + 判定标准），备主人以后核对 | `docs/PLAYBOOK.md` §5.0.5 | 无 |
| 12-07 14:4x | 上游跟进 | **diag** | **复核 bug 线回执**：① Q1 语义我判断有误——v1.20 就有 `(U=![])` 参数、`bili-preload.js` 全混淆，v1.21 只是把明文/混淆对调，**A5 照旧全量 `!![]`** ✅ ② 🔴 **IS_OHOS 发现属实**：三版兜底 handler 均无 IS_OHOS、全链路零注入、渲染层 `const{IS_OHOS:mS}=Mr("app/getInitInfo")` 恒 undefined（`b2 as Tr` 导入链实测确认）③ 上游托盘 `IS_OHOS?[]:[退出应用]` 分支实测存在（从未生效）④ ArkTS 无 appkey 硬编码 ✅ | `docs/sessions/2026-12-07-upstream-handoff-reply.md` | 无 |
| 12-07 14:5x | 上游跟进 | **feat** | **`feat(is-ohos v1)`（迁移第 0 步）**：根 `index.js` 兜底 handler 补 `IS_OHOS:!0` + `IS_LINUX:!1` + `platform:"ohos"`（+10B）。⚠️ 实测当前包渲染层 **0 处 ohos 分支** → 改动近零影响；迁 v1.21 后 23 处分支激活，**须单独验证** | `tools/verify_patches.py` +1 断言 | `0ef26f05` (66/66) |
| 12-07 14:5x | 上游跟进 | build | HAP 315,100,685B / 440 条目 / 0 个 `.bak`（备份已移出构建源）；`verify_hap` ✅ 一致 | `electron-default-signed.hap` | — |
| 12-07 14:5x | 上游跟进 | docs | STATUS 基线推到 `0ef26f05`/66 项；待验表加第 0 步；bug 线回执核验结论同步 | `docs/STATUS.md` | — |
| 12-07 23:0x–23:5x | 上游跟进 | **migrate** | 🎉 **上游 v1.21.0-2 迁移完成**（前端 1.20.0.5175 → 1.21.0.5282）：7 个补丁载体全部重落、**0 丢失**，asar `0ef26f05` → **`278f14ef`**（79,226,226B / 7,842 文件），verify **66/66** | `sessions/2026-12-07-migration-done.md` | `278f14ef` |
| 12-07 23:0x | 上游跟进 | migrate | `main/app.js` 手工逐段重落 **16 处**（11 个有标记 + A1~A5 无标记）——实测 `merge3` 对这个 814KB/10行 文件完全失效（15 MISS、5 标记全丢） | 同上 §4.1 | — |
| 12-07 23:0x | 上游跟进 | migrate | `preload` 结构重建：新上游 35,121 + 我方主题段 23,975 + snippet 120,733 = **179,953B**；`tools/preload_header.bin` 61,267→**59,220B** | 同上 §3.4 | — |
| 12-07 23:0x | 上游跟进 | migrate | 三个补丁**改为只留标记**（上游已实现同款）：`winbtn`（IS_OHOS 分支排序）、`renderLimit`（上游移除懒渲染） | 同上 §3.1 | — |
| 12-07 23:0x | 上游跟进 | **fix** | 发现并修复上游 bug：`IS_OHOS` 分支的 `backgroundColor: a0 ? ...` 中 **`a0` 是类名恒真**⇒ 浅色主题会返回深底；我方 `fix(resize-flash)` 追加动态取色覆盖 | 同上 §3.2 | — |
| 12-07 23:4x | 上游跟进 | build | HAP **317,924,613B / 443 条目 / 0 .bak**，`verify_hap` ✅ 一致；**版本号 1.20.0.2101 → 1.21.0.2101**（主人令改） | — | — |
| 12-07 23:5x | 上游跟进 | docs | 更新 `verify_patches.py` 三处断言（A1 语义化 / A2 计数 1→2 / renderlimit 退役分支） | 同上 §5 | — |
| 12-07 20:0x | 上游跟进 | **diag** | 分析 12-07 两份日志（110610 旧版 894 行 / 151437 新版 13.1 万行 + render 78MB）：① ✅ **第 0 步实机通过**（`emit app/getInitInfo`×7、主题/三键未被覆盖）② ✅ **「播放页变小窗」是官方功能**（`isMiniPlayerMode`+`setMiniPlayerBtnsVisible`，608x570 仅 6 秒内 5 次）③ ✅ **卡顿自愈闭环有效**（解码器僵死 94 次/13 簇，真卡死仅 5 次且全部被 guard 同秒救回：nudge→fired→seek_restore）④ 🔴 **观测口径修正**：解码器报错 ≠ 用户卡顿 | `sessions/2026-12-07-log-analysis.md` | 无 |

## 2026-12-05 ~ 12-06 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 12-05 23:19 | bug | fix | `fix(guard v13)` 暂停恢复自愈 + `fix(fs-exit v2)` | `../share/reports/REPORT-GUARDV13-2026-12-05.md` | `020ec196` (61/61) |
| 12-05 23:58 | bug | fix | `fix(fs-exit v3)`：不依赖不确定的 ArkTS 通道，主进程三级复验补发 | `../share/reports/REPORT-FSEXITV3-2026-12-05.md` | `17f4565d` (62/62) |
| 12-06 14:04 | bug | verify+fix | 验收 `17f4565d`：fs-exit 8/8 成功；发现 `guardMaxPos<5` 挡死起播卡顿 → `fix(guard v14)` | `../share/reports/REPORT-VERIFY-2026-12-06.md` | `5e5c635d` (63/63) |

## 2026-12-03 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 12-03 16:55 | bug | diag | `diag(boot-stale-player)`：打开软件蹦白屏播放页 = 遗留隐藏播放窗 + 页面前端已死（无代码改动） | `../share/reports/REPORT-BOOTSTALE-2026-12-03.md` | 无 |
| 12-03 17:48 | bug | fix | `fix(warm-show v1)`：裸播放页误显示自愈（推翻上一份的"页面已死"结论） | `../share/reports/REPORT-WARMSHOW-2026-12-03.md` | `f6022c8c` (58/58) |

## 2026-11-28 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 11-28 22:2x | bug | diag | 核 22:22 日志身份：**该日志里没有全屏动作**（流式抓取 19:19 就断了） | `../share/REPORT-FSEXIT-2026-11-28.md` §1 | 无 |
| 11-28 23:04 | bug | fix | `fix(fs-exit v1)`：preload 监听 fullscreenchange + 主进程留痕 + ArkTS `unMaximize` 自愈校验 | 同上 §3 | `d2857d34` (55/55) |
| 11-28 23:13 | bug | build | HAP 315,043,343B / 440 条目 / 无 `.bak` | 同上 §6 | — |

## 2026-11-27 · 上游迁移 + bug 修复

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 11-27 20:07 | 上游 | migrate | 从 v1.20.0-1 → **v1.20.0-3**（三方合并，7 文件补丁重落；撤掉 `fix(player-core-url)`） | `../share/REPORT-UPSTREAM-2026-11-27.md` | `652ad7c7` (50/50) |
| 11-27 22:04 | bug | fix | 关窗/全屏关窗/托盘/META 等一轮修复 | `../share/REPORT-BUGFIX-2026-11-27.md` | `3150fb1f` (52/52) |
| 11-27 22:06 | perf | diag | 播放卡顿根因：OHOS 解码器僵死（不是网络慢） | `../share/REPORT-STALL-2026-11-27.md` | 无 |
| 11-27 23:23 | bug | fix | 托盘图标 v2/v3 + 菜单去重 + ShareMeta 预热带节流 | `../share/REPORT-REVIEW-2026-11-27.md` | 无（只改 ArkTS） |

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

## 2026-12-07 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 12-07 10:50 | bug 修复 | diag | 分析 `export-20261207-104140`（174,051 行应用 + 94MB render 日志，覆盖 12-06 15:29→12-07 10:41） | 本表下行 | 无 |
| 12-07 11:0x | bug 修复 | diag | **O-01 被实证**：`DequeueOutput failed` 在 app 日志 0 次、**render 日志 102 次**，精确命中 16:13 卡顿时段 | `../share/reports/REPORT-THREE-2026-12-07.md` §1修正 | 无 |
| 12-07 11:0x | bug 修复 | diag | **重大修正**：16:13「播放不出来」真因是 `WiseplayDRM` 解码器僵死；**重载后 4 秒内又僵死**（16:13:34），"重载=唯一解"需重审 | 同上 §6/§7 | 无 |
| 12-07 11:0x | bug 修复 | diag | 10:41 白屏 = 裸页（`player-create: params=null`、`psnap title=undefined&n=527`），render 日志 0 次解码器错误 ⇒ 与解码器无关 | 同上 线索② | 无 |
| 12-07 11:1x | bug 修复 | fix | `fix(guard v15)`：起播卡顿走独立路径（满足即 nudge+return，无效 15s 升 reload）；warm-show 预算 5→20 / 间隔 1s→3s / 确认 2→1 | `../share/reports/REPORT-THREE-2026-12-07.md` §3 | `89a43971` / 65-65 |
| 12-07 11:1x | bug 修复 | verify | 新增 `tools/_test_guardv15.js` 逻辑单测 6 项全过（含慢网/有帧不误伤、延迟 7s 能开火） | `tools/_test_guardv15.js` | 无 |
| 12-07 11:2x | bug 修复 | build | HAP 315,100,705B / 440 条目 / 无 .bak；`verify_hap` 与 `verify_patches` 均通过 | `docs/STATUS.md` §一 | `89a43971` |

### 2026-12-07 · bug 修复对话（续）

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 12-07 12:50 | bug 修复 | verify | 核验上游线交接的 6 个问题（只读实证，未改码）：Q1 计数 17/14 ✅、Q3 的 245B/726B ✅、Q4 旅行足迹纯 WebComponent ✅、Q5 ArkTS 零硬编码 ✅ | [`sessions/2026-12-07-upstream-handoff-reply.md`](sessions/2026-12-07-upstream-handoff-reply.md) | 无 |
| 12-07 13:0x | bug 修复 | diag | 🔴🔴 **交接漏掉的重大发现**：上游 v1.21 **系统性适配鸿蒙**——`IS_OHOS` 5→24 处，新增 `scaleTrafficLight`(三键位置缩放,9)/`bossHideGuardUntil`(3)/`tray-request-quit`(3)/`hasShadow`(3→13)。与我们的 A4、winbtn、托盘补丁**直接重叠** | 同上 §2.2 | 无 |
| 12-07 13:0x | bug 修复 | diag | 🔴 **修正交接误判**：交接称「`getCommonWebPreference` 是上游新改的带参函数」→ 实测 **v1.20 就已有 `U`**，v1.21 只是把默认值写成 `(U = ![])` 并交换了明文/混淆位置。**A5 照旧全量 `!![]` 即可** | 同上 §1.2 | 无 |
| 12-07 13:1x | bug 修复 | diag | 跑阶段 1 预演（回答 Q8）：`verify_patches --asar 新原包` → 65 项里**仅 2 项通过**（APP_HASH_CODE 上游自带、媒体桥 S2），其余为预期红；构建链两项为**假红**（拿新裸 preload 比我们的 header） | 同上 §6.5 | 无 |
| 12-07 13:1x | bug 修复 | diag | 补充交接未提的 3 件事：`media-bridge-snippet.js` **不在 asar 内**（仅磁盘）；`render/` hash 全洗牌需同步改 index.html；上游 `bili-inject.js` 38,844→30,010B | 同上 §8 | 无 |
| 12-07 13:2x | bug 修复 | docs | 回执写毕，结论：**可以跟**，但建议迁移前先做「上游 IS_OHOS 分支逐条对照」，可能让部分补丁退役 | 同上 §9/§10 | 无 |

| 12-07 13:0x | bug 修复 | diag | 🔴🔴 **Q7 自查结论**：`IS_OHOS` 链路全部追通——主进程 `process.platform.match(/(harmony|ohos)/i)` 判定，但 `/index.js` 兜底 `app/getInitInfo` **不含该字段**；全链路（ArkTS/preload/snippet/app.js）**零注入** ⇒ 渲染层 `IS_OHOS` 恒 undefined | [`sessions/2026-12-07-upstream-handoff-reply.md`](sessions/2026-12-07-upstream-handoff-reply.md) §6.6 | 无 |
| 12-07 13:0x | bug 修复 | diag | 🛠 **自我修正**：曾误判「`app/getInitInfo` 是 v1.21 新增」——实测 v1.20/v1.21/我们的包**三版都有**，一字不差。真正疑点是「兜底漏了 IS_OHOS」（原因：曾把 `/index.js`(3.1MB 主入口) 与 `/main/index.js`(285KB) 搞混） | 同上 §6.6 C.1 | 无 |
| 12-07 13:1x | bug 修复 | docs | §10 两反问（Q7 鸿蒙线索 / Q8 预演）**全部自行解决**（主人明确不代传话）；新增 §11 迁移清单 8 步 + §12 总结 | 同上 §10~§12 | 无 |

## 2026-12-08 · bug 修复对话

| 时间 | 线 | 类型 | 做了什么 | 指针 | asar |
|---|---|---|---|---|---|
| 12-08 12:1x | bug 修复 | diag | 分析两份新日志（`export-20261208-120732` 90,014 行 / `export-20261207-151437` 130,946 行），基线 `278f14ef` | [`sessions/2026-12-08-posloss.md`](sessions/2026-12-08-posloss.md) | 无 |
| 12-08 12:1x | bug 修复 | diag | 🔴 **定位真 bug**：音频渲染器崩坏（`PumpSamples failed, callback_ is nullptr`，全量 56 次）导致同一视频 pos 从 **551 秒归零到 0** 并卡 31 秒（22:28 现场） | 同上 §1 | 无 |
| 12-08 12:1x | bug 修复 | diag | 排除 3 类假阳性（paused 30s 节流 / 换视频归零 / 拖进度条），并验证对照组：`seek_restore` 在 guard 重载路径下 3 秒恢复**有效** | 同上 §2.1 | 无 |
| 12-08 12:2x | bug 修复 | fix | `fix(guard v16)` 位置丢失自动续播：检测 pos>30→<2 且非用户 seek/非换视频 → 恢复到健康位置，每视频≤3 次 | 同上 §3 | `a3365fcb` / 67-67 |
| 12-08 12:2x | bug 修复 | verify | 新增 `tools/_test_v16.js` 7 项全过（含用户拖回开头、换视频、小回退不误救） | `tools/_test_v16.js` | 无 |
| 12-08 12:3x | bug 修复 | build | HAP 317,936,133B / 443 条目 / 无 .bak；`verify_hap` 与 `verify_patches` 均通过 | `docs/STATUS.md` §一 | `a3365fcb` |
| 12-08 12:3x | bug 修复 | diag | 排除 `crash`(9次,实为启动参数)、`exceeds the limit`(50次,托盘噪音)、`DequeueOutput`(216次,可恢复瞬时错)、全屏 20:36 那次(三级救场按设计成功) | 同上 §5 | 无 |
| 12-08 13:0x | bug 修复 | diag | 🔴 `libelectron.so` 二进制实测：`.text` 120.4MB / Chromium `132.0.6834.161` / 版本串 `0.0.0-no-git-tag-found` / 依赖 33 个鸿蒙 NDK 库 → **是整套自编译 Electron 运行时，不是薄适配层** | `docs/sessions/2026-12-08-libelectron-alternatives.md` §一 | 无 |
| 12-08 13:1x | bug 修复 | diag | 来源核查：分发者 `5-Super-Rookie-5`(sunshuyu) 最后 push 2026-03-07、仅 9 提交、且以 LFS 指针**转手分发**；真正编译者不明 | 同上 §1.3 | 无 |
| 12-08 13:2x | bug 修复 | diag | 耦合面实测：ArkTS 壳↔so 仅 `NativeContext` **43 方法 + 1 字段 = 44 成员**；前端↔主进程仅 **40 个 IPC 通道**，桥只有 2 个方法 | 同上 §二 | 无 |
| 12-08 13:3x | bug 修复 | diag | ⭐ 找到活跃替代品：`CPF-Electron/Electron`(MIT,54提交,2027路线图) + `Electron_CPF v34.0.2-openharmony`；**Electron 34 = Chromium `132.0.6834`，与我们同线**（官方 releases API 核实）；367MB 预编译包**实测可匿名下载** | 同上 §四、`docs/UPSTREAM.md` §一之二 | 无 |
| 12-08 13:3x | bug 修复 | docs | 更新 `UPSTREAM.md`（补 §一之二 来源真相）、`NOTICE.md`（许可表纠正）、`STATUS.md`（§二之二 待拍板） | 上述三文件 | 无 |
| 12-08 15:5x | 上游跟进 | review | 🔴 **核验 libelectron 交接（不通过·需返工）**：发现 4 条硬伤 —— ①「音频被重写」被推翻（`[AudioStream]` 9 条检查串**旧包全有**）②「B站不是MSE」**判反**（`lib/core.js` 10.1MB 内 dashjs 157 处/MSE 证据齐全，原扫描 `glob('*.js')` 漏了 `lib/` 子目录）③「新包含不含壳」同文档三种说法 ④「v34.8.6 实测数据」本机**全无对应物**不可复现 | [`sessions/2026-12-08-libelectron-handoff-review.md`](sessions/2026-12-08-libelectron-handoff-review.md) | 无 |
| 12-08 15:5x | 上游跟进 | verify | ✅ **复核通过的部分**：结论1 主体（163,343,192B / 导出入 1942-1331 / Chromium `132.0.6834.161`）、结论2（GitHub API `pushed_at 2026-03-07`）、结论4 ⭐（DEPS 与 releases API 双向确认 `132.0.6834.159`）、结论6（NativeContext 44 成员 / 与上游 `27dd60f` **逐字节相同 2776B** / 40 个 IPC 通道逐个吻合）、结论7（16 个 Electron API 计数**全部一致**）、结论10（`a3365fcb` / 67-67） | 同上 §四 | 无 |

---

| 12-08 17:1x | bug 修复 | diag | A 线排查完成：`index.html` 的 10 个「缺失 chunk」是**假警报** —— 本地服务(localhost:3031)做 hash 重写，真机日志 125/125 资源全命中 asar，从未请求旧 hash。已产出 `sessions/2026-12-08-missing-chunks-verdict.md`，技巧进 PLAYBOOK §一之二-2 | `docs/sessions/2026-12-08-missing-chunks-verdict.md` | 无 |
| 12-08 17:1x | bug 修复 | backup | 主人要求备份当前基线包：HAP `electron-default-signed.hap`(317,936,133B, 内 asar=a3365fcb) 已备份到 `tools/backups/electron-default-signed.hap.baseline-a3365fcb` + 桌面 `bilibili-HMOS-基线包-a3365fcb-20261208.hap`，三份 md5 均为 `81ce4ab0` | `docs/STATUS.md` | 无 |
| 12-08 17:4x | 上游跟进 | review | 审查 missing-chunks 结论：结论对但论证有漏洞（132/132 检查区分不了版本）；🔴 查到真相——**真机一直跑 v1.20.0-2，从没装过 v1.21**（日志铁证「当前版本=1.20.0-2」「发现新版本 v1.21.0-2，不打扰用户」+ 真机请求入口 `566f641f`=v1.20）。**而 v1.21 asar 入口 `2868c994` 静态 import 的 10 个 chunk 全缺失，装机必白屏** | [`sessions/2026-12-08-missing-chunks-review.md`](sessions/2026-12-08-missing-chunks-review.md) | 无 |
| 12-08 17:4x | 上游跟进 | correction | 🔴 **自我更正**：上一份核验回执的「硬伤3/4」判错了——我用 `find -xdev` 漏搜 DSH 私有挂载点，实际 v34.8.6 解包产物一直在 `/data/storage/el2/base/haps/entry/files/cpf_probe/`；逐项复跑 **bug 线数据全部属实**（166750776/7669536/2181544/NativeContext 3619B/13新文件全在/5独有全无）。已撤销该两条 | [`sessions/2026-12-08-audio-answer-and-correction.md`](sessions/2026-12-08-audio-answer-and-correction.md) §〇 | 无 |
| 12-08 17:4x | 上游跟进 | diag | 音频根因答复：`callback_` = Chromium `AudioSourceCallback*`（非 NDK 回调），Stop() 清空后定时器/NDK 回调仍跑 → use-after-stop 竞态，**OHOS fork 的 `ohos_audio_output_stream.cc` 结构性缺陷**（补丁史 #587/#742/#1488/#2483/#2484 全是同类）。Linux/Win/Mac/Android 走 Chromium 上游 in-tree 后端（WASAPI/CoreAudio/ALSA/AAudio），OHOS 是 fork 自建。字节级实测 **v34.8.6 仍含 `callback_ is nullptr`，换运行时治不好**；唯一可落地=加固 guard v16 事后救位置/自动 reload | 同上 §一~§四 | 无 |

| 12-08 19:0x | bug 修复 | diag | 🔴 半迁移 bug 坐实：当前 a3365fcb 是「入口 v1.21 / assets v1.20」，入口静态 import 缺 10 chunk；真机一直跑 v1.20 才没白屏。上游 v1.21 原版本身自洽，是我们迁移漏换 assets | `docs/sessions/2026-12-08-halfmigration-fix.md` | 无 |
| 12-08 19:0x | bug 修复 | fix | 生成自洽 asar `tools/backups/app.asar.selfconsistent` (md5 `7f783cf8`)：以 v1.21 上游为基底套 7 补丁，入口 0 缺失 + 67/67 锚点全过。踩坑：ASAR offset 必须累加重算 | 同上 | 待提升主线 |
| 12-08 19:0x | bug 修复 | build | 自洽 asar 提升主线并出包：app.asar=7f783cf8 / HAP 317,268,364B / 内 asar 一致 / 67-67 + 入口 0 缺失；踩坑：第一版重建脚本 offset 未重算致内容错位，已修 | `docs/STATUS.md` §一 | `7f783cf8` |
| 12-08 19:1x | bug 修复 | backup | 自洽包放桌面 `bilibili-HMOS-自洽包-7f783cf8-可用-20261208.hap`(md5 07c4906)，并写 `请先看我-回退包说明.txt` 标注 a3365fcb 是白屏坏版不可回退 | 桌面 | 无 |
| 12-10 11:5x | bug 修复 | diag | 🔴 视频页回归定位：`player.85126c77.js` 是 v1.20 改造的旧外壳，与 v1.21 的 `core.js`(10,098,199) 版本错配 → 视频起不来。另更正我两个错判：data_start 应为 8+header_buf_len（非16+json_len）、不要求4对齐、integrity 不符是正常 | `docs/sessions/2026-12-10-videopage-fix-handoff.md` | 无 |
| 12-10 11:5x | bug 修复 | fix | 修复包 `4907b5dd`：player 外壳/CSS 改回 v1.21 原版+仅补注释标记；67-67 锚点全过；**index.html 23/0 + player.html 29/0 双入口零缺失** | 同上 | `4907b5dd` |
| 12-10 11:5x | bug 修复 | build | HAP 317,270,307B / 11:57 / 内 asar 一致；桌面换新包 `bilibili-HMOS-v1.21修复包-4907b5dd-待验证-20261210.hap`，删除坏包 7f783cf8 | 桌面 | `4907b5dd` |
| 12-10 12:3x | 上游跟进 | review | 🔴 核验 `4907b5dd`（权威解析器复跑）：基线/67-67/preload 链/双入口 0 缺失**全部属实**；但**「根因=player 与 core.js 版本错配」不成立**（selfconsistent 里 core.js 与 player 都已是 v1.21，两包全包差异仅 2 个 player 文件）。**B 线换 so 实测 0% 进度**：libs 与 resfile 全是 2026-10-12 旧文件 | `docs/sessions/2026-12-10-videopage-fix-review.md` | 无 |
| 12-10 12:4x | 上游跟进 | fix | 🔴🔴 **发现并修复真回归**：`4907b5dd` 丢了 `feat(theme-fix)`/`feat(theme-fix2)` 的 **1,538B 真实 CSS 规则**（`bili_fullscreen` 5→0），只剩注释；浅色主题播放页会重新露白。从 selfconsistent 取回（与 a3365fcb 的 md5 同为 `532fde5c`）→ asar **`4e28bbc6`** | `docs/STATUS.md` §二之七 | `4e28bbc6` |
| 12-10 12:4x | 上游跟进 | tool | **加固 `verify_patches` 断言**：theme-fix/theme-fix2 由「只看注释标记」改为「标记+CSS 规则」双判（已验证坏包能抓出、好包通过）；67/67 真绿 | `tools/verify_patches.py` | 无 |
| 12-10 12:4x | 上游跟进 | build | 出包踩坑：`patch_asar.py` 的 `.bak` 留在 resfile 会被打进 HAP（**395MB**），移到 `tools/backups/` 后回到 **317,268,845B**；`verify_hap` 查不出，须 `unzip -l \| grep -c bak`=0。已写进 PLAYBOOK §3.4 | `docs/PLAYBOOK.md` §3.4 | `4e28bbc6` |
| 12-10 12:4x | 上游跟进 | docs | PLAYBOOK 新增 §3.5（断言要断言行为，不能断言"我说我做了"）、§3.6（入口自洽检查要递归三层 + vite 预加载提示数组不能当依赖，否则误报 70 个） | `docs/PLAYBOOK.md` §3.5/§3.6 | 无 |
| 12-10 16:3x | 上游跟进 | migrate | 🔴🔴 **换 so 完成**（主人令：别再修备份包，直接迁移）：`libelectron.so` 163,343,192→**166,750,776**（CPF v34.8.6 / Chromium 132.0.6834.161 同内核）、`libadapter.so`→7,669,536、`libffmpeg.so`→2,181,544、resfile 整套换；`app.asar`/AppScope/5 个独有适配器**未碰**。备份 `tools/backups/so-old-20261210/`(184MB) 可一行回滚 | `docs/sessions/2026-12-10-so-migration.md` | 无 |
| 12-10 16:3x | 上游跟进 | fix | `NativeContext` 44→60：删 `runOtherProcessType`、加 `runArkProcess(entryParams,fdsFrom,fdsTo)`，其余 43 个签名不变。改 `CommonInterface.ts` + 按新包重写 `WebChildProcess.ets`，编译通过 | 同上 | 无 |
| 12-10 16:3x | 上游跟进 | fix | 🔴🔴🔴 **视频页白屏真因**（真机日志铁证）：`uncaughtException ReferenceError: sM is not defined at createOrFocusPlayerWindow` —— 我们的 `fix(player-emit-diag)` 把 `["configService"]["playerWindowReady$"]` 误写成 `[sM(620,"jx(6")]`，`sM` 是别处函数局部别名。播放窗创建抛异常⇒白屏。**该 bug 从 a3365fcb 一路带到 4e28bbc6，四版全中招**，与 player/core.js 版本毫无关系。整段删除恢复上游原样 | 同上 | `5b54c758` |
| 12-10 16:3x | 上游跟进 | tool | 新增断言 `no_undefined_sM`：每处 `sM(` 与最近 `const sM = f` 之间不得跨函数边界。双向验证：修好版 6处/跨域0 ✅；旧坏包 8处/跨域2 ❌ 被抓住 | `tools/verify_patches.py` | 无 |
| 12-10 16:3x | 上游跟进 | build | 出包 **326,838,563B** / 16:32 / 内 so 全是新版 / 内 asar `5b54c758` 一致 / 0 .bak / 67-67。桌面只留「基线回退包 + 本版测试包」，之前放的修复包已清 | `docs/STATUS.md` §一 | `5b54c758` |
| 12-10 17:0x | 上游跟进 | fix | **卡点2** ChildProcess 启动协议换代：`libadapter` 是 `RunArkProcess(entryParams, fdsFrom, fdsTo)`，我们还在用单参 `startChildProcess`。三层全换（ProcessAdapter/ProcessAdapterBind/WebChildProcess）+ `CustomChildProcess.onStart(args)` 透传（原版无参把 args 丢了） | `sessions/2026-12-10-so-migration-handoff.md` §卡点2 | 无 |
| 12-10 17:1x | 上游跟进 | fix | **卡点3** `icu_util.cc(228) Invalid file descriptor` SIGTRAP：反汇编 `InitializeICU`→`PathService::Get(5=DIR_ASSETS)`→`ParseAssetsOHOS`→`GetSwitchValueASCII("assets")`。我们的 `buildArgs()` 把开关当 argv[0]、无默认开关。搬 `CmdArgsHelper`/`CommandLineAdapter`，三个 buildArgs 改用 `buildArgs(uri, relaunchArgs)` | 同上 §卡点3 | 无 |
| 12-10 18:1x | 上游跟进 | fix | **卡点4** SIGABRT：崩溃转储 `NodeHandleXComponentImpl::OnSurfaceCreated+172` → `XComponentManager::OnWidgetAvailable` → `std::__libcpp_verbose_abort`。新 so 走同层渲染，要 NodeContent。搬 5 文件 + 2 路由 + Index 导出 | 同上 §卡点4 | 无 |
| 12-10 18:4x | 上游跟进 | fix | **卡点5** 还是同一 SIGABRT：`getContentPath()` 永远返回 `pages/Index`，NodeHandleWindow **从没被加载**（日志无 aboutToAppear）。改为按 `IsSupportNodeHandleFeature()` 动态选页 | 同上 §卡点5 | 无 |
| 12-10 19:4x | 上游跟进 | fix | **卡点6** 崩溃从 cppcrash 变 **jscrash**（C++ 层已过）：`No matching bindings found for serviceIdentifier: NodeHandleManager`。搬了类没注册 DI。对齐 `CommonModule`（补 `NodeHandleManager` + `PopupWindowManager`） | 同上 §卡点6 | 无 |
| 12-10 19:5x | 上游跟进 | docs | **写交接** `sessions/2026-12-10-so-migration-handoff.md`：6 个卡点全记录、调试铁律（**崩溃先看 cppcrash/jscrash 不看 hilog**）、新包解包位置、回滚命令、主人已表达的不耐烦点。STATUS 加 §二之十一 | 同上 | 无 |

## 维护约定

1. **每轮结束必须追加一行**，哪怕这一天什么也没改成（写 `diag` 或 `docs` 也算）。
2. **asar 列**：改了写新 md5 前 8 位 + verify 项数；没改写"无"。
3. **指针列**：写相对路径，别写绝对路径（换机器会失效）。
4. 一行不超过一句话。写不下 → 开 `sessions/<日期>-<主题>.md`，这里只留指针。
5. 时间精确到分钟即可（`12-06 14:04`），但**日期必须完整**。
| 12-10 19:5x | bug 线 | fix | 🔴🔴🔴 **换 so 后「打开黑屏」根因**：壳没注册 `AppWindow.Bind` / `AppWindow.UnBind`。`NodeHandleWindow.aboutToAppear` 存了 NodeContent，但全仓 `getNodeContent` **零调用点** —— 取的那一侧（上游 `AppWindowAdapter.bind`）我们没搬。⇒ libadapter 拿不到 NodeContent ⇒ surface 建了但没内容 ⇒ 窗口在/JS 全跑完/一帧不画。**日志无任何报错**（warn 在没搬的方法里），最易误判 | `sessions/2026-12-10-black-screen-fix-handoff.md` | 无 |
| 12-10 19:5x | bug 线 | diag | 排除「页面没加载」：`event=csshide`/`splash`→`splashReady broadcast`→`Search page ready!`，路由 `#/page/home/recommends`、标题「哔哩哔哩」、87s 内 `/assets/*` 持续加载。新旧包路径对比：旧 so `XComponentManager::Initialize idStr: browserN:xcomponent` ×5（普通 XComponent），新 so `NodeHandleImpl` ×1 + 该行 ×0（ContentSlot 同层渲染） | 同上 | 无 |
| 12-10 19:5x | bug 线 | fix | 修复 2 文件 +50/-3：`AppWindowAdapter` 注入 `NodeHandleManager` + 补 `bind`/`unbind`；`AppWindowAdapterBind` 注册 `AppWindow.Bind`/`UnBind`（注意 `UnBind` 驼峰 B）。编译 33s 通过，HAP **326,929,196B**/19:56，asar `5b54c758` 未动，67/67 ✅，0 bak | 同上 | `5b54c758` |
| 12-10 19:5x | bug 线 | docs | 扫出上游有/我们缺的 **22 个 JS 绑定**（`SetFocusable`/`SetWindowShadow`/`SetWindowIcon`/`ShiftWindow*`/`ElectronApp.*`×4/`PopupWindow.*`×7/`SystemFloatingWindow.*`×5/`Notification.SetBadgeNumber`/`Print.startPrint`/`SubWindow.ReuseSubWindow`）。**均不影响能否显示，先别补** —— 我们 AppWindowAdapter 1401 行 vs 上游 946 行 | 同上 §四 | 无 |
| 12-12 16:0x | bug 线 | docs | 📋 **全项目完整交接**（主人令：交给 devecocode 全面排查，且「结论只当假设、务必独立复核、欢迎新思路」）：`sessions/2026-12-12-full-project-handoff.md`。含 ①三层架构 ②目录逐层用途+文件放哪 ③规范（git/asar/测量陷阱/探针27个/环境坑）④🔴日志→问题证据映射（音频/解码器僵死/开屏白屏/NodeHandle黑屏/fs-exit）⑤「我们可能判错的6处」⑥构建验证回滚全命令 ⑦外部资源地址。**核心心态：地图不是边界** | `sessions/2026-12-12-full-project-handoff.md` | 无 |
| 12-12 16:0x | bug 线 | diag | 🔴 **交接中发现新问题（12-11 11:48 cppcrash，黑屏修复之后）**：`LastFatalMessage:[OnSurfaceCreated] crash occured on callback` + `NodeHandleXComponentImpl::OnSurfaceCreated()+172` + `XComponentManager::OnWidgetAvailable`，hilog 触发点紧跟 `XComponentManager::Initialize idStr: browser3:subXcomponent`（**子窗口**非主窗）。查到 `WebNodeHandleSubWindow.ets` 有 addNodeContent，但 `SubWindowAdapter`/`SubWindowAdapterBind` **无 getNodeContent/bind 回传链**（与主窗黑屏同型，但上游新包也没有→可能需自己设计）。已写入交接 §4.4 请 devecocode 独立验证 | 同上 §4.4 | 无 |
