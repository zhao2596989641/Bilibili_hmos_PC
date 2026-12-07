# docs/ · 项目文档中枢

> **本目录是"对话会丢、上下文会压缩"这个现实的对策。**
> 任何 AI 对话（或人）接手时，**先读 `STATUS.md`，再读本文件的工作流，然后才动手**。
> 建目录时间：2026-12-06（上游跟进对话）。

---

## 一、为什么有这个目录

这个项目跑了两个多月，四条对话线并行，踩过的最大坑不是技术，是**信息**：

- 文档基线互相打架过三次（README 写 `3150fb1f`，HANDOFF 写 `005f9656`，upstream-handoff 写 `652ad7c7`，实际是别的）；
- 对话上下文一丢，就得从头 audit 一遍，一轮白干；
- 同一个测量陷阱被不同对话重复踩（`status received` 的 5 秒节流被当成卡顿）；
- 已确认"不可修"的黑盒项被反复立项。

所以立规矩：**状态写进文件，不靠对话记忆；每轮结束必须落盘 + 进 git。**

---

## 二、文件职责（每个文件只有一个职责，禁止越界）

| 文件 | 唯一职责 | 谁改 | 多久改 |
|---|---|---|---|
| **[STATUS.md](STATUS.md)** | **当前状态的唯一真相源**：基线 md5 / HAP / 验证进度 / 在办 / 阻塞 | 动过 asar 的人 | **每次动手前后各一次** |
| **[TASKS.md](TASKS.md)** | 任务台账：ID / 优先级 / 状态 / owner / 验收判据 | 任务 owner | 接任务、交任务时 |
| **[LOGBOOK.md](LOGBOOK.md)** | **AI 活动流水账**：谁、什么时候、做了什么、产物、证据 | 每个对话自己追加 | 每轮结束 |
| **[UPSTREAM.md](UPSTREAM.md)** | 上游跟进：版本表 / 差距 / 迁移 SOP / 待决 | 上游跟进对话 | 查一次上游改一次 |
| **[PLAYBOOK.md](PLAYBOOK.md)** | 可复用经验：命令 / 环境坑 / 纪律 / 陷阱 | 任何人踩到新坑就加 | 随时 |
| **[sessions/](sessions/)** | 单轮详细过程（比 LOGBOOK 细，比 REPORT 粗） | 该轮执行者 | 每轮一个文件 |
| `docs/history/` | 历史长文快照（HANDOFF / REPORT），只读归档 | 基本不动 | 归档时 |

**禁止事项**：
- 禁止在 `STATUS.md` 里写过程分析 → 写 `sessions/` 或 REPORT；
- 禁止在 `LOGBOOK.md` 里写长篇推理 → 写 `sessions/` 或 REPORT，LOGBOOK 只放"事件 + 指针"；
- 禁止多份文件同时声称"当前基线是 X"。**只有 `STATUS.md` 有这个权力。**

---

## 三、接手清单（新对话 / 压缩上下文后 / 隔了几天回来）

按顺序做，不要跳：

1. **读 [STATUS.md](STATUS.md)** —— 拿到当前 asar md5、HAP、在办任务、阻塞项。
2. **核对现实与文档是否一致**（文档会撒谎，命令不会）：
   ```bash
   export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
   export HOME=/storage/Users/currentUser          # 不设会 SSH publickey denied
   cd /storage/Users/currentUser/Documents/codes/bilibili_hmos

   md5sum codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar
   git log --oneline -5
   git status --short --branch
   ```
   与 `STATUS.md` 不符 → **先改文档，再做事**，并在 LOGBOOK 记一笔"发现漂移"。
3. **跑基线自检**：
   ```bash
   export PROJ=/storage/Users/currentUser/Documents/codes/bilibili_hmos
   cd $PROJ
   MD5=$(grep -o '`[0-9a-f]\{8\}`' docs/STATUS.md | head -1 | tr -d '`')

   python3 tools/verify_patches.py --expect-md5 "$MD5"    # 期望 63/63
   python3 tools/verify_hap.py --expect-md5 "$MD5"        # 期望包内 asar 一致
   ```
   > 若报「python3：桥调用失败」（偶发），用 runpy 变通 —— 注意 `sys.argv[0]` 放占位 `'x'`，
   > 别把脚本名塞进去（会被 argparse 当位置参数）：
   > ```bash
   > python3 -c "import os,runpy,sys; os.chdir('$PROJ'); sys.argv=['x','--expect-md5','$MD5']; runpy.run_path('tools/verify_patches.py', run_name='__main__')"
   > ```

   不绿 → **停在原地**，先查是不是有人改到一半。
4. **读 [TASKS.md](TASKS.md)** 找属于自己的那一条；没派活就问主人，别自选。
5. **读 [PLAYBOOK.md](PLAYBOOK.md)** 的"红线"和"环境坑"两节（不读会重复踩）。

---

## 四、一轮工作的标准动作

```
开始 ─┬─ 读 STATUS.md / TASKS.md
      ├─ 核对 md5 + verify_patches 绿
      └─ 在 STATUS.md「在办」写：线名 + 目标 + 预计动的文件
         ↓
     干活（改代码/分析日志/迁上游）
         ↓
     跑全部自检（verify_patches / node --check / verify_hap）
         ↓
