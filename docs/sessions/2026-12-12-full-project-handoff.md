# 全项目完整交接 · 交给 devecocode 全面排查

> **交接人**：bug 线对话（本对话）｜**时间**：2026-12-12
> **接手人**：devecocode（全面排查 bug / cpp / js / 音频 / 视频播放）
> **当前 HEAD**：`ed273ef`（github + gitcode 双远端已同步）
> **当前基线**：asar `5b54c758` / 67-67 / HAP 326,929,196B（2026-12-10 19:56）

---

## 🔴🔴 零、开工前必读：本文所有「根因」都是**假设，不是圣旨**

主人明确要求把这句话写在最前面，本鲸鱼娘一字不改地转达：

> **这些是「我们调查的结果」，虽然方向基本确定，但依然有出错的可能。**
> **不要把我们的结论当成确凿的根源。** 请务必自己再查一遍、独立判断——
> 说不定你能焕发出我们没想到的新思路。就像做数学题：直接告诉你「辅助线连这里」，
> 和你自己拿过题来独立思考，感受和解法是完全不同的。

具体说，本文里标了【已证实】的是**有日志/字节/源码硬证据**的；标了【推断】的是**相关性证据、没有因果证明**。
即使是【已证实】，也**只代表我们在 2026-12-10 之前的观测窗口里成立**。你要做的是：

1. **先自己看日志、看代码，形成你自己的判断**；
2. 再拿我们的结论对照，**一致的当作交叉验证，不一致的——以你的证据为准，并写清楚为什么**；
3. 特别欢迎去找**我们「认定不可修」而其实有解**的地方（我们有几处判断可能过于保守，见 §五「可能判断错的地方」）。

**一句话：我们的结论是地图，不是边界。地图画错的地方，请以实地为准。**

---

## 一、这个项目是什么（30 秒版）

把 **B 站官方 Electron 桌面客户端**移植到 **HarmonyOS PC（2in1）** 的第三方工程。非官方，仅供学习。

**三层结构**——理解这个分层是排查一切问题的前提：

```
┌─────────────────────────────────────────────────────────┐
│ 第 1 层：ArkTS 壳 (codes/bilibili-electron-HarmonyOS/)    │
│   electron/ + web_engine/  ≈ 150 个 .ets/.ts             │
│   职责：原生窗口、托盘、系统播控、碰一碰、输入、生命周期   │
│   我们完全可控，可改可编译                                │
├─────────────────────────────────────────────────────────┤
│ 第 2 层：app.asar（前端 + 补丁）                          │
│   官方 B 站前端 + 我们的 7 载体补丁（67 条断言）          │
│   Vue 3 前端、Electron 主进程、preload 注入层             │
│   我们可控（改完 verify_patches.py 必须绿）               │
├─────────────────────────────────────────────────────────┤
│ 第 3 层：libelectron.so（黑盒运行时）                     │
│   CPF v34.8.6 / Chromium 132.0.6834.161 / 166,750,776B   │
│   内含 Chromium + Node + 音频/解码管线                    │
│   ★ 二进制黑盒，改不了源码；这是很多 bug 的最终归属       │
└─────────────────────────────────────────────────────────┘
```

**排查时先判断问题在哪一层**，别在 ArkTS 里找前端 bug，也别指望改 asar 修解码器问题。

---

## 二、目录全景：哪个文件夹是干啥的、什么东西放哪

### 2.1 仓库根目录

```
/storage/Users/currentUser/Documents/codes/bilibili_hmos/
├── README.md            ← 对外说明（给陌生人看的，数字会过期）
├── LICENSE / NOTICE.md  ← 许可与致谢（B站版权、开源依赖）
├── .gitattributes       ← ★ Git LFS 规则：app.asar / *.so / *.hap 走 LFS
├── .gitignore           ← 忽略：构建产物、resources/、logs/、tools/backups/
│
├── codes/bilibili-electron-HarmonyOS/   ★★ 权威工程（唯一构建目标）
├── tools/                               ★ 工具链（详见 §2.3）
├── docs/                                ★★ 文档中枢（STATUS = 唯一真相源）
├── resources/                           ← 上游素材（gitignore，获取方式见下）
├── logs/                                ← 真机日志导出（gitignore）
├── share/                               ← 跨线排队入口 + 历史专题报告
```

