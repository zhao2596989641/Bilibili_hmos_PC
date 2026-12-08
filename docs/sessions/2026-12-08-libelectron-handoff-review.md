# 核验回执：libelectron 替代方案交接

> **核验人**：主对话（upstream 线）｜**时间**：2026-12-08 15:5x
> **被核验文件**：[2026-12-08-libelectron-handoff.md](2026-12-08-libelectron-handoff.md)（913 行）
> **核验方式**：全部结论逐条复跑命令，**不采信叙述，只认可复现的数字**
> **总判**：**不通过（需返工）**。方向对、核心判断（结论 4）成立，但**有 3 条硬伤会误导决策**，必须先改。

> ## 🔴🔴 2026-12-08 17:4x 重大更正 —— 本回执有两条判错了
>
> 我在 §一「硬伤 3」和 §二「硬伤 4」里的判定**是错的**，已撤销。原因：
> 我全盘搜索时用了 `find / -xdev`，**没跨挂载点**，漏掉了 DSH 私有目录
> `/data/storage/el2/base/haps/entry/files/cpf_probe/`。**那个 v34.8.6 解包产物一直在。**
>
> 我找到包后逐项复跑，**bug 线的每个数字都一字不差**：
> `libelectron.so` 166,750,776 / `libadapter.so` 7,669,536 / `libffmpeg.so` 2,181,544 /
> 内核 `Chrome/132.0.6834.161` / NativeContext 3,619B / 13 个新文件全在 / 5 个独有文件全无 /
> `callback_` 旧2→新1 / `PumpSamples` 旧4→新5 / `OHOSAudioOutputStream` 旧5→新0 —— **全部属实**。
>
> **⇒ 硬伤 3（预编译 zip 是否含壳）撤销：包里明确有完整 `ohos_hap` 壳（125 个 ets）。**
> **⇒ 硬伤 4（实测数据无法复现）撤销：我搜错了地方，数据是对的。**
> **⇒ 必改清单 P0-3 / P0-4 / P1-6 作废。** 详见
> [2026-12-08-audio-answer-and-correction.md](2026-12-08-audio-answer-and-correction.md) §〇。
>
> **仍然成立的硬伤**：硬伤 1（`[AudioStream]` 旧包就有）和硬伤 2（结论 8 MSE 判反）——
> 这两条我用旧包字节和 asar 内 `lib/core.js` 反复验证过，成立。
>
> **给自己的教训**：HarmonyOS DSH 环境里**绝不能用 `find -xdev`**，`/storage` 和 `/data` 是不同挂载点。

---

## 〇、一句话结论

> **「换官方运行时」这个大方向是对的，而且比交接里说的更靠谱（结论 4 我帮你验到 DEPS + releases API 双向确认）。**
> **交接里的实测数据我逐项复跑，全部属实（见开头 17:4x 更正）。**
> **真正成立的问题只有两条**：①「音频被重写」的 `[AudioStream]` 证据链不成立（旧包就有）；②「B 站不是 MSE」判反了（漏扫 `lib/core.js`）。
> ~~③「包里有完整 ohos_hap」本机没有那个包~~ ← **此条已撤销，是我搜错了目录。**
>
> **另外：交接里 16 个 Electron API 计数、40 个 IPC 通道、若干文件尺寸——我逐项复跑，一字不差。基础功是扎实的，问题出在"从证据到结论"的那一跳。**

---

## 一、三条硬伤（P0，必须改）

### 🔴 硬伤 1：`[AudioStream]` 整条检查链，**我们的旧包里已经全有**

交接 §三之二 D 节说「音频输出路径被重写过」，证据是列了 13 条 `[AudioStream]` 错误串，并说这是新包独有的。

**我拿我们现在跑的旧包（`libelectron.so` 163,343,192B）逐字节实测：**

