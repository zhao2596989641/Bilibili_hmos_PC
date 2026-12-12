# STATUS · 当前状态（唯一真相源）

> **本文件是"现在到底是什么状态"的唯一权威。** 其他任何文件（包括 `share/README.md`、
> `docs/reference/`、根目录 README）与本文冲突时，**以本文为准**。
> 修改规则：动过 asar 或构建过 HAP 的人，**动手前 + 收工后各改一次**。
> 最后更新：**2026-12-12 16:0x**（bug 线 · 📋 **全项目完整交接已交付 devecocode**，见 `sessions/2026-12-12-full-project-handoff.md`）
> 上一版：**2026-12-10 19:5x**（第 7 个卡点「打开黑屏」已修，见 §二之十二；asar `5b54c758` / 67-67 未变）

---

## 一、基线（每次都要现场量，别信文档）

| 项 | 值 | 测量方式 / 时间 |
|---|---|---|
| **asar md5** | **`5b54c758`** | `md5sum` · 2026-12-10 16:3x（**白屏根因已修**：删掉坏补丁 `player-emit-diag`，恢复上游原样） |
| asar 大小 | **78,561,940 B** / 7,848 文件 | 同上 |
| **补丁自检** | ✅ **67/67**（断言已加固：theme-fix 查规则、sM 查跨作用域） | `verify_patches.py --expect-md5 5b54c758` · 2026-12-10 16:3x |
| preload | **59,220 + 125,085 = 184,305 B** | 构建链四条断言全绿 |
| **🔴 运行时 so** | **`libelectron.so` = 166,750,776B（CPF v34.8.6 / Chromium 132.0.6834.161）** | 2026-12-10 16:27 **已换**（旧 163,343,192B） |
| 其余 so | `libadapter.so` 7,669,536 / `libffmpeg.so` 2,181,544 / `libc++_shared.so` 7,519,624（保留旧的） | 同上 |
| **HAP** | `electron-default-signed.hap` / **326,924,657 B** / 2026-12-10 19:41 / 0 .bak | `ls` + `unzip -l \| grep -c bak`（=0） |
| HAP 内 asar | **= `5b54c758`（一致）** ✅ | `verify_hap.py --expect-md5 5b54c758` · 2026-12-10 16:3x |
| 版本号 | **`versionName=1.21.0.2101`** / `versionCode=102102101` | `AppScope/app.json5`（**2026-12-07 主人令改**） |
| 上游基线 | **v1.21.0-2**（前端 1.21.0.2xxxx） | 见 [UPSTREAM.md](UPSTREAM.md) |
| 回滚点（运行时） | **`tools/backups/so-old-20261210/`**（184MB：4 个 so + 全套 resfile + locales） | 目录实存 |
| 回滚点（asar） | `tools/backups/app.asar.bak-4e28bbc6`、`bak-4907b5dd`、`bak-278f14ef`、`bak-0ef26f05` | 目录实存 |

### 基线链条（近 5 版）

```
d2857d34 (11-28 23:04, 55/55)  fix(fs-exit v1)
  └─ f6022c8c (12-03 17:46, 58/58)  fix(warm-show v1)
       └─ 020ec196 (12-05 23:16, 61/61)  fix(guard v13) + fix(fs-exit v2)
            └─ 17f4565d (12-06 00:0x, 62/62)  fix(fs-exit v3)
                 └─ 5e5c635d (12-06 14:04, 63/63)  fix(guard v14)
                      └─ 89a43971 (12-07 11:2x, 65/65)  fix(guard v15)
  └─ 0ef26f05 (12-07 14:5x, 66/66)  feat(is-ohos v1)   ★当前
```

---

## 二、在办（谁在干什么，防止撞车）