### 2.2 `codes/bilibili-electron-HarmonyOS/`（工程本体，逐层）

```
codes/bilibili-electron-HarmonyOS/
├── AppScope/app.json5          ★ 版本号唯一源（bundleName / versionName / versionCode）
│                                  当前：com.bilibili.ohos_electron / 1.21.0.2101 / 102102101
├── build-profile.json5         签名配置、product 定义
├── oh-package.json5 / oh-package-lock.json5   依赖
├── code-linter.json5           ArkTS 代码规范配置
├── hvigorfile.ts / hvigor/     构建脚本
│
├── electron/                   ★ ArkTS 应用壳（HAP 的主模块）
│   └── src/main/
│       ├── ets/
│       │   ├── entryability/   EntryAbility / StatelessAbility / TaskManagerAbility / StatusBarEntryAbility
│       │   ├── pages/          Index.ets（主窗）/ NodeHandleWindow.ets / NodeHandleSubWindow.ets
│       │   │                   Login.ets / QuickLoginButtonComponent.ets 等
│       │   ├── process/        CustomChildProcess.ets（子进程入口）
│       │   └── ...             托盘、Dock、分享等
│       ├── resources/          资源、module.json5
│       └── module.json5        ★ electron 模块配置（abilities / 路由 / 权限）
│
├── web_engine/                 ★ ArkTS 浏览器能力层（≈117 个 .ets）
│   ├── Index.ets               ★ 对外导出（electron 模块从这里 import）
│   └── src/main/ets/
│       ├── interface/          CommonInterface.ts ← ★ NativeContext 接口定义（43方法+1字段→新60）
│       ├── adapter/            各类 Adapter（AppWindow / Device / Context / MediaSession / Display...）
│       │                       ★ 我们独有：ContinuationShareAdapter / MediaSessionAdapter /
│       │                       QuickBarProgress / QuickBarTasks（上游新包没有，别删）
│       ├── common/             InjectModule.ets（DI容器）/ CommonModule / AdapterModule /
│       │                       NodeHandleManager / AbilityManager / Constants...
│       ├── components/         WebWindow / WebSubWindow / WebEmbeddedWindow /
│       │                       WebNodeHandleWindow / WebNodeHandleSubWindow / MessageBox...
│       ├── jsbindings/         ★ JS↔Native 绑定层（AppWindowAdapterBind 等 40+ 个）
│       │                       JsBindingMethod.ets ← 统一调用所有 *.Bind.bind()
│       ├── process/            WebChildProcess.ets（多进程启动）
│       ├── ability/            WebBaseAbility / WebAbility / WebEmbeddedAbility...
│       ├── utils/              CmdArgsHelper / LogUtil / JsBindingUtils...
│       └── application/        WebAbilityStage
│
└── web_engine/src/main/resources/resfile/   ★★ HAP 里 Chromium 的资源 + 真实应用
    ├── libelectron.so / libadapter.so / libffmpeg.so / libc++_shared.so   ← 运行时（LFS）
    ├── icudtl.dat / *.pak / snapshot_blob.bin / locales/                ← Chromium 资源
    ├── electron                  ← 可执行入口
    └── resources/               ★★★ 真正的 B 站应用（别动目录结构！）
        ├── app.asar             ★ 补丁载体（78,561,940B / LFS）
        ├── app/                 ← asar 的解包副本（改 asar 时同步用）
        │   ├── index.js         ← 补丁载体 1（根，含 IS_OHOS）
        │   ├── package.json / .appkey（★ appkey 别外传）
        │   ├── main/
        │   │   ├── app.js       ← 补丁载体 2（主进程：fs-exit / theme / 更新接管）
        │   │   └── assets/
        │   │       ├── bili-preload.js         ← 补丁载体 3（= header + snippet）
        │   │       └── media-bridge-snippet.js ← ★ 实际编辑源（guard / 媒体桥 / 广告）
        │   └── render/
        │       ├── index.html   ← 补丁载体 4
        │       └── assets/
        │           ├── index.<hash>.js  ← 补丁载体 5（渲染层主 bundle）
        │           └── player.<hash>.js/.css ← 补丁载体 6/7（播放器外壳）
        └── extensions/          ← 扩展
```