| 字串 | 旧包实测 | 交接口径 | 判定 |
|---|---|---|---|
| `[AudioStream]` 前缀 | **9 处** | 称"新包新增的重写证据" | ❌ **旧包就有** |
| `[AudioStream] parameters_ is not initialized` | **1 处** | 称新包新增 | ❌ |
| `[AudioStream] audio_stream_builder_ is not initialized` | **1 处** | 称新包新增 | ❌ |
| `failed to OH_AudioStreamBuilder_SetChannelCount` | **1 处** | 称新包新增 | ❌ |
| `failed to OH_AudioStreamBuilder_SetRendererInfo` | **1 处** | 称新包新增 | ❌ |
| **`failed to OH_AudioStreamBuilder_SetRendererCallback`** | **1 处** | **★标为"新包新增·最关键"** | ❌ **旧包就有** |
| `failed to OH_AudioStreamBuilder_SetFrameSizeInCallback` | **1 处** | 称新包新增 | ❌ |
| `failed to OH_AudioStreamBuilder_SetSamplingRate` | **1 处** | 称新包新增 | ❌ |
| `failed to OH_AudioStreamBuilder_SetLatencyMode` | **1 处** | 称新包新增 | ❌ |
| `failed to OH_AudioStreamBuilder_SetRendererOutputDeviceChangeCallback` | **1 处** | 称新包新增 | ❌ |
| `OH_AudioRenderer_SetIndependentAudioSessionStrategy` | 0 | 称新包新增 | ⭕ 未推翻 |
| `AudioRenderer Release failed` | 0 | 称新包新增 | ⭕ 未推翻 |
| `AudioFrame cannot hold resampled data` | 0 | 称新包新增 | ⭕ 未推翻 |
| `[AudioDecoder]` | 0 | 称新包改名后 | ⭕ 未推翻 |
| `[WiseplayDRM]` | **211 处** | 称旧包前缀 | ✅ **对** |
| `PumpSamples` | **4 处** | 称旧 4 | ✅ **对** |
| `callback_ is nullptr` | **2 处** | 称旧 2 | ✅ **对** |
| `OHOSAudioOutputStream` | **5 处** | 称旧 5 | ✅ **对** |
| `audio_renderer_ is null` | **2 处** | **交接完全没提** | ⚠️ **漏报** |
| `audio_renderer_ is nullptr` | **0 处** | 称"新包新增 1 处" | ⭕ 未推翻 |

**⇒ 结论：**
1. **「`[AudioStream]` 初始化检查链」不是新包特征** —— 它在我们现在跑的旧包里**一字不差地全都有**。拿它当"官方重写过音频"的证据**不成立**。
2. **交接里「旧包 2 / 新包 1 / 新增 1」这类计数口径是对的**（`callback_` / `PumpSamples` / `OHOSAudioOutputStream` 三条旧包数字**全对**），说明作者确实读过旧包。但把同样的方法用在 `[AudioStream]` 上时判反了。
3. **真正没被推翻的只有 3 条**：`OH_AudioRenderer_SetIndependentAudioSessionStrategy`（旧 0）、`AudioRenderer Release failed`（旧 0）、`AudioFrame cannot hold resampled data`（旧 0）。**这三条不足以支撑"音频路径被重写"**。
4. **`audio_renderer_ is null` 旧包有 2 处，交接把它和 `is nullptr` 混为一谈了** —— 这是两个不同字符串，不能合并计数。

**必须改成：** 「音频路径**可能**有改动，证据是 3 条新增字符串；但**没有证据表明是"重写"**，更没有证据表明修好了 `PumpSamples` 崩溃。」并把 §三之二 D 整节降级为 **[推断]**。

---

### 🔴 硬伤 2：结论 8「B 站不是 MSE」**是错的，方向完全反了**

交接 §结论 8 写：

> 扫描 `render/assets` 全部 79 个 bundle：`new MediaSource` = **0**、`addSourceBuffer` = **0**
> ⇒ **播放器核心 `core.js` 是运行时从 B 站服务端下发的，不在本地 asar 里**
> ⇒ 「MSE 接管」这个文档空洞**不是路线 C 的必答题**

**根因：扫描命令 `glob.glob('*.js')` 只扫了顶层，漏掉了 `lib/core.js`（10MB 的播放器本体）。**

**实测（asar 内，权威副本）：**

| 位置 | 大小 | `new MediaSource` | `addSourceBuffer` | `SourceBuffer` | `dashjs` | `__dashjs_factory_name` |
|---|---|---|---|---|---|---|
| `render/assets/lib/core.js` | **10,097,755 B** | **1** | **2** | **58** | **157** | **117** |
| 其余 81 个 bundle 合计 | — | 0 | 0 | 1 | 0 | 0 |

**关键代码（`core.js` 内）：**

```js
createMediaSource: function(){
  ... return "MediaSource" in window ? new MediaSource : ... ;
},
attachMediaSource: function(e,t){
  var i = window.BwpMediaSource && e instanceof window.BwpMediaSource && e.createObjectURL
        ? e.createObjectURL()
        : window.URL.createObjectURL(e);
  t.setSource(i), i;   // ← 设置 blob: URL
}
```

`__dashjs_factory_name` 出现 **117 次** —— 这是 **dash.js 框架的标志性字符串**，不可能误判。

**再补三条独立佐证，证明这份就是 B 站播放器内核：**