| 线 | 当前动作 | 目标文件 | 状态 |
|---|---|---|---|
| **上游跟进** | v1.21.0-2 迁移；**bug 线核验回执已交付**（6 问全答 + 1 重大发现） | `docs/**`（**不动 asar**） | 🟢 **等主对话拍板动手** |
| **迁移前置 ①** | 🔴🔴 **补 `IS_OHOS` 并单独验一轮**：实测渲染层拿不到该字段（`app/getInitInfo` 兜底漏），上游鸿蒙适配从未生效。补一行可能让 A4/winbtn/托盘过滤退役 | `main/app.js` | 🔴 **最高优先** |
| **迁移前置 ②** | 对照上游 `IS_OHOS` 24 处分支 → 判断补丁去留（待 ① 验完再做） | `docs/**` | ⏳ 排队 |
| **bug 修复** | `fix(guard v15)` 已构建，待装机验收 | `media-bridge-snippet.js` | 🟢 已交付待验 |
| **性能优化** | 无活动（测量工具 `PERF_SAMPLE_ENABLED=false` / `PERF_DIAG=false`） | — | ⏸ 暂停 |

> **排队规则**：一次只让一条线动 asar。要动先去 `share/README.md` 报「线名 + 文件 + 预计改动」。

### 二之二、🔴 2026-12-08 重大评估：`libelectron.so` 有活跃替代品（**待主人拍板**）

> 详报：[sessions/2026-12-08-libelectron-alternatives.md](sessions/2026-12-08-libelectron-alternatives.md)
> 来源事实已并入 [UPSTREAM.md §一之二](UPSTREAM.md)

**结论速览**：

1. **`libelectron.so` 不是鸿蒙官方库，也不是「薄适配层」** —— 二进制实测：`.text` 段 120.4MB、
   内含 Chromium **132.0.6834.161** + Node、版本串 `0.0.0-no-git-tag-found`（自编译未打 tag）。
   它是一整套自编译 Electron 运行时。
2. **分发者停更**：`5-Super-Rookie-5`（sunshuyu），最后 push 2026-03-07，且他本人也只是
   以 Git LFS 指针**转手分发**，真正编译者不明。
3. **⭐ 但官方/社区那份一直在维护**：`CPF-Electron/Electron`（MIT，54 提交，有 2027 路线图）、
   `openharmony-sig/electron`（71 提交）。预编译包 367.6MB **实测可匿名下载**。
4. **⭐⭐ 最关键：Electron 34 鸿蒙化 = Chromium `132.0.6834.159/.210`，与我们 `132.0.6834.161`
   同主版本同 patch 线**（已用 Electron 官方 releases API 核实）。**换运行时不用跳内核大版本。**
5. **耦合面已量清**：ArkTS 壳 ↔ so 只有 **`NativeContext` 43 方法 + 1 字段**（其中 37 个是窗口/输入胶水）；且该接口与上游壳 `27dd60f` **逐字节相同**（2776B），我们从未改过；
   前端 ↔ 主进程只有 **40 个 IPC 通道**，桥只有 `callNativeSync` / `callNative` 2 个方法。
   → 换运行时**不需要重写业务逻辑**。

**待办（按顺序，未开始）**：

| # | 动作 | 判据 | 状态 |
|---|---|---|---|
| 1 | 下载 `v34.0.2-openharmony`，**只 diff `NativeContext` 接口定义** | 44 个成员签名是否一致 | ⏳ **未开始（30 分钟，零风险）** |
| 2 | 若签名一致 → 换 `libs` + `resfile`，编译装机 | 能否启动 + **音频 `PumpSamples` 崩溃是否消失** | ⏳ 未开始 |
| 3 | 若音频修复 → 批量退役补丁（guard v16 / media-bridge 绕行等） | 补丁量下降 | ⏳ 未开始 |

**注意**：在此之前**不要继续给 libelectron 加新补丁** —— 若路线 1 成立，那些补丁会白写。

---


### 二之三、🛡️ 基线包备份（2026-12-08 17:1x，主人明确要求）

> 换运行时（B 线）前，先把当前能用的基线包**备份两份**，确保随时可回退。

| 项 | 值 |
|---|---|
| 源包 | `electron/build/default/outputs/default/electron-default-signed.hap` |
| 大小 | **317,936,133 B** |
| 内 asar | `a3365fcb`（`verify_hap.py` 实测一致） |
| **备份 1（仓库内）** | `tools/backups/electron-default-signed.hap.baseline-a3365fcb` |
| **备份 2（桌面）** | `/storage/Users/currentUser/Desktop/bilibili-HMOS-基线包-a3365fcb-20261208.hap` |
| 三份 md5 | **全部 `81ce4ab03a3ceb2e90efbd3bd0f24b20`** ✅ |

