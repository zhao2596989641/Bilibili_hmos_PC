# share/reports/ · 单轮专题报告

> **2026-12-07 起**：原来散落在项目根目录的 `REPORT-*.md` 统一收到这里。
> 根目录只留 `README.md` / `NOTICE.md` / `LICENSE` 这类"门面"文件。
>
> **这些报告证据价值最高**——每份都是当轮的现场分析，含日志行号、实测数字、根因推理。
> 做同类问题时**先搜这里**，别从头查。

---

## 按时间倒序

| 报告 | 日期 | 内容 | 对应的 asar |
|---|---|---|---|
| [`REPORT-THREE-2026-12-07.md`](REPORT-THREE-2026-12-07.md) | 12-07 | **三线索同一病因**（guard 重载后新页面又卡、裸页未自愈）→ `fix(guard v15)` | `89a43971` |
| [`REPORT-VERIFY-2026-12-06.md`](REPORT-VERIFY-2026-12-06.md) | 12-06 | 补丁生效验收：fs-exit 8/8 成功；发现 `guardMaxPos<5` 挡死起播卡顿 → `fix(guard v14)` | `5e5c635d` |
| [`REPORT-FSEXITV3-2026-12-05.md`](REPORT-FSEXITV3-2026-12-05.md) | 12-05 | 全屏退出仍不缩窗二次排查 → `fix(fs-exit v3)`（不依赖 ArkTS 通道） | `17f4565d` |
| [`REPORT-GUARDV13-2026-12-05.md`](REPORT-GUARDV13-2026-12-05.md) | 12-05 | 播放线三缺陷 → `fix(guard v13)` + `fix(fs-exit v2)` | `020ec196` |
| [`REPORT-WARMSHOW-2026-12-03.md`](REPORT-WARMSHOW-2026-12-03.md) | 12-03 | 裸播放页误显示自愈 → `fix(warm-show v1)`（**推翻了同日的 boot-stale 推断**） | `f6022c8c` |
| [`REPORT-BOOTSTALE-2026-12-03.md`](REPORT-BOOTSTALE-2026-12-03.md) | 12-03 | 「打开软件先蹦白屏播放页」诊断（无代码改动）。⚠️ 部分结论被同日 WARMSHOW 推翻，看它要知道这点 | — |

## 也在本目录（更早的，从根目录一起迁来）

| 报告 | 日期 | 内容 |
|---|---|---|
| [`../REPORT-UPSTREAM-2026-11-27.md`](../REPORT-UPSTREAM-2026-11-27.md) | 11-27 | 上游 v1.20.0-1 → v1.20.0-3 迁移记录 |
| [`../REPORT-STALL-2026-11-27.md`](../REPORT-STALL-2026-11-27.md) | 11-27 | 播放卡顿根因（**不是网络慢，是 OHOS 解码器僵死**） |
| [`../REPORT-BUGFIX-2026-11-27.md`](../REPORT-BUGFIX-2026-11-27.md) | 11-27 | bug 修复第一轮 |
| [`../REPORT-BUGFIX2-2026-11-27.md`](../REPORT-BUGFIX2-2026-11-27.md) | 11-27 | bug 修复第二轮 |
| [`../REPORT-REVIEW-2026-11-27.md`](../REPORT-REVIEW-2026-11-27.md) | 11-27 | 全篇复核（含托盘图标 42px 定案） |
| [`../REPORT-FSEXIT-2026-11-28.md`](../REPORT-FSEXIT-2026-11-28.md) | 11-28 | 双击退全屏窗口不缩 → `fix(fs-exit v1)` |

---

## 阅读顺序建议

如果你要查**播放卡顿**：
1. `../REPORT-STALL-2026-11-27.md`（根因：解码器僵死）
2. `REPORT-GUARDV13-2026-12-05.md`（自愈机制 v13）
3. `REPORT-VERIFY-2026-12-06.md`（v13 的缺陷 → v14）
4. `REPORT-THREE-2026-12-07.md`（v14 的缺陷 → v15）

如果你要查**全屏退出不缩窗**：
1. `../REPORT-FSEXIT-2026-11-28.md`（v1）
2. `REPORT-FSEXITV3-2026-12-05.md`（v3，最终方案）

如果你要查**白屏/裸播放页**：
1. `REPORT-BOOTSTALE-2026-12-03.md`（最初的（错误）推断）
2. `REPORT-WARMSHOW-2026-12-03.md`（**纠正**，同一晚推翻重来）
3. `REPORT-THREE-2026-12-07.md` §2（warm-show 预算不够的问题）

---

## 规矩

1. **新报告放这里**，不要再放根目录；
2. 命名沿用 `REPORT-<主题>-<YYYY-MM-DD>.md`；
3. 写完在这里加一行索引（含对应 asar md5，方便判断时效）；
4. 报告里的基线数字会过期，**当前值只看 [`../../docs/STATUS.md`](../../docs/STATUS.md)**。

---

## 📌 关于历史文档里的纯文件名引用

`docs/reference/` 和 `docs/history/` 里的**归档文件保持原样不改**（它们是历史快照），
所以它们里面提到 `REPORT-XXX.md` 时用的是**纯文件名**，没带路径。

**要找这些报告时，按下面的位置查**：

| 报告名 | 实际位置 |
|---|---|
| `REPORT-BOOTSTALE-2026-12-03.md` | 本目录 |
| `REPORT-WARMSHOW-2026-12-03.md` | 本目录 |
| `REPORT-GUARDV13-2026-12-05.md` | 本目录 |
| `REPORT-FSEXITV3-2026-12-05.md` | 本目录 |
| `REPORT-VERIFY-2026-12-06.md` | 本目录 |
| `REPORT-THREE-2026-12-07.md` | 本目录 |
| `REPORT-UPSTREAM-2026-11-27.md` | 上一级 `share/` |
| `REPORT-STALL-2026-11-27.md` | 上一级 `share/` |
| `REPORT-BUGFIX-2026-11-27.md` | 上一级 `share/` |
| `REPORT-BUGFIX2-2026-11-27.md` | 上一级 `share/` |
| `REPORT-REVIEW-2026-11-27.md` | 上一级 `share/` |
| `REPORT-FSEXIT-2026-11-28.md` | 上一级 `share/` |

> 归档文件是**只读的历史**：要更正事实请写 `docs/PLAYBOOK.md` 或 `docs/STATUS.md`，
> 不要改 `reference/` / `history/` 里的原件。