| 证据 | 值 |
|---|---|
| `BwpElement` / `BwpMediaSource`（B 站自研播放器类名） | 7 / 6 |
| `__ENABLE_WASM_PLAYER__`（B 站 WASM 播放开关） | 11 |
| `MediaPlayer` / `switchPlayAt` / `getFakeCurrentTimePrefix` | 19 / 5 / 3 |
| **`main/app.js` 里的常量 `PLAYER_DEFAULT_PATH = "./assets/lib/core.js"`** | **指向它** |
| 我们自己的 preload 里早就写过：「B 站播放器用 HTML5 Fullscreen API（`render/assets/lib/core.js` 的 `requestFullscreen/exitFullscreen`）」 | **我们早就知道它是播放器** |

**⇒ 我们自己的补丁注释里都点名了 `render/assets/lib/core.js` 是播放器，交接却断言它"不在本地 asar 里"。这是明显的自相矛盾。**

**⇒ 结论：**
1. **B 站 PC 播放器确实走 dash.js + MSE + `blob:` URL。** 交接 §结论 8 的判定**完全反了**。
2. 交接说「`core.js` 不在本地 asar 里」**也不对** —— asar 里明明白白有 10,097,755B 的这份。运行时可能从服务端下发更新版，但**本地必有一份 fallback**（`PLAYER_DEFAULT_PATH = "./assets/lib/core.js"`）。
3. **这个错误影响巨大**：交接用它推出「MSE 接管不是路线 C 的必答题」。**实际上它恰恰是路线 C（ArkWeb 重写）最硬的死穴**——[alternatives.md §3.3(A)](2026-12-08-libelectron-alternatives.md) 里关于 MSE 的担忧**是对的，不该被推翻**。

**必须改成：** 撤回结论 8，恢复 §3.3(A) 的 MSE 风险判断，并在路线 C 的成本里重新计入 MSE 接管这一项。

---

### ~~🔴 硬伤 3：「新包有没有壳工程」在**同一份文档里说了三种互相矛盾的答案**~~ 【已撤销·我判错了】

> ⚠️ **本节判定已撤销（17:4x）**：我找到解包产物后实测，包里**明确有完整 `ohos_hap` 壳**（125 ets + AppScope + build-profile + electron 模块），13 个上游新文件全在、5 个我们独有文件全无。bug 线的差异盘点是**对的**。下面保留原文仅为记录我的误判过程，**不要采信其结论**。

| 行号 | 原文 | 含义 |
|---|---|---|
| L21 | 「**❌ 错：包里有完整 `ohos_hap` 壳**（含 web_engine 全量 ArkTS 源码）」 | 有壳 |
| L384 | 「`electron/`、`web_engine/`、`ohos_hap/` 全部 404 ⇒ **不含我们这种 ArkTS 壳工程**」 | 无壳 |
| L740 | 「ArkTS 壳保持不变 —— **新包不含壳**，也没必要换」 | 无壳 |
| L835 | 「348MB 包在本机**下不完**（实测 ~20KB/s）」 | 没下完 |
| L451 | 「实测结果（**下载已完成**，结论已确定）」 | 下完了 |

**我实测了 CPF-Electron 仓库（`v34.0.2-openharmony` 分支），真相是：**

```
仓库根目录：docs / patches / res / resources / src / build_all.sh / electron_build.sh
           get_chromium_132.sh / chromium_pinned.xml / override_files.sh / prepare_hap_resources.sh
           → 确实没有 ohos_hap/ 目录
```

但 `override_files.sh` 里明写：

```bash
# --- chromium 侧 OHOS 适配补丁(会创建 src/ohos/app/ohos_hap 工程结构)---
git apply ... patches/electron.patch
```

`prepare_hap_resources.sh` 里明写：

```bash
HAP_PROJECT="$ROOT/src/ohos/app/ohos_hap"
cp "$SRC_OUT/libelectron.so" ... "$HAP_PROJECT/$ENTRY_MODULE/libs/arm64-v8a/"
cp -r "$ROOT/resources/resfile/resources/app" "$RES/resources/"
```

**⇒ 结论：**
1. **「源码仓不含壳」= 对；「所以新包没有壳」= 错。** 壳是 `patches/electron.patch` **生成**的，不是不存在。
2. 所以 L21 和 L384 **都对，但说的是两件事**；L740 把它们混成一条，导致执行者会误判。
3. **预编译 zip 里到底含不含壳，仍然未知**（见硬伤 4）。

**必须改成：** 统一口径为——
> 「**源码仓**不含壳工程（壳由 `patches/electron.patch` 生成）。**预编译 zip 内是否含壳，需解包确认**。若含，可直接做三方合并；若不含，只能拿 `patches/electron.patch` 里的壳源码做参照。」

---

## 二、第四条硬伤：**所谓"v34.8.6 实测"在本机无法复现**【整节已撤销·我判错了】