**⇒ 桌面那份可直接双击装机回退。B 线无论改成什么样，都能回到这个可用基线。**

### 二之四、✅ A 线排查完成（2026-12-08 17:1x）

`index.html` 那 10 个「缺失 chunk」= **假警报**，不用改代码。
证据：真机日志实际请求的 **125/125** 个资源全在 asar 里；本地服务 `localhost:3031` 做 hash 重写，
旧 hash 从未被请求。详见 `sessions/2026-12-08-missing-chunks-verdict.md`。

**⇒ A 线已可交另一个对话审核。审核通过后进 B 线（换运行时）。**


### 二之五、🔴🔴 半迁移 bug 已定位并修复（2026-12-08 19:0x）

> **审查回执 §三 发现：当前 a3365fcb 是「入口 v1.21 / chunk v1.20」的半迁移坏状态。**
> **本轮已亲自证实并修好。**

**证据（实测）：**

| asar | 入口 | 静态 import | 缺失 |
|---|---|---|---|
| v1.20 上游 `0ef26f05` | `index.566f641f.js` | 13 | **0** ✅ |
| **v1.21 上游原版** | `index.2868c994.js` | 13 | **0** ✅ **自洽** |
| **当前 a3365fcb** | `index.2868c994.js` | 13 | **10** ❌ |

- 上游 v1.21 里 `App.6cc4ac06.js` **存在**；我们的 a3365fcb 里**没有**（我们是 `App.6ee95898.js`，v1.20 的）。
- 两边 assets 各 353 文件、79 个互不相同 —— **迁移时只换了 index.html + 入口 bundle，没换 assets 目录**。
- **⇒ 真机一直跑 v1.20（日志「当前版本=1.20.0-2」铁证），从没装过 v1.21，所以没白屏。**
- **⇒ 桌面那份 a3365fcb 基线包一旦装机，主窗口大概率白屏。回退包必须换。**

**修复产物：**

| 项 | 值 |
|---|---|
| 工具 | `tools/rebuild_selfconsistent_asar.py`（一次性，以 v1.21 上游为基底套 7 个补丁） |
| 产物 | `tools/backups/app.asar.selfconsistent` |
| md5 | **`7f783cf8`** |
| 大小 | 78,563,051 B（比旧包小 667KB：去掉 79 个 v1.20 遗留 chunk） |
| 入口自洽 | ✅ `index.2868c994.js` 静态引用 13 / 缺失 **0** |
| 补丁锚点 | ✅ **67/67 全过** |

**✅ 已提升为主线并出包（19:09）**：`app.asar` = `7f783cf8`，HAP 317,268,364B 内 asar 一致。
桌面自洽包：`bilibili-HMOS-自洽包-7f783cf8-可用-20261208.hap`（md5 `07c4906`）。
详见 `sessions/2026-12-08-halfmigration-fix.md`。


### 二之六、🔴 视频页回归 + 修复（2026-12-10）

> 主人报告：`7f783cf8` 自洽包**视频页播放不了**。

**根因（不是结构问题）**：**player 外壳与 `core.js` 内核版本错配**
- 我重建时把 `player.85126c77.js` 当「我们的补丁文件」覆盖，但它实为**从 v1.20 改造的旧外壳**
- v1.21 的 `core.js`（10,098,199）+ v1.20 旧外壳 ⇒ 视频起不来

**修复 `4907b5dd`**：
- player 外壳 / CSS **改用 v1.21 原版**，只补 4 条纯注释标记过 verify_patches
- 上游 v1.21 已自带 `icon-ohos` / `btn-close-ohos`（鸿蒙按钮），我们的补丁注释本就写着「已退役/由上游承担」

**验证**：67/67 锚点全过；**index.html 引用 23 / 缺失 0；player.html 引用 29 / 缺失 0**
（上次只验 index 没验 player，是流程漏洞，已进 PLAYBOOK）