**⚠️ 三个绝对不能搞混的点**：
1. **新 so 的 release 包里只有 demo `main.js`（469B）+ 一张图**，不是 B 站应用。换 so 时**只能覆盖 `libs/` 和 `resfile/` 的 Chromium 资源**，**绝不覆盖 `resfile/resources/`**（那才是真的 app.asar）。
2. **`AppScope/app.json5` 是版本号唯一源**，别在别处改版本号。
3. **`resources/app/.appkey` 是密钥文件**，别外传、别提交到公开位置。

### 2.3 `tools/`（工具链，每个都有明确用途）

| 工具 | 用途 | 何时用 |
|---|---|---|
| **`gather-logs.sh`** | ★★ 流式抓真机日志（`--start`/`--stop`）。产出 4 份 hilog（app/render/render-err/full）| 每次排查必用，事后 dump 只有 ~10 秒 |
| **`verify_patches.py`** | ★★ 补丁锚点自检（67 项 + preload 构建链 + md5）。**改 asar 前后必跑** | 只读，随时可跑 |
| **`verify_hap.py`** | 校验 HAP 内 asar == 构建源 | 每次构建后必跑 |
| **`patch_asar.py`** | ★ asar 单文件替换（自动备份+校验）。**唯一合法的 asar 写入方式** | 改补丁时 |
| **`read_asar.py`** | asar 只读（list / cat） | 看 asar 里某文件 |
| **`asar_grep.py`** | 不解包直接搜 asar 内容 | 定位字符串在哪个文件 |
| **`merge3.py`** | 上游三方合并（A旧 B补丁 C新 → D） | 上游迁移；**单行大文件不可靠，见 PLAYBOOK** |
| **`preload_header.bin`** | preload 固定头部（59,220B） | 拼 preload 用：header + snippet |
| `png2tray.py` / `svg2traypng.py` | 托盘图标生成 | 改托盘图标 |
| `_test_guardv15.js` / `_test_v16.js` 等 | guard 逻辑单测 | 改 guard 时 |
| `backups/`（gitignore） | asar / HAP / so 的历史备份 | 回滚用，别删 |

### 2.4 `docs/`（文档中枢，规范全在这）

| 文件 | 唯一职责 | 读它的时候 |
|---|---|---|
| **`STATUS.md`** | ★★ **当前状态的唯一真相源**：基线 md5 / HAP / 在办 / 阻塞 | **接手第一件事读它** |
| **`README.md`**（docs 内） | 工作流：接手清单 / 一轮标准动作 / 推送纪律 / 文档耐久规则 | 接手第二件事读它 |
| **`PLAYBOOK.md`** | ★ 可复用经验：红线 / 环境坑 / asar 操作 / **测量陷阱** / 探针清单 | 动手前读；踩坑就加 |
| **`UPSTREAM.md`** | 上游版本对照 / 迁移 SOP | 跟进上游时 |
| **`TASKS.md`** | 任务台账（ID / 优先级 / 判据 / owner） | 找活 / 交活 |
| **`LOGBOOK.md`** | AI 活动流水账（每轮一行） | 每轮结束追加 |
| **`sessions/`** | 单轮详细过程（本文就在这） | 深挖某个专题 |
| `reference/` | 专题资料（17 份，数字过期但逻辑可读） | 同类问题时先搜 |
| `history/` | 历史日志（daily 23 份 + full 完整版） | 考古 |

### 2.5 `resources/` / `logs/` / `share/`（gitignore 或归档）