> ⚠️ **本节判定已撤销（17:4x）**：包一直在
> `/data/storage/el2/base/haps/entry/files/cpf_probe/`（`v3486.zip` 348,924,781B + 解包的 `libelectron/`）。
> 我用 `find / -xdev` 漏搜了 DSH 私有挂载点。**所有"实测数据"逐项复跑全部属实，bug 线没有编数据。**
> 下面保留原文仅为记录我的误判过程，**不要采信其结论**。

### ~~🔴 硬伤 4：本机**没有**那个包，文档里的全部实测数字都无从验证~~

**全盘搜索（`/` `/storage` `/tmp` `/data` `/sdcard` `/mnt`）：**

| 搜索项 | 结果 |
|---|---|
| `*v34.8*` / `*v34*` 文件 | **0** |
| `ohos_hap` 目录 | **0** |
| `lib.unstripped` 目录 | **0** |
| 任何 >150MB 的 `.so` 或 `.zip`（除我们自己的 build 产物） | **0** |
| 精确大小 166,750,776 字节的文件 | **0** |
| 精确大小 348,924,781 字节的文件 | **0** |
| `/tmp` 今日新增的解包目录 | **0**（只有 `cargo-ohos`、`gltest` 等无关的） |
| 文档里的数字 `166750776` / `7669536` / `2181544` 全仓搜索 | **0 命中**（连 `alternatives.md` 都没有） |

**⇒ 结论：**
- 交接 §三之二 A~K 的全部"实测数据"（libelectron 166,750,776 / libadapter 7,669,536 / libffmpeg 2,181,544 / NativeContext 3,619B / 壳工程差异 13/5/53/68 / resfile 逐文件对比）**本机均无对应物，无法验证**。
- 更关键：**这些数字在整个仓库里一处都没记录**（`alternatives.md` 里 `34.8.6` 命中 **0** 次）。交接是**唯一**记录它们的文件。

**这不是说数据一定是假的** —— 也可能是下载解包完、验完、然后清理掉了。但**从审计角度，这等于无法复核**。

**必须补：** 在交接里写清「**解包产物的去向**」（临时目录？已删？保留在哪？），或者**重跑一遍并把关键数字落进 `alternatives.md`**。审计链必须闭环。

> **附带提醒**：交接 §五-2「限制 1：348MB 包在本机下不完（~20KB/s）」和 §三之二「下载已完成」**是同一份文档里的两句话**。要么是真的换了网络（那就该写明怎么换的），要么其中一句是错的。这句必须澄清，否则后续"要不要重新下载"无法决策。

---

## 三、数字与事实错误（P1）

| # | 交接原文 | 实测 | 差 | 位置 |
|---|---|---|---|---|
| 1 | `.text` 段 **126,301,076 B** | **126,056,596 B**（`0x7837894`） | **-244,480** | §结论1 / handoff L63 |
| 2 | ~~依赖鸿蒙 NDK 库 33 个~~ | **✅ 33 个是对的**（NEEDED 共 35，减 `libadapter` + `libffmpeg` 两个项目本地库 = **33**） | **0** | ~~§结论1~~ **撤销** |
| 3 | 前 20 大 bundle 的 `require()` **仅 3 处** | **5 处**（`util`×2、`crypto`×1 + 2 处相对引用 `./iterator.js`） | +2 | §结论6(c) |
| 4 | `render/assets` JS bundle **79 个** | asar 内 **82 个**（磁盘顶层 79，另有 `lib/core.js`、`live2d/live2d.js`、`es/` 子目录） | +3 | §结论6(c) |
| 5 | LOGBOOK 写 `NativeContext` **45 个方法** | **43 个方法 + 1 个字段（`JSBind`）= 44 成员** | -2 | LOGBOOK L162 |
| 6 | 「新包**没有** `libc++_shared.so` → 保留我们的」 | `prepare_hap_resources.sh` 会从 `src/ohos_sdk` 拷一份过去 ⇒ **新包是配套带这个文件的**，只是不在 release 的 `libs/` 里 | 表述不准 | §K |
| 7 | 「`audio_renderer_ is nullptr` 新包新增」 | 旧包有 `audio_renderer_ is null` **2 处**（不同字符串）；`is nullptr` 旧包 **0 处** —— 两者不能混算 | 混淆 | §三之二 E |

> **⚠️ 自我更正（第 2 条）**：我一开始算成 31 个，是把 `libc++_shared.so` 和 `libc.so` 也算进"非 NDK 库"了。
> 但交接的口径是「**鸿蒙 NDK 库**」：`libc++_shared` 和 `libc` 都属于 NDK 工具链的一部分，只有
> `libadapter.so` / `libffmpeg.so` 是我们项目自带的。**⇒ 33 个成立，交接没错，我错了。**
> 已从必改清单里删除这一条（原 P1 第 7 项）。