**⚠️ 待真机确认**：静态全绿不代表能播。上一版 `7f783cf8` 静态也是绿的却播不了。

详见 `sessions/2026-12-10-videopage-fix-handoff.md`。

### 二之七、🔴🔴 核验 4907b5dd 发现真回归：theme-fix CSS 丢失（2026-12-10 12:5x）

> 上游线接手后核验 `4907b5dd`，**用 `tools/patch_asar.py` 权威解析器复跑全部结论**。

**✅ 属实部分**：
- asar `4907b5dd` / 78,561,108B / 7,848 文件 / `verify_patches` 67/67 / HAP 内 asar 一致
- preload 链四条断言全绿
- 两入口引用 0 缺失（index 23 / player 29），**递归静态 import 也 0 缺失**（我补验了 L2/L3）

**🔴 发现的真回归**：

| 包 | `player.23a71ce3.css` | `bili_fullscreen` 规则 |
|---|---|---|
| v1.21 上游 | 139,739 | 0（本来没有） |
| 老基线 `a3365fcb` | 141,277 | **5 条** ✅ |
| 自洽包 `selfconsistent` | 141,277 | **5 条** ✅ |
| **`4907b5dd`** | **139,815** | **0 条** ❌ |

**`feat(theme-fix)` / `feat(theme-fix2)` 的 1,538 字节真实 CSS 规则全丢了，只剩一行注释。**
⇒ 症状：浅色主题播放页全屏/留白区**重新露白**（主人 10-17 反馈过两次的老问题复发）。

**为什么 67/67 没抓到（假绿）**：断言写的是 `regex(f_css, r'feat\(theme-fix', '标记')` ——
**只查注释标记，不查 CSS 规则本身**。贴一行注释就能骗过。

**已在 `4e28bbc6` 修复**：
1. CSS 从 `tools/backups/app.asar.selfconsistent` 取回（与 `a3365fcb` 那份 md5 完全相同 `532fde5c`）
2. `verify_patches.py` 断言加固为「标记 + 规则」双判（已验证：坏包会被抓出，修复版通过）
3. PLAYBOOK 新增 §3.4（.bak 不能留 resfile）、§3.5（断言要断言行为）、§3.6（入口检查要递归）

**⚠️ 另一个坑（本轮踩到）**：`patch_asar.py` 的备份写在 resfile 同目录，**会被打进 HAP**。
没移走时构建出来 **395MB**（+78MB）；移到 `tools/backups/` 后回到 **317MB**。
`verify_hap.py` 查不出来，必须 `unzip -l | grep -c bak` 核 0。

**🔴 交接的「根因」不成立**：交接说视频页坏是「player 外壳 v1.20 + core.js v1.21 版本错配」。
但我复跑 `selfconsistent` 备份：里面 `core.js` 是 v1.21（`45f5fb34`，与上游同），
`player.85126c77.js` 开头也是 v1.21 原版（`var Nu=(a,s)=>...`），**本来就同版本**。
且 `selfconsistent` 与 `4907b5dd` 全包差异**只有那 2 个 player 文件**。
**⇒ 视频页白屏的真因仍在运行时，不在 asar 静态结构。** 详见 `sessions/2026-12-10-videopage-fix-review.md`。

### 二之八、🔴 B 线（换运行时）真实进度：**0%**

主人问「不知道换 so 到哪一步了」——实测：

| 项 | 实测 | 判定 |
|---|---|---|
| `libelectron.so` | **163,343,192B / mtime 2026-10-12 18:22** | **未换** |
| `libadapter.so` | 1,586,024B（旧包尺寸） | 未换 |
| `libffmpeg.so` | 2,181,528B（旧包尺寸） | 未换 |
| resfile（`icudtl.dat` 等） | 全 2026-10-12 | 未换 |
| 新包 13 个壳文件 | **均不存在** | 未合入 |

**⇒ 只下载了 v34.8.6 到 `cpf_probe/`（348,924,781B），没做任何替换。当前仍跑 2026-03 停更的旧 so。**

### 二之九、✅✅✅ B 线执行完成：libelectron.so 已换 CPF v34.8.6（2026-12-10 16:3x）

