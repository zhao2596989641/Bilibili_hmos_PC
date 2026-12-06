# ⛔ 本目录已废弃（2026-12-06）

**WorkBuddy 记忆机制不再使用。** 那是 WorkBuddy 对话自己的记忆系统
（`MEMORY.md` 自动注入 + 每日日志 + topics 专题），不是 DSH 的机制，
本项目已改用 `docs/` 体系取代它。

---

## 内容去哪了

| 原位置 | 新位置 |
|---|---|
| `topics/`（17 份专题） | [`docs/reference/`](../../docs/reference/)（带索引 [`README.md`](../../docs/reference/README.md)） |
| `2026-*.md`（23 份每日日志） | [`docs/history/daily/`](../../docs/history/daily/) |
| `MEMORY.md`（长期记忆索引） | 拆解后并入 [`docs/STATUS.md`](../../docs/STATUS.md) / [`docs/PLAYBOOK.md`](../../docs/PLAYBOOK.md) / [`docs/reference/README.md`](../../docs/reference/README.md) |

**全部内容都保留**，只是换了位置、并且**去掉了"自动注入"这套机制**。
里面的基线数字已过期，一律以 [`docs/STATUS.md`](../../docs/STATUS.md) 为准。

---

## 现在怎么记录

| 想记什么 | 写哪里 |
|---|---|
| 当前基线 / 待验 / 阻塞 | [`docs/STATUS.md`](../../docs/STATUS.md) |
| 这一轮做了什么 | [`docs/LOGBOOK.md`](../../docs/LOGBOOK.md)（一行）+ `docs/sessions/`（详细） |
| 任务与验收判据 | [`docs/TASKS.md`](../../docs/TASKS.md) |
| 经验、环境坑、测量陷阱 | [`docs/PLAYBOOK.md`](../../docs/PLAYBOOK.md) |
| 上游版本与迁法 | [`docs/UPSTREAM.md`](../../docs/UPSTREAM.md) |

**不要再往本目录加任何文件。**

---

> `_backup/` 与 `_archive/` 子目录里是旧备份，已 gitignore，按需考古。
> `.workbuddy/tmp/`（2.7GB）是历史构建快照与官方解包物，未纳入 git，
> 主人 2026-12-06 决定**暂时保留**（可能还有回滚/对照价值）。