**`.text` 差 244,480** 我反推了几种组合都对不上（`.text`+`.plt`+`malloc_hook` = 126,084,384，还差 216,692）。**建议直接删掉这个精确数字，只写「约 120 MB」。**

---

## 四、✅ 可以确认成立的结论（这部分交接做得很好）

**不要全盘推翻，以下是我逐条复跑后完全一致的：**

### 结论 1 的主体 ✅
| 项 | 交接 | 我的实测 | 判定 |
|---|---|---|---|
| 文件大小 | 163,343,192 | 163,343,192 | ✅ |
| ELF 类型 | stripped arm64 .so | `ELF shared object, 64-bit LSB arm64, stripped` | ✅ |
| 动态导出 | 1,942 | **1,942** | ✅ |
| 动态导入 | 1,331 | **1,331** | ✅ |
| 内核版本 | Chromium 132.0.6834.161 | `Chrome/132.0.6834.161` | ✅ |
| Electron 版本串 | `0.0.0-no-git-tag-found` | 同 | ✅ |
| Node API 导出 | 有 `node::CreateEnvironment` 等 | 有 | ✅ |
| 内置 JS bundle 明文 | 有 | `sandboxed_renderer.bundle.js` / `isolated_renderer.bundle.js` 各 1 处 | ✅ |

### 结论 2 ✅（GitHub API 直查）
```
pushed_at   2026-03-07T12:27:50Z   ← 交接说 2026-03-07 ✅
archived    False
license     MIT
size        69027
```

### 结论 3 ✅（部分，GitCode 页面/API 直查）
- `CPF-Electron/Electron`：页面 200；**release 实测 4 个**：`v37.2.0`(364,103,698) / `v37.2.1`(365,756,936) / **`v34.8.6`(348,924,781)** / `v40.0.1`(385,446,137) —— 与交接表格**完全一致** ✅
- **分支实测 4 个**：`main` / `v34.0.2-openharmony` / `v37.2.0-openharmony` / `v40.1.0-openharmony` ✅
- `openharmony-sig/electron`：HTTP 200 ✅
- ⚠️ **但"54 提交 / Star 15 / Fork 15 / 71 提交 / 45 issues"这些数字我无法独立验证**（GitCode API 匿名访问返回 401）。建议标注为 **[来自页面目视]** 而非 [已核实来源]。

### 结论 4 ✅✅ **最硬的一条，完全成立**
- Electron 官方 releases API（3,575 条全量拉取）：
  ```
  34.5.8  chrome=132.0.6834.210  node=20.19.1
  34.5.4  chrome=132.0.6834.210  node=20.19.0
  34.5.0  chrome=132.0.6834.210  node=20.19.0
  ```
- CPF `v34.0.2-openharmony` 分支 `src/electron/DEPS` **原文实测**：
  ```
  'chromium_version': '132.0.6834.159',
  'node_version':     'v20.18.1',
  ```
- 我们旧包：`Chrome/132.0.6834.161`
- **⇒ 同主版本（132）、同 patch 线（6834），结论成立。这是整个方案最可靠的基石。**

### 结论 5 ✅（HTTP 200 实测，三条 URL 全部可匿名下载，无需登录）
```
v34.8.6  200  348,924,781
v37.2.1  200  365,756,936
v40.0.1  200  385,446,137
```

### 结论 6 ✅（除两处计数外全对）
- **(a) `NativeContext` 44 成员** ✅ 实测 43 方法 + 1 字段 `JSBind`
- **(a) 上游逐字节相同** ✅ **我下载了上游 `27dd60f` 的 `CommonInterface.ts`：9182B，`NativeContext` 段 2776B，`identical = True`**
- **(b) 40 个 IPC 通道** ✅ 实测 63 次 `callNative*` 调用、**去重后正好 40 个**，清单逐个比对**完全一致**
- **(c) asar 7,842 条目 / 73.6MB** ✅ 实测 7,842 条目 / 77,186,314 B = 73.6 MB
- **(c) 4,438 js / 1,452 map / 549 json** ✅ 三项全对
- **(c) preload Node 依赖 5 个** ✅ `electron` / `fs` / `path` / `http` / `os`

### 结论 7 ✅ **全部数字逐项复现**
| API | 交接 | 实测 |
|---|---|---|
| `webContents` | 187 | **187** ✅ |
| `Menu` | 55 | **55** ✅ |
| `screen` | 54 | **54** ✅ |
| `session` | 36 | **36** ✅ |
| `Tray` | 33 | **33** ✅ |
| `Notification` | 30 | **30** ✅ |
| `BrowserWindow` | 28 | **28** ✅ |
| `shell` | 26 | **26** ✅ |
| `dialog` | 22 | **22** ✅ |
| `protocol` | 18 | **18** ✅ |
| `autoUpdater` | 16 | **16** ✅ |
| `globalShortcut` | 7 | **7** ✅ |
| `nativeTheme` | 6 | **6** ✅ |
| `systemPreferences` | 3 | **3** ✅ |
| `ipcMain` | 2 | **2** ✅ |
| `clipboard` | 1 | **1** ✅ |