> 主人明确要求「不要一直修备份包，直接迁移新 so」——本轮执行完毕。

**换的（严格只动运行时）：**

| 文件 | 旧 | 新 |
|---|---|---|
| `libelectron.so` | 163,343,192 | **166,750,776** |
| `libadapter.so` | 1,586,024 | **7,669,536** |
| `libffmpeg.so` | 2,181,528 | **2,181,544** |
| `icudtl.dat`/`resources.pak`/`snapshot_blob.bin`/`v8_context_snapshot.bin`/`chrome_*.pak`/`electron`/`locales/*` | 全 2026-10-12 | **新包整套** |
| `libc++_shared.so` | — | **保留我们的**（新包 release 不带） |

**没碰的**：`app.asar`（B站本体）、`AppScope/app.json5`、`build-profile.json5`、我们 5 个独有适配器。

**接口变更（唯一破坏点，已改）**：`NativeContext` 44→60 成员，删除 `runOtherProcessType`、
新增 `runArkProcess(entryParams, fdsFrom, fdsTo)`；其余 **43 个方法签名完全相同**。
改了 `CommonInterface.ts` + `WebChildProcess.ets`（按新包实现重写），编译通过。

**备份**：`tools/backups/so-old-20261210/`（184MB，4 so + 全套 resfile + locales）⇒ 一行命令可回滚。

### 二之十、🔴🔴🔴 视频页白屏真因找到了：**是我们自己补丁的作用域 bug**

> **不是 so，不是 player 外壳版本错配，不是 CSS。**

**真机日志（主人 16:2x 导出）：**
```
16:24:27.110  (WindowFactory) › Player window created!
16:24:27.251  E  uncaughtException ReferenceError: sM is not defined
                 at N.createOrFocusPlayerWindow (main/app.js:10:142039)
```

**根因**：诊断补丁 `fix(player-emit-diag)` 把上游的
`this["configService"]["playerWindowReady$"]` 误写成 `this[sM(620, "jx(6")]`——
`sM` 是**别的函数局部**声明的解混淆别名，这里不存在。`createOrFocusPlayerWindow`
一抛异常 ⇒ 播放窗永远建不出来 ⇒ 白屏。

**影响版本（关键）**：

| asar | sM 跨作用域 |
|---|---|
| v1.20 / v1.21 上游 | ❌ 无（干净） |
| `a3365fcb` | ✅ 有 ← 坏补丁从这进来 |
| `selfconsistent`(`7f783cf8`) | ✅ 有 |
| `4907b5dd` | ✅ 有 |
| `4e28bbc6` | ✅ 有 |
| **`5b54c758`（本版）** | ❌ **已删，逐字节恢复上游** |

**⇒ 之前所有"视频页坏"的版本都栽在同一处，与 player/core.js 版本毫无关系。**

**断言加固**：`verify_patches.py` 新增 `no_undefined_sM`——每处 `sM(` 与最近
`const sM = f` 之间不得跨函数边界。双向验证：修好版 `sM(6处/跨域0` ✅ 通过；
旧坏包 `sM(8处/跨域2` ❌ 被抓住。

详见 `sessions/2026-12-10-so-migration.md`。

### 二之十一、🔴 换 so 已修 6 处契约差异，待验第 7 个（2026-12-10 19:5x）

> **交接文档：[sessions/2026-12-10-so-migration-handoff.md](sessions/2026-12-10-so-migration-handoff.md)**
> **接手人：下一对话。本文档是唯一入口。**

**换 so 不是"换个 .so"，是换一整套接口契约。** 每修一个卡点，崩溃就往下一层推进：

| # | 卡点 | 症状 | 修法 |
|---|---|---|---|
| 1 | `NativeContext` 44→60 成员 | 编译失败 | 重建接口 + `TrayExitResponse` |
| 2 | `ChildProcess` 启动协议 | 进程起不来 | `startChildProcess` → `startArkChildProcess`（4 文件） |
| 3 | 命令行 argv（`argv[0]` 必须是 `"electron"`） | `icu_util.cc(228)` **SIGTRAP** | 搬 `CmdArgsHelper`/`CommandLineAdapter` |
| 4 | 缺 NodeHandle 页面 | cppcrash **SIGABRT** | 搬 5 文件 + 2 路由 |
| 5 | `getContentPath()` 永远返回 Index | 还是 SIGABRT（页面没加载） | 按 `IsSupportNodeHandleFeature()` 选页 |
| 6 | `NodeHandleManager` 没注册进 DI | **jscrash**（C++ 层已过） | `CommonModule` 补两个 bind |