- **`resources/`**：上游源码 clone、官方安装包、图标。`upstream-asar/` 里有两个权威上游 asar：`v1.20.0-3-app.asar`(md5 `e9681e7b`)、`v1.21.0-2-app.asar`(md5 `ac7d2a18`)。**迁移/比对时以这里的为准**。
- **`logs/`**：真机日志。命名 `This PC-<时间戳>-hilog.txt` + `cppcrash-*` / `jscrash-*` + `export-*` 目录。**排查问题看这里**。
- **`share/reports/`**：★ 单轮专题报告（证据价值最高）。卡顿、白屏、全屏退出、guard 的根因全在这。
- **`share/README.md`**：跨线排队入口——**谁要动 asar 先在这里报**（防止多线撞车）。

---

## 三、必须遵守的规范（违反会毁掉项目）

> 完整版在 `docs/README.md` §五、`docs/PLAYBOOK.md`。以下是红线中的红线。

### 3.1 git / 交付纪律

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH   # 系统 git 是包装器，execve 会被拒(rc=126)
export HOME=/storage/Users/currentUser                          # 不设会 SSH publickey denied

# 每轮结束必须：
git add -A && git commit -m "<类型>(<标签>): <一句话>（asar <md5前8>或'无改动'）"
git push github main && git push gitcode main    # 两端都要推；卡住就重试，别丢
```
- **提交信息带 asar md5 前 8 位**；
- **每轮必须落盘 docs（STATUS + LOGBOOK + sessions）+ commit + push 双远端**（主人的硬性要求）；
- `push` 常卡住（LFS 传几十 MB），用 `GIT_SSH_COMMAND` 加 `ServerAliveInterval=10`，或用后台任务重试；
- 🔴 **禁止 `git checkout -- .` / `reset --hard` / `clean -fd`**：仓库没有别的备份，ArkTS 两个月改动只在工作区。要回滚用 `git revert` 或 `tools/backups/`。

### 3.2 asar 操作铁律

1. **只用 `tools/patch_asar.py` 写 asar，禁止手算 `data_start`**。
   - 正确公式：`data_start = 8 + header_buf_len`；不是 `16 + json_len`；
   - **不要求 4 字节对齐**（上游原版也不对齐）；
   - **`integrity.hash` 对不上是正常的**（运行时不校验）。
   - 曾因算错公式把好包误判成"损坏"，白白回滚一轮。
2. **preload = `preload_header.bin` + `media-bridge-snippet.js`，必须增量改**，改完 `node --check`。
3. **构建源目录禁止留 `.bak`**（会整目录打进 HAP，曾多带 72MB×2）。构建前 `find ... -name '*.bak*' -exec mv {} tools/backups/ \;`
4. **改完必跑**：`node --check` + `verify_patches.py`（67/67）+ 构建 + `verify_hap.py`。

### 3.3 测量与日志陷阱（**最容易得出错误结论的地方，务必读**）

| 陷阱 | 真相 |
|---|---|
| **`status received` 判断卡顿** | ❌ 播放中它本是 **5 秒节流上报**。量到的"5~6秒"是上报周期不是卡顿。真卡顿只看 `probe=guard`(nudge/fired/giveup) + `probe=perr/psnap` |
| **`hilog-app.txt` 漏渲染子进程** | 渲染子进程名 `os_electron:Native_libadapter1`，不含 bilibili/Electron，**app 日志匹配不到**。`DequeueOutput failed` 在 app 日志 0 次、full 日志 101 次。**卡顿/解码/GPU 必须看 `hilog-render*.txt`** |
| **探针 0 次 ≠ 没执行** | 可能被开关关掉（`METHOD_LOG_ENABLED=false` / `PERF_DIAG=false` 等），或**这探针名根本不存在** |
| **解码器报错 ≠ 用户卡顿** | `DequeueOutput failed` 94 次里只有 **5 次**对应真卡死，其余位置照常推进。**判真卡顿看 guard 探针命中** |
| **`METHOD_LOG_ENABLED=false`** | `@LogMethod` 装饰的方法不打日志，**不能用"有没有日志"判断某方法是否被调用** |

**合法探针只有 27 个**（源码核对）：
`adblock bridgeport caps csshide ctrlvis cvr diag exec found fsexit guard hidepause hooked httperr mcap paths perr procfs procperf procpid psnap send splash theme unload warmshow winop`
**不存在、常被误写**：`stall` `v11` `v12` `share` `pad-pause` `boot-stale` `renderlimit` `player-info` `currentTime` `buffered`。

### 3.4 环境坑

- **HarmonyOS DSH 环境全盘搜文件禁止 `find / -xdev`**：`/`(设备14) 与 `$HOME`/`/data`(设备66699) 是不同挂载点，`cpf_probe` 在 `/data` 下会被漏掉。
- Python 偶发"桥调用失败"用 `runpy` 变通（`sys.argv[0]` 放 `'x'`）。
- 构建：`unset NODE_OPTIONS`；`node <devecocli>/cli.js build --product default --build-mode debug`（约 30s~3min）；**同时只能一个构建**，否则 "Another build is already running"。
- 产物：`codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap`

---

## 四、日志 → 问题的**证据映射**（主人要的核心）

> 每个问题都写：现象 → **哪份日志的哪句话** → 我们的结论（假设！）→ 请复核什么。
> 日志都在 `logs/`。`grep` 时用 `grep -a`（这些文件有二进制字节）。

### 4.1 🔴 音频问题（`PumpSamples failed, callback_ is nullptr`）

**现象**：播放中音频崩，位置突然归零（如 551→0），播放中断/卡住。

**日志证据**（`logs/export-*` 的 hilog）：
```
I .../chromium: [...:INFO:ohos_audio_output_stream.cc(359)] PumpSamples failed, callback_ is nullptr
E .../chromium: [...:ERROR:ohos_audio_output_stream.cc(302)] ohos audio render error happened
```
- 统计过：**56 次 INFO，56 次 ERROR，56/56 次 INFO 后 0-3 行内紧跟 ERROR**；
- 其中 **40/56 次**发生在 `AudioInterruptService` 日志 ±2 秒（音频焦点切换）内。

**我们的结论（请复核，尤其是"真凶"那一跳）**：
- 【已证实】`callback_` 是 Chromium 的 `AudioSourceCallback*`，`PumpSamples failed...` 是 **INFO 日志，说明空指针保护已存在**（`if(!callback_){LOG(INFO);return;}`）——**它不是崩溃点**。
- 【已证实】真正致害的是紧随的 `ReportError()` 里的 `callback_->OnError(AudioSourceCallback::ErrorType::kUnknown)`——**位置归零是它触发的**。
- 【推断·证据强】触发因素是**音频焦点中断**导致的 use-after-stop 竞态：Stop() 清空 `callback_` 后，已入队的定时器/NDK 回调还在跑。
- 【已证实·字节级】这是 OHOS fork 独有的 `media/audio/ohos/ohos_audio_output_stream.cc`，Linux/Win/Mac 走 Chromium 上游 in-tree 后端（ALSA/WASAPI/CoreAudio），所以没有。**换 CPF v34.8.6 也没修**（字符串仍在，内核逐字符相同）。

**请重点复核**：
1. **"真凶是 OnError"这一跳我们只有源码+时序相关性，没有实机抓到 OnError 调用栈**。能否找到更直接的证据？
2. 我们说"换 so 治不好"——但换了 v34.8.6 后**还没专门复测音频**（当时为了赶进度）。请在新包上重新验证：音频崩到底还在不在、频率如何。
3. **根治可能**：本机 `cpf_probe/libelectron/lib.unstripped/libelectron.so`（1.12GB 带符号）里 `ReportErrorInternal` 可调。我们提出过**二进制补丁掐掉 `OnError(kUnknown)`**（4 字节 NOP，不改长度）——但没做。**请评估这条路是否可行、风险多大**。
4. 我们判断"ArkWeb AVPlayer 绕行"成本 5-10 倍不可行——**请独立判断**。关键未知：B站前端 `lib/core.js`（10MB）里 dash.js + MSE + `blob:` URL，AVPlayer 能否接管？

### 4.2 🔴 视频播放 / 解码器僵死（真卡顿）

**现象**：点开视频卡在 0.x 秒不动；或播放中位置冻结。

**日志证据**（**必须看 `hilog-render.txt` / `hilog-render-err.txt`，app 日志看不到**）：
```
OhosVideoDecoder::DequeueOutput failed
QueueInput[WiseplayDRM] wait for key
```
- 2026-12-07 现场：102 次 `DequeueOutput failed` + 34 次 `wait for key`，**精确命中 16:13 卡顿时段**；
- **关键**：整页重载成功后 4 秒（16:13:34）解码器**再次僵死**——说明"重载=唯一解"的历史结论需要修正。

**我们的结论（假设）**：
- 【已证实】`WiseplayDRM` 解码器僵死是 16:13「播放不出来」的直接原因。
- 【已证实】属于黑盒 `libelectron.so` 层面，app.asar 层碰不到。
- 【推断】guard v15 的轻推/重载能救一部分场景，但救不了"重载后再僵死"。

**请重点复核**：
1. **重新设计救场**：我们明确留了 P0 未做——"重载不够用，需测：重载+强制换源？还是必须销毁重建播放窗？"判据：卡顿时 `hilog-render.txt` 出现 `wait for key` 后，救场动作能让其 10s 内消失。
2. **把解码器僵死检测接进 guard**：preload 读不到 render 日志，我们提议用 `video.webkitDecodedFrameCount` 停滞作代理判据——请评估可行性。
3. 我们说"94 次报错只有 5 次真卡死"——请在当前包上重新测这个比例（可能随版本变化）。

### 4.3 🔴 开屏 / 启动白屏播放页（warm-show）

**现象**：打开软件先蹦一个白屏播放页，关掉才是主窗。

**日志证据**（`logs/export-20261203-160058/`）：
```
WMS 激活 EntryAbility persistentId:304 isNewActive:false   ← 恢复既有窗口会话，非冷启动
probe psnap: rs=complete&app=1&n=527&title=undefined&frames=0   ← DOM骨架在(527节点)但无video/iframe
probe diag: total=527&video=0&ff=0 (30s周期)               ← 页面内0个video，前端已死
```

**我们的结论（假设）**：
- 【已证实】不是"启动多开播放页"的新 bug，是**上次会话遗留的隐藏播放窗 + 页面已死**：关窗=hide 不销毁（设计如此），退后台后这个隐藏窗页面的 Vue 前端死了（壳在魂没），系统唤醒时按"上次前台窗口"恢复，把它端了出来。
- 已做 `fix(warm-show v1)`：窗口显示后自愈（探测预算 5→20 次、间隔 1s→3s、连续确认 2→1 次），在托盘重启场景凑不齐的问题上修过一轮。

**请重点复核**：
1. 我们**只修了"显示后自愈"，没动"为什么被创建/显示"**。方案 A（死壳活性探测+ping/pong+reload）、B（隐藏时长门禁）、C（关窗语义升级为真销毁）我们推荐 A——请独立判断哪个更对。
2. 主人说"点托盘会重启"——日志显示**进程没重启**（同一 pid），是被 `boot-early-show` 提前显示。**与主人观感不同**，请复核。

### 4.4 🔴 换 so 后黑屏 / 同层渲染（NodeHandle）

**现象**：换 v34.8.6 后，窗口起来了、不崩了，但**全黑**。

**日志证据**（`logs/This PC-1796903489-hilog.txt`）：
```
页面其实加载完了：event=splash → splashReady broadcast → Search page ready!
窗口/资源也正常：Main window created! / Get surface id / 87s 内 assets 持续加载
新旧路径对比：
  旧 so: XComponentManager::Initialize idStr: browserN:xcomponent ×5（普通 XComponent）
  新 so: NodeHandleImpl Initialize success ×1、上面那行 ×0（ContentSlot 同层渲染）