结束 ─┬─ 在 TASKS.md 更新任务状态与验收判据
      ├─ 在 LOGBOOK.md 追加一行事件
      ├─ 在 sessions/<日期>-<线>.md 写过程与结论
      ├─ 更新 STATUS.md（基线变了就改，没变就改「上一轮动作」）
      └─ git add -A && git commit && push（见下文推送纪律）
```

---

## 五、git 推送纪律

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser

git add -A
git commit -m "<类型>(<标签>): <一句话>（asar <md5前8>）"
git push github main      # 连不上就跳过，别卡住
git push gitcode main     # gitcode 是兜底，优先保证它能上去
```

- **提交信息必须带 asar md5 前 8 位**（没有改动 asar 就写"无 asar 改动"）；
- `app.asar` / `libelectron.so` 走 **Git LFS**，推送会传几十 MB，慢是正常；
- `github` 的 SSH 从本机有过不通的历史（12-03 记录过 22 端口超时），**不通就只推 gitcode**，下次补推；
- **禁止** `git checkout -- .` / `reset --hard` / `clean -fd`：这个仓库没有别的备份，ArkTS 两个月的改动只存在于工作区。

---

## 六、文档耐久性规则

1. **数字必须可复现**：写 `5e5c635d` 必须同时写"怎么量的"。禁止只写结论。
2. **时间必须写全**：用 `2026-12-06 14:04`，不写"昨天""上周"。
3. **过期就标历史**：不要偷偷改数字。旧文档加 `> ⚠️ 历史快照（截至 <时间>），当前值见 STATUS.md`。
4. **结论要有证据指针**：日志目录 / 文件行号 / 命令输出，写不清就别下结论。
5. **"不可修"要写清楚是谁的锅**（libelectron 黑盒 / 系统 API / 上游），否则下一轮还会重新立项。

---

## 七、和旧文档的关系

项目里已有的这些文件**继续有效，但不再承担"状态源"职责**：

| 旧文件 | 新定位 |
|---|---|
| `share/README.md` | **跨线排队入口**（谁要动 asar 先在这里报）+ 指向 `docs/STATUS.md`。它的"当前状态"段降级为镜像，**以 STATUS.md 为准** |
| `share/HANDOFF-*.md` | 历史交接快照（已加"历史快照"横幅），架构/SOP 部分仍可读，基线数字作废 |
| `../share/REPORT-*.md`、根目录 `REPORT-*.md` | 单轮专题报告，**证据价值最高**，在做同类问题时先搜这里 |
| `docs/reference/` | 原 `.workbuddy/memory/topics/` 的 17 份专题（断流、补丁审计、HDR…），**内容保留、数字作废** |
| `docs/history/daily/` | 原 `.workbuddy/memory/2026-*.md` 的 23 份每日日志，一手记录 |
| `~~.workbuddy/~~` | ⛔ **已彻底删除（2026-12-07）**：那是 WorkBuddy 的私有目录（memory + skills + tmp，共 3.0GB），不是 DSH 的机制。有价值的内容已迁入 `reference/`、`history/daily/`、`history/full/`；`skills/` 是通用鸿蒙模板（零项目特有内容）故未保留；上游原包移至 `resources/upstream-asar/` |
| 根目录 `README.md` | 对外说明（给陌生人看的），不追求时效 |

---

## 八、目录一览

```
docs/
├── README.md                       ← 本文件（工作流）
├── STATUS.md                       ← 当前状态（唯一真相源）
├── TASKS.md                        ← 任务台账
├── LOGBOOK.md                      ← AI 活动流水账
├── UPSTREAM.md                     ← 上游跟进
├── PLAYBOOK.md                     ← 经验与坑
├── sessions/                       ← 单轮详细过程
│   ├── 2026-11-29-upstream.md
│   ├── 2026-12-06-logreview.md
│   ├── 2026-12-06-doccleanup.md
│   ├── 2026-12-06-upstream-migration-assessment.md
│   └── 2026-12-07-upstream-migration-handoff.md   ← 给 bug 线的迁移交接
├── reference/                      ← 专题资料（原 .workbuddy/memory/topics）
│   ├── README.md                   （按价值排序的索引）
│   └── *.md                        17 份根因分析/审计/清单
└── history/
    ├── daily/                      ← 历史每日日志（原 .workbuddy/memory/2026-*.md）
    │   ├── README.md
    │   └── 2026-*.md               23 份
    └── full/                       ← 完整版日志（原 .workbuddy/memory/_archive）
        ├── README.md
        └── 2026-11-05-full.md      70KB，那次上游迁移的唯一完整记录
```