**当前产物**：HAP 326,929,196B / 19:56 / asar `5b54c758` / so 全新版（含卡点 7 修复）
**桌面包**：`bilibili-HMOS-新so-v34.8.6-同层渲染修复-20261210.hap`（md5 `99e2735f`）
**回退**：`tools/backups/so-old-20261210/`（184MB）+ 桌面 `基线包-a3365fcb`

**⚠️ 换 so 治不了音频 bug**（字节级实测 `callback_ is nullptr` 两包都有）。别当音频修复承诺。

**⚠️ 调试铁律**：崩溃**先看 `logs/cppcrash-*.log` / `logs/jscrash-*.log`**，不要只看 hilog
（这上面浪费了主人 4 轮时间）。反汇编用
`/data/storage/el2/base/haps/entry/files/cpf_probe/libelectron/lib.unstripped/`（先核对 BuildID）。

**⚠️ 新包解包产物在** `/data/storage/el2/base/haps/entry/files/cpf_probe/libelectron/ohos_hap/`（143 个 ets）。
**禁止 `find / -xdev`** —— 会漏搜 `/data` 挂载点。

### 二之十二、🔴🔴 第 7 个卡点：换 so 后「打开黑屏」= 壳少注册 `AppWindow.Bind`/`UnBind`（2026-12-10 19:5x）

> **交接文档：[sessions/2026-12-10-black-screen-fix-handoff.md](sessions/2026-12-10-black-screen-fix-handoff.md)**

**症状**：不再崩溃，窗口起来了，但**全黑**。

**先排除「页面没加载」**（日志铁证）：
`event=csshide` / `event=splash` → `splashReady broadcast` → `Search page ready!`，
路由 `#/page/home/recommends`、标题「哔哩哔哩」、后续 87 秒 `/assets/*` 持续加载。
**Vue 应用完整跑起来了**，问题只在「画到屏幕上」。

**新旧包走的根本不是同一条路**：

| 标记 | 旧 so（能显示） | 新 so（黑屏） |
|---|---|---|
| `NodeHandleImpl` | 0 | **1**（support node handle） |
| `XComponentManager::Initialize idStr: browserN:xcomponent` | **5** | **0** |
| 页面 | `pages/Index`（普通 XComponent） | `pages/NodeHandleWindow`（`ContentSlot`） |

**断点**：`NodeHandleWindow.aboutToAppear()` 里 `addNodeContent()` 存了 NodeContent，
但全仓 grep `getNodeContent` —— **零调用点**。上游是 `AppWindowAdapter.bind()` 取，再由
`AppWindow.Bind` / `AppWindow.UnBind` 两个 JS 绑定暴露给 libadapter。**我们这两个函数都不存在。**

```
NodeHandleWindow 存 NodeContent → libadapter 要通过 AppWindow.Bind 取 →
函数没注册 → 调用落空 → surface 建了但没内容 → 窗口在/JS 跑完/一帧不画
```

**⚠️ 最容易误判的点**：日志里**没有任何报错**。因为那个 warn 在「我们没搬过来的方法」里，
函数都不存在，libadapter 调不到，自然不会打日志。**「日志没报错」≠「没出错」。**

**修复**（2 文件，+50/-3，与上游逐字一致 + 一行 info 日志）：
`AppWindowAdapter` 注入 `NodeHandleManager` 并补 `bind`/`unbind`；
`AppWindowAdapterBind` 注册 `AppWindow.Bind` / `AppWindow.UnBind`。

**真机判据**：`grep -a 'bind node handle' logs/This*PC-*-hilog.txt`
- `bind node handle ok for idbrowser1` → 链路通了
- `... not find node content for id...` → 函数对了但 id 格式对不上（好修）
- 一行都没有 → 绑定仍未生效