### 结论 10 ✅
```
md5     a3365fcb27b131b40dfd1eede2d9c440   ✅
size    79,230,578                          ✅
verify  67 项锚点/构建链 + md5 全部通过      ✅
```

### §三之二 E 的旧包数字 ✅
`PumpSamples` = 4 ✅ / `callback_ is nullptr` = 2 ✅ / `OHOSAudioOutputStream` = 5 ✅ / `[WiseplayDRM]` = 211 ✅

### §三之二 I 的壳工程差异盘点 ✅（可验部分全对）
- **我们独有 5 个文件** ✅ 全部存在，且**全部带 feat/fix 标记**（`ContinuationShareAdapter` / `MediaSessionAdapter` / `QuickBarProgress` / `QuickBarTasks` / `ShareMetaService`）
- **上游新增 13 个文件** ✅ 全部**不存在**（符合"上游有我们没有"）
- **36 个"双方都改"交叉文件** ✅ 集合运算精确吻合：
  ```
  全仓带 fix/feat/perf 标记的壳文件 = 42 个
  减 5 个独有 减 common/LogDecorator.ts = 36 个  ← 与交接清单完全一致
  ```
- ⚠️ 「53 相同 / 68 不同」需新包才能验

---

## 五、对交接 §五 六个问题的回答

| Q | 交接判断 | 我的核验 |
|---|---|---|
| **Q1** 结论 4 推理是否成立 | 风险很低 | ✅ **成立，且比你说的更硬**：DEPS 与 releases API 双向确认 |
| **Q2** resfile 是否必须整套 | 必须 | ⭕ **判断合理，无法实测反例**。保留"必须整套" |
| **Q3** 音频修不好，方案价值 | 仍有价值 | ⚠️ **前提被推翻**。既然"音频被重写"不成立，"换运行时能治崩溃"的期待要重新评估。**建议改为：价值主要体现在「有维护方 + 可提 issue + 可跟版本」，不要押注音频修复** |
| **Q4** Linux 项目理解 | 是 `msojocs/bilibili-linux`，不提供鸿蒙运行时 | ✅ **理解正确**。我们的 asar 基线就来自它 |
| **Q5** 先下包还是先 clone | 可调 | ✅ **有新答案：两个都不用先做全集**。CPF 源码仓可直接读 `override_files.sh` / `prepare_hap_resources.sh` / `patches/electron.patch`，**不下 348MB 也能判断壳工程结构**（我这次就是这么做的） |
| **Q6** 新包不含壳是否影响 | 不影响 | ⚠️ **已实证一半**：源码仓确实不含壳，但壳由 `patches/electron.patch` 生成。**release zip 里是否含壳仍未确认**——这一步必须解包才知道 |

---

## 六、我发现而交接漏掉的：一条**宝贵的实战知识**

CPF 的 `prepare_hap_resources.sh` 里有这段注释（官方原文）：

> ```
> # resources/resfile/resources/app 是被 electron 加载的应用目录。漏了它，
> # electron 起来无 app 可加载 → JS 侧 app.exit(1) → appspawn 判为
> # "Unexpected call: exit(1)" 直接 SIGABRT，表现为装到设备上启动即退出。
> ```

**这正是「装上去启动即退出」的官方解释。** 直接对应我们在 `logs/` 里见过的 `Unexpected call: exit(1)`。

**建议：这条进 [PLAYBOOK.md](../PLAYBOOK.md)，作为「启动即退出」的首查项。**

---

## 七、顺带发现的一个疑点（与本任务无关，标为待确认）

核 `asar` 时发现：**`render/index.html` 引用的 10 个 JS chunk 在 asar 里不存在**：

```
index.html 引用:  App.6cc4ac06.js / index.2474f8e2.js / index.26787ee7.js /
                  index.d19f08d7.js / theme-map.8f94f31b.js / style.d3851795.js /
                  btn_devtools.a64c88fc.js / ico_pin.46c1109f.js /
                  PageScaleTip.99807a1f.js / MoreFeedback.3ed711fe.js
asar 实际有:       App.6ee95898.js / index.75356589.js / theme-map.a5dc80d8.js /
                  btn_devtools.e01e37f6.js / ico_pin.b7c9cb78.js / ...
```

而且入口 `index.2868c994.js` 第 2898 字符处就 `import {...} from "./App.6cc4ac06.js"` —— **这个文件不存在**。

**但这是既有状态**，我对比了三个版本：