```

**我们的结论（假设）**：
- 【已证实】黑屏不是渲染坏了，是壳没注册 `AppWindow.Bind`/`AppWindow.UnBind` 两个 JS 绑定函数——C++ 侧靠它取 NodeContent，函数不存在→调用落空→surface 建了但没内容。**日志一个字报错都没有**（warn 在没搬过来的方法里）。
- 已修（`ed273ef`）：`AppWindowAdapter` 注入 NodeHandleManager + 补 bind/unbind；`AppWindowAdapterBind` 注册两个函数。

**⚠️ 请重点复核——我们发现了一个新的、没修的同类崩溃**：
- 在 **`logs/cppcrash-...-20261211114850036.log`**（12-11 11:48，即黑屏修复**之后**）里又抓到 SIGABRT：
```
LastFatalMessage:[OnSurfaceCreated] crash occured on callback: 0x5bc432eea0
#05 XComponentManager::OnWidgetAvailable
#06 NodeHandleXComponentImpl::OnSurfaceCreated()+172
#08 XComponentPattern::OnSurfaceCreated
```
- 触发点在 hilog 里紧跟 `XComponentManager::Initialize idStr: browser3:subXcomponent`（**子窗口 subXcomponent**，不是主窗 browserN:xcomponent！）。
- 我们查到 `WebNodeHandleSubWindow.ets` 里 `addNodeContent(this.params.id, ...)`，而 `SubWindowAdapter` / `SubWindowAdapterBind` **没有 getNodeContent / bind 的回传链**（和主窗之前的坑同型）。
- **这是我们的假设，请独立验证**：这个 crash 是不是子窗口路径的 NodeContent 回传缺失？和主窗黑屏是否同源？上游新包里 `SubWindowAdapter.ets` 也没有 getNodeContent（我们查过），所以**可能不只是"没搬"，而是需要自己设计**。

### 4.5 🟡 全屏退出慢 / 不缩窗（fs-exit）

**日志证据**（`share/reports/REPORT-FSEXITV3-2026-12-05.md`）：
```
probe fsexit tag=exit page=0 win=1        ← 网页退了，窗口仍全屏
...2.26秒后... WMS OnWindowStatusChange(FLOATING) ← 系统才还原
```

**我们的结论**：【已证实】Electron→ArkTS 的 `unMaximize` 路径在部分场景不执行；已做 `fix(fs-exit v3)` 三级复验（t+700/1500/2600ms）在主进程侧补发。**注意**：`@LogMethod` 是关的，不能用日志判断方法是否调用。

**请复核**：v3 之后是否还有残留？主人说"启动/播放页补丁失效之类"，全屏退出可能是其中之一，请实测。

### 4.6 其它待查（我们有记录但没深挖）

| 项 | 日志特征 | 状态 |
|---|---|---|
| 状态栏 pixelmap 超限 | `exceeds the limit` ×26（StatusbarManager，非托盘路径） | 🟡 主人无体感，判为噪音——**请复核是否漏了托盘 v2/v3 同款修复** |
| `close-watchdog` 无埋点 | 300ms 看门狗代码在但一行不打 | 🟡 建议补 1 行埋点 |
| `GetBrowserCloseResponse timeout` | 关 universal 窗后 2.7s | 🟡 判断是正常兜底还是异常 |
| GPU 清理错误 `1901005` | 本轮归零 | 🟢 历史判"黑盒不可修"——**请复核是否其实修好了** |
| `main.log` / `renderer.log` 读不到 | `gather-logs -b` 对 `files/logs/` 无权限 | 排查能力问题 |

---

## 五、⚠️ 我们可能判断错的地方（请优先挑战这些）

主人特别希望"新思路"，所以我们把**自己信心不足的结论**列出来，请优先独立验证：

1. **"换 so 治不了音频"**——字节级证据是硬的（字符串在、内核同版本），但**换 so 后没有专门复测音频**。也许新 so 的时序变了，崩溃频率 actually 降了？请实测。
2. **"OnError 是真凶"**——只有源码+时序相关性，没有实机调用栈。也许还有别的能让位置归零的路径。
3. **"ArkWeb AVPlayer 不可行"**——我们判成本 5-10 倍，但没验证 B站是否对所有视频都返回可接管的单 URL（DASH 是前端 dash.js 组装的）。这是关键未知，值得实测。
4. **"二进制补丁"我们没做**——技术上可行（有 unstripped 符号），风险可控。我们因为赶进度搁置了，不是判死。
5. **"解码器僵死不可修、只能靠 JS 救"**——这是黑盒层的判断，但也许换一条解码路径（如软解）能绕开？没验证。
6. **"status received 是节流"**——我们据此否定了大量"卡顿"报告。请确认这个节流逻辑在当前版本还在（版本会变）。

---

## 六、构建 / 验证 / 回滚 完整命令

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos

# ——接手自检（按顺序）——
md5sum codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar
git log --oneline -3 && git status --short
python3 tools/verify_patches.py --expect-md5 5b54c758   # 期望 67/67
python3 tools/verify_hap.py     --expect-md5 5b54c758

# ——构建——
unset NODE_OPTIONS
find codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile -name '*.bak*' \
  -exec mv {} tools/backups/ \;     # 构建前清 .bak（必做）
cd codes/bilibili-electron-HarmonyOS
node /storage/Users/currentUser/.deveco/bin/devecocli build --product default --build-mode debug
cd ../..
python3 tools/verify_hap.py --expect-md5 <新md5>
unzip -l codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap | grep -c bak   # 必须 0

# ——抓日志（在用户的系统终端跑，hdc 沙箱内不可用）——
sh tools/gather-logs.sh --start
# ... 复现问题 ...
sh tools/gather-logs.sh --stop      # 产出 logs/export-<时间戳>/

# ——回滚——
git revert <commit>                          # 壳代码回滚（首选，别用 reset --hard）
cp tools/backups/app.asar.bak-<md5> codes/.../resfile/resources/app.asar   # asar 回滚
# so 回滚：cp tools/backups/so-old-20261210/*.so .../electron/libs/arm64-v8a/
# 或装桌面回退包 bilibili-HMOS-基线包-a3365fcb-20261208.hap（旧 so，能显示但视频页有问题）
```