**⚠️ 还有 22 个上游有/我们缺的绑定函数**（`SetFocusable`/`SetWindowShadow`/`SetWindowIcon`/
`ShiftWindowMouseEvent`/`ShiftWindowTouchEvent`/`ElectronApp.*` 4 个/`PopupWindow.*` 7 个/
`SystemFloatingWindow.*` 5 个/`Notification.SetBadgeNumber`/`Print.startPrint`/`SubWindow.ReuseSubWindow`）。
**不影响能否显示，先别一起补** —— 我们 `AppWindowAdapter` 1401 行 vs 上游 946 行，盲目对齐会覆盖补丁。



## 三、待实机验收（按优先级，附判据）

> 共通前提：**先 `verify_hap.py` 确认包内 asar 是你以为的那版**，否则结论无效。

| # | 项 | 补丁/模块 | 通过判据 | 状态 |
|---|---|---|---|---|
| **0** | ✅ **IS_OHOS 下发渲染层（v1.21 迁移第 0 步）** | `feat(is-ohos v1)` | ✅ `emit app/getInitInfo` × 7；主题/三键补丁未被覆盖；4 小时无异常 | ✅ **已验收（12-07 20:0x）** |
| 1 | **guard v15 起播独立救场** | `fix(guard v15)` | 点开新视频卡在 0.x 秒时出现 **`startup_nudge=1`**（新探针，以前从未出现） | ⏳ 待验（v14 起播分支「只检查不动作」已修） |
| 1b | 🔴 **解码器僵死：整页重载救不回** | 黑盒 + 待重设计 | 16:13 现场：重载成功（16:13:30）后 4 秒**又**僵死（16:13:34） | 🔴 需重新设计救场策略（见 `../share/reports/REPORT-THREE-2026-12-07.md` §7） |
| 1c | **guard v16 位置丢失自动续播** | `fix(guard v16)` | 音频崩导致 pos 归零时 3s 内恢复；日志出现 **`posfix=1`**（新探针） | ⏳ 待验（12-08 现场：pos 从 551 掉到 0 卡 31s 无人接管） |
| 2 | **全屏退出缩窗长期稳定** | `fix(fs-exit v3)` | 双击退全屏后 `t+700ms fs=false`；不出现 `fs-exit-stuck` | 🔶 12-06 日志 8/8 一级成功，样本仍少 |
| 3 | 裸播放页自愈 | `fix(warm-show v1)` + v15 适配 | 从托盘恢复不再出白屏；日志出现 **`warmshow hide=1&why=visible`** | 🔶 12-07 10:41 复现但**未自愈**（探测预算被 7 秒显示延迟耗光），v15 已修 |
| 4 | 应用分身隔离 | `feat(appclone)` | 两个分身 `probe=paths` 的 userData 不同；`probe=bridgeport` 端口不同 | 🔶 **部分验收**（12-07 主人：下载目录 + 软件内设置均正常；userData 路径未逐项确认） |
| 5 | renderLimit 长列表定位 | `fix(renderlimit v1)` | 长番剧跳第 50 集，列表自动定位 | 🟡 **降级**（12-07 主人：体感无问题） |
| 6 | ~~「上一集/下一集」按键注入~~ | `window/sendKey` | ~~日志 `exec&cmd=prev&via=keyinj`~~ | ✅ **已验收（2026-12-07）** 主人实机确认正常——**最老悬案结案** |
| 7 | 托盘 pixelmap 超限 | 托盘图标 v2/v3 | 关播放窗→菜单刷新路径不出现 `exceeds the limit` | 🟡 **降级**（日志有报错但主人无体感，功能正常 ⇒ 判为日志噪音） |

---

## 四、已确认不可修（黑盒 / 不在我们范围）