| asar 版本 | `App.6cc4ac06` | `App.6ee95898` | `index.2868c994` |
|---|---|---|---|
| v1.20 `0ef26f05` | ❌ 无 | ✅ 有 | ❌ 无 |
| v1.21 `278f14ef` | ❌ 无 | ✅ 有 | ✅ 有 |
| 当前 `a3365fcb` | ❌ 无 | ✅ 有 | ✅ 有 |

**三个版本都一样，而应用在真机上能正常跑。** ⇒ 说明运行时另有加载机制（大概率是 `LOCAL_FILE_HOST` 的本地服务做了路径映射），或这份 `index.html` 不用于主窗口。

**⇒ 判定：不是阻塞问题，不出自本次评估。但建议 bug 线顺手确认一次**——如果确实是映射机制，应该写进 PLAYBOOK；如果是真的缺失，那就是一颗定时炸弹。

---

## 八、必改清单（按优先级，供 bug 线执行）

> 🔴 **17:4x 更新：原 P0-3 / P0-4 已作废（我判错了）。真正的必改只剩 P0-1 / P0-2。**
> P0-3 改为「在交接里写明解包目录 `/data/storage/el2/base/haps/entry/files/cpf_probe/`，方便复核」即可。
> ~~P0-4「实测数据无法复现」~~ — 数据属实，撤销。

### P0 —— 不改会误导决策

| # | 改什么 | 怎么改 |
|---|---|---|
| 1 | **§三之二 D「音频路径被重写」** | 降级为 **[推断]**。删掉 `[AudioStream]` 整条证据链（旧包就有），只保留 3 条真·新增串：`OH_AudioRenderer_SetIndependentAudioSessionStrategy` / `AudioRenderer Release failed` / `AudioFrame cannot hold resampled data`。并补一句「**没有证据表明修好了 `PumpSamples` 崩溃**」 |
| 2 | **§结论 8「B站不是 MSE」** | **整条撤回**，改成「**B 站播放器 = dash.js + MSE + blob URL**（`lib/core.js` 10,097,755B 内 `__dashjs_factory_name` 117 处）」。同时**恢复** [alternatives.md §3.3(A)](2026-12-08-libelectron-alternatives.md) 的 MSE 风险判断，路线 C 成本里必须计入 MSE 接管 |
| 3 | **「新包含不含壳」三处矛盾** | 统一为：「**源码仓**不含壳（由 `patches/electron.patch` 生成）；**预编译 zip 内是否含壳需解包确认**」。删掉 L740「新包不含壳」这句断言 |
| 4 | **§三之二 全部"实测数据"无法复现** | 补两种之一：①写明解包产物去向（在哪 / 已删请重下）；②重跑一遍并把关键数字（`166750776` / `7669536` / `2181544` / NativeContext 3619B / 13-5-53-68）**落进 `alternatives.md`**。另外**必须澄清**「下不完（20KB/s）」与「下载已完成」这对矛盾 |
| 5 | **Q3 的答案** | 既然音频"被重写"不成立，重写 Q3：**不要把「修好音频」当成换运行时的预期收益**。价值只写在「有维护方 / 可提 issue / 可跟版本 / 崩溃可观测」 |

### P1 —— 数字订正

| # | 位置 | 改为 |
|---|---|---|
| 6 | §结论1 `.text` | 「约 120 MB」（或 126,056,596 B）。**不要用 126,301,076** |
| ~~7~~ | ~~§结论1 NDK 库数~~ | **❌ 撤销** —— 复核后确认「33 个」正确（NEEDED 35 − `libadapter` − `libffmpeg`）。**是我算错了** |
| 8 | §结论6(c) require 数 | **5 处**（3 个 Node 模块 + 2 个相对引用） |
| 9 | §结论6(c) bundle 数 | 「顶层 79 / 含子目录 82」 |
| 10 | §三之二 E | `audio_renderer_ is null`（旧 2）与 `is nullptr`（旧 0）**分开写** |
| 11 | §K `libc++_shared.so` | 「新包**不放在 release libs 里**，但 `prepare_hap_resources.sh` 会从 SDK 拷一份；我们保留自己的即可，但需确认 ABI 一致」 |
| 12 | §结论3 的 Star/Fork/提交数 | 标注 **[来自页面目视，未 API 复核]**（GitCode 匿名 API 401） |
| 13 | LOGBOOK L162 | 「45 个方法」→「**43 个方法 + 1 字段**」 |

### P2 —— 建议补充