**当前包**（桌面）：`bilibili-HMOS-新so-v34.8.6-同层渲染修复-20261210.hap`（326,929,196B / md5 `99e2735f`）。
**日志判据**（黑屏修复是否生效）：`grep -a 'bind node handle' logs/This*PC-*-hilog.txt` → 应有 `bind node handle ok for idbrowser1`。

---

## 七、外部资源地址

| 资源 | 地址 |
|---|---|
| B站前端上游（MIT） | https://github.com/msojocs/bilibili-linux （asar 从 releases 取 v1.21.0-2） |
| 鸿蒙壳原始来源（停更） | https://github.com/5-Super-Rookie-5/bilibili-electron-HarmonyOS |
| 现用运行时（CPF 预编译包） | https://gitcode.com/CPF-Electron/Electron/releases/download/v34.8.6/v34.8.6-20260929.1-release.zip |
| 运行时源码仓（官方指导） | https://gitcode.com/openharmony-sig/electron （注意：指导项目，**无预编译 release**） |
| OHOS Chromium fork（音频 bug 源头） | https://gitee.com/openharmony-tpc/chromium_src |
| 本机 so 解包产物 | `/data/storage/el2/base/haps/entry/files/cpf_probe/`（含 `lib.unstripped/` 1.12GB 带符号） |

---

## 八、给 devecocode 的行动建议（不是命令，是建议）

1. **先别改代码**。按 §六做自检，确认基线，然后**自己复现一遍**主要问题（音频、视频卡顿、开屏白屏），形成你自己的判断。
2. **对照 §四的证据映射**，一致的交叉验证，不一致的以你的证据为准——**尤其挑战 §五那 6 条**。
3. 排查顺序建议：音频（最重要）→ 视频卡顿/解码器僵死 → 4.4 的子窗口崩溃（新发现，可能好修）→ 开屏白屏 → 其余。
4. **每个问题都要有"通过判据"**（日志里出现/消失哪句话），别用体感判断。
5. 改完按 §三.1 落盘 + commit + push 双远端。有问题随时问主人。

---

## 九、一句话总结

> 项目能跑，三层架构清晰，67 条断言兜底。**但音频、解码器僵死、开屏白屏、子窗口崩溃都还没根治**，且有几处我们的判断可能是错的（§五）。
> **这份交接是地图不是边界——请独立验证，欢迎推翻我们。**

---

*交接人：bug 线对话｜2026-12-12｜主人原话：「不要把你们调查的结果当成是确凿的根源……说不定会焕发出来一些新思路」*