| # | 项 | 归属 | 说明 |
|---|---|---|---|
| 1 | `Adapter` GPU 清理错误 `1901005` | libelectron | 黑盒，改不了 |
| 2 | `process.execPath` 指向 `entry/` 模块 | libelectron | 黑盒 |
| 3 | `SetWindowType: permission denied` | libelectron / WMS | 黑盒 |
| 4 | 托盘 `not have subMenuItems` | 系统 | 提示噪音，功能正常 |
| 5 | **OHOS 硬解桥僵死**（`DequeueOutput failed` + `wait for key`） | libelectron | 只能靠 preload 侧自愈缩短，不能根治 |
| 6 | **HTML5 全屏的窗口侧实现** | libelectron | `requestFullscreen` → `OhosToplevelWindow`，只能从渲染层补信号（fs-exit 系列即为此） |
| 7 | `Drain failed. Illegal state:3` | libelectron | 播放器侧，黑盒 |
| 8 | HDR / AI-HDR | 已结案 | 实测发灰，无解，代码已删 |
| 9 | 系统级小窗 / 画中画 | 死路 | PiP API 不 resolve；preload 隔离世界无法改原型 |
| 10 | 应用接续（PC 作源端） | 暂放 | 手机→PC 可用；PC 不被系统发现 |

---

## 五、阻塞 / 已知风险

| 项 | 影响 | 现状 |
|---|---|---|
| 上游已发 **v1.21.0-2**（12-05），我们停在 v1.20.0-3 | 前端差一代（1.21.0.5282 vs 1.20.0.5175），**7 个补丁载体全部重编译** | 🟢 **第 0 步已实机通过**（IS_OHOS）；bug 线回执已核验（[回执](sessions/2026-12-07-upstream-handoff-reply.md)）；**可以开正式迁移**（[清单](sessions/2026-12-07-upstream-handoff-reply.md) §11，7 步约 1–2 天） |
| 🔴 **`hilog-app.txt` 漏掉渲染子进程日志** | 解码器僵死（`DequeueOutput failed`）在 app 日志里 **0 次可见**，full 日志 101 次。**过去所有基于 app 日志的卡顿结论都可能失真** | ✅ **已修**（`fix(gather-logs v4)`，新增 `hilog-render.txt` / `hilog-render-err.txt` + 僵死报警），待实机验证 |
| 🔴 **报告口径污染：多个"探针"根本不存在** | `stall`/`v11`/`v12`/`share`/`pad-pause`/`boot-stale`/`renderlimit` 都不是 probe event，把它们的 0 次当失效证据会得出错误结论 | 🔴 已记录 O-02，合法探针清单见 [PLAYBOOK](PLAYBOOK.md) §4.2 |
| `hdc` 在沙箱内不可用 | 装机、抓日志全靠主人手动 | 长期 |
| 日志抓取会中途断线 | 11-28 那次"看着长其实早断" | ⚠️ 每次抓完必须 `wc -l` + 核对尾部时间戳 |
| 仓库无远程备份以外的手段 | ArkTS 两月改动只存在于工作区 | 🔴 禁止 `reset --hard` / `clean -fd` |
| `main.log` / `renderer.log` 读不到 | Electron 侧日志长期缺失 | `gather-logs.sh` 的 `-b` 分支对 `files/logs/` 无权限 |
| ~~5 个 commit 待推 GitHub~~ | ✅ **已解决**（2026-12-06 补推，两端 HEAD 一致） | 🟢 |

---

## 六、下一轮建议（不构成承诺，需主人拍板）

1. ~~**v1.21.0-1 只读预演**~~ → **主人 2026-12-06 定：先不跟进**。等现有待验项清完再说。
2. **guard v14 装机验收**（主人 + bug 线）：现有 HAP 直接装，只需"点开视频卡住"时能出 `nudge=1`。
3. **验证 `gather-logs.sh` v4**：下次抓日志确认 `hilog-render.txt` / `hilog-render-err.txt` 有产出、
   且出现解码器僵死时会打印报警行。
4. **清空待验队列**：12-07 主人已验证「上一集/下一集」✅、分身/下载目录/设置基本正常 🔶，
   renderLimit 与托盘 pixelmap 体感无问题 🟡。剩 `main.log` 读不到（排查能力问题）。
5. **与 bug 线过一遍日志观察 O-02~O-09**（`TASKS.md` §三），确认哪些要立项、哪些是误报。