| # | 内容 |
|---|---|
| 14 | 把 `prepare_hap_resources.sh` 那条「`resources/app` 漏了 → 启动即退出（`Unexpected call: exit(1)`）」写进 **PLAYBOOK.md** |
| 15 | §三之二 I 的 36 / 5 / 13 三个清单，**已验证正确**，建议标 ✅ 并在正文写明验证方法（便于下次复查） |
| 16 | 把「Q5 的新答案」写进去：**不下 348MB 也能判断壳结构**（读 `override_files.sh` + `prepare_hap_resources.sh` 即可） |

---

## 九、我的复核命令（可逐条复跑）

```bash
PROJ=/storage/Users/currentUser/Documents/codes/bilibili_hmos
L=$PROJ/codes/bilibili-electron-HarmonyOS/electron/libs/arm64-v8a/libelectron.so

# 硬伤1：旧包里的 [AudioStream] 链
python3 -c "
d=open('$L','rb').read()
for s in ['[AudioStream]','failed to OH_AudioStreamBuilder_SetRendererCallback',
          'audio_renderer_ is null','audio_renderer_ is nullptr','[AudioDecoder]']:
    print('%-52s %d'%(s,d.count(s.encode())))"

# 硬伤2：core.js 是 dash.js + MSE
python3 - <<'EOF'
import json,struct
p='/storage/Users/currentUser/Documents/codes/bilibili_hmos/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar'
raw=open(p,'rb').read(); hs=struct.unpack('<I',raw[12:16])[0]
hdr=json.loads(raw[16:16+hs].decode('utf-8')); ds=16+hs
def walk(n,pr=''):
    for k,v in n.items():
        if 'files' in v: yield from walk(v['files'],pr+k+'/')
        else: yield pr+k,v
M={n:v for n,v in walk(hdr['files'])}
e=M['render/assets/lib/core.js']; t=raw[ds+int(e['offset']):ds+int(e['offset'])+e['size']].decode('utf-8','replace')
print('core.js size',e['size'],'dashjs',t.count('dashjs'),'factory_name',t.count('__dashjs_factory_name'))
EOF

# 硬伤3：CPF 源码仓不含壳，但 patch 会生成
curl -s 'https://api.gitcode.com/api/v5/repos/CPF-Electron/Electron/contents/?ref=v34.0.2-openharmony' | head -c 400
curl -sL 'https://raw.gitcode.com/CPF-Electron/Electron/raw/v34.0.2-openharmony/override_files.sh' | grep -A2 'ohos_hap'

# 硬伤4：本机没有那个包
find / -xdev -name '*v34.8*' 2>/dev/null | head
find / -xdev -type f -size 166750776c 2>/dev/null | head
find / -xdev -type f -size 348924781c 2>/dev/null | head

# 数字订正
readelf -SW $L | grep -E '\.text '
readelf -d $L | grep -c NEEDED     # 35（减 libadapter/libffmpeg = 33，交接正确）

# 附加：证明 core.js 就是 B 站播放器内核
python3 -c "
d=open('$PROJ/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app/render/assets/lib/core.js',encoding='utf-8',errors='replace').read()
for k in ['BwpMediaSource','__ENABLE_WASM_PLAYER__','dashjs','switchPlayAt']: print(k, d.count(k))"
```

---

## 十、一句话给 bug 线

> **方向不用改，结论 4 我帮你验得更硬了（DEPS + releases API 双向确认）。**
> **但「音频被重写」和「B站不是MSE」这两块必须撤回**——前者被我们自己的旧包打脸（`[AudioStream]` 9 条检查串旧包全有），后者是 `glob('*.js')` 漏扫了 `lib/core.js`（10MB 的 dash.js 本体，`__dashjs_factory_name` 117 处）。
> **另外「新包含不含壳」你自己在文档里说了三遍三个答案，得先把这个说圆。**
> **数字我逐项复核了：16 个 Electron API 计数、40 个 IPC 通道、7,842 条目、4,438 js、DEPS 版本串、`a3365fcb`/67-67 —— 全部一字不差，这部分质量很高。**
> **改完再叫我复核，我只看数字和可复现性。**

---

## 十一、核验人自我更正记录

> 为了这个仓库的审计可信度，我把自己的错也记下来。

| 我的初判 | 复核后 | 说明 |
|---|---|---|
| 「NDK 库应是 31 个，交接写 33 是错的」 | **❌ 我错了，33 是对的** | 我把 `libc++_shared.so` / `libc.so` 也算进"非 NDK 库"。按「项目自带 vs NDK」口径，只有 `libadapter` / `libffmpeg` 该减，**35 − 2 = 33** |
| 「`.text` 应为 126,056,596」 | ✅ 我对 | 交接写 126,301,076，差 244,480。但**警告：这个数字到底怎么来的我还没查出来**，所以建议交接直接改成「约 120 MB」而不是改成我算的数 |

---

*核验人：主对话（upstream 线）｜2026-12-08 15:5x｜等待返工*
