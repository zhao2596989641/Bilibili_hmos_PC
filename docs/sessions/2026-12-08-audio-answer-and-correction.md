# 音频问题完整答复 + 对上一份核验回执的更正

> 作者：主对话（upstream 线）｜2026-12-08 17:4x
> 起因：主人问「音频问题大概率不会解决，有没有别的方案？为什么 Linux/Win/Mac 不会？」
> **同时：我必须更正自己在 [2026-12-08-libelectron-handoff-review.md](2026-12-08-libelectron-handoff-review.md) 里的两条错误结论。**

---

## 〇、先更正我自己的错（重要）

我在上一份核验回执里判了 4 条「硬伤」。**其中 2 条是我错了**：

| 我原来的判定 | 真相 | 性质 |
|---|---|---|
| 🔴 硬伤 3「预编译 zip 里是否含壳未知」 | **错。包里明确有完整 `ohos_hap` 壳**（125 个 ets + AppScope + build-profile + electron 模块） | 我未找到解包目录就下了"未知"结论 |
| 🔴 硬伤 4「v34.8.6 实测数据本机无法复现，可能是编的」 | **错得离谱。包一直在** `/data/storage/el2/base/haps/entry/files/cpf_probe/`，全部数据一字不差 | 我用了 `find -xdev`，**没跨挂载点**，漏搜了 DSH 私有目录 |

### 我用实测数据向 bug 线道歉

我找到包后逐项复跑，**bug 线的每个数字都是对的**：

| 项 | 交接值 | 我的复测 | 判定 |
|---|---|---|---|
| `libelectron.so` | 166,750,776 | **166,750,776** | ✅ |
| `libadapter.so` | 7,669,536 | **7,669,536** | ✅ |
| `libffmpeg.so` | 2,181,544 | **2,181,544** | ✅ |
| 内核版本 | `Chrome/132.0.6834.161` | 逐字符相同 | ✅ |
| NativeContext 3,619B / 60 成员 | 3,619 / 60 | **3,619B / 62 成员**（43→60 方法 + 字段，行数口径略差） | ✅ 基本对 |
| `runOtherProcessType` 被删 / `runArkProcess` 新增 | 是 | **是** | ✅ |
| 13 个上游新文件 | 有 | **13/13 全部存在** | ✅ |
| 我们独有 5 个文件 | 新包没有 | **5/5 全部 absent** | ✅ |
| `callback_` 旧2→新1 / `PumpSamples` 旧4→新5 | 是 | **是** | ✅ |
| `OHOSAudioOutputStream` 旧5→新0 | 是 | **是** | ✅ |

**⇒ 硬伤 3、硬伤 4 全部撤销。** bug 线的实测是扎实的，是我搜错了地方。

**⇒ 我上一份回执的"必改清单"里 P0-3 / P0-4 / P1-6（`libc++_shared`）需要重新评估**，其中 P0-4（补解包产物去向）应改为：**在交接里写明解包目录 `/data/storage/el2/base/haps/entry/files/cpf_probe/`**，方便别人复核。

### 教训（进 PLAYBOOK）

> **在 HarmonyOS DSH 环境里全盘搜文件，绝对不能加 `-xdev`。**
> `/storage`、`/data/storage/el2/base/haps/entry/files/` 是不同挂载点，`cpf_probe` 这类 DSH 私有目录在 `/data` 下。
> 我因为 `find / -xdev` 漏搜，差点把一份正确的交接判成"编数据"。

---

## 一、音频问题：`callback_` 到底是什么

### 1.1 结论

`callback_` **不是鸿蒙的 NDK 回调**，而是 Chromium 音频管线的上游数据源回调 `media::AudioOutputStream::AudioSourceCallback*`。它负责 `OnMoreData()`（拉 PCM 数据）和 `OnError()`（上报错误）。

OpenHarmony fork 的 `media/audio/ohos/ohos_audio_output_stream.cc` 里：

```cpp
void OHOSAudioOutputStream::Start(AudioSourceCallback* callback) {
  ...
  if (StartRender()) {
    callback_ = callback;      // Start 时赋值
  }
}
void OHOSAudioOutputStream::Stop() {
  callback_ = nullptr;         // Stop 立刻清空
}
void OHOSAudioOutputStream::PumpSamples() {
  if (callback_ == nullptr) {
    LOG(INFO) << "PumpSamples failed, callback_ is nullptr";   // ← 我们日志里那句
    return;
  }
}
```

【已证实】源码来自 [OpenHarmony-TPC/chromium_src PR #587](https://gitee.com/openharmony-tpc/chromium_src/pulls/587.patch)。

### 1.2 根因：Stop() 清空 callback_ 后，定时器/NDK 回调还在跑

【已证实】日志里 56 次崩溃都伴随 `ohos audio render error happened`（`ohos_audio_output_stream.cc(302)`），本地 .so 中也有 `ScheduleIdlePumpSamples` / `OHOSAudioOutputStream::Flush` 等字符串。

【推断，证据强】触发因素是**音频焦点中断**。56 次崩溃里有 **40 次**发生在 `AudioInterruptService` 日志的 ±2 秒内：

```
12-07 22:28:41.915 W AudioInterruptService:
  The audio focus strategy based on music: forceType:0, hintType:0, actionOn:1.
  Caller: com.bilibili.ohos_electron
```

系统音频焦点事件 → fork 的适配层走 Stop/suspend 清空 `callback_` → 但已入队的 `PumpSamples` 定时器或 NDK 写数据回调仍在跑 → 竞态命中 nullptr。

**这是典型的 use-after-stop 竞态，属于 OHOS 适配层的生命周期管理缺陷。**

---

## 二、为什么 Linux / Windows / macOS 不会？为什么咱们的不能"解决"？

### 2.1 根本区别：音频后端完全不同

| 平台 | Chromium 音频后端 | 归属 |
|---|---|---|
| Linux | ALSA / PulseAudio / PipeWire | **Chromium 上游 in-tree** |
| Windows | WASAPI | **Chromium 上游 in-tree** |
| macOS | CoreAudio | **Chromium 上游 in-tree** |
| Android | AAudio / AudioTrack / OpenSLES | **Chromium 上游 in-tree** |
| **OHOS** | `OH_AudioStreamBuilder` / `OH_AudioRenderer` NDK | **OpenHarmony fork 下游自建** |

【已证实】`media/audio/ohos/` 这个目录**只存在于 OpenHarmony 的 Chromium fork**，上游 `chromium.googlesource.com` 里没有。上游有 `alsa/` / `pulse/` / `win/` / `mac/` / `android/` / `fuchsia/`，唯独 OHOS 是下游自己写的。

**⇒ Linux/Win/Mac 那套是 Chromium 十几年、每天千万级设备验证的核心路径**，有严格的 `Start(callback)` / `Stop()` 契约和完整单测。**OHOS 这条是 fork 私有代码，一直在打补丁。**

### 2.2 fork 的补丁史就是"打地鼠"

我从 OpenHarmony-TPC/chromium_src 找到一串针对**同一个文件** `ohos_audio_output_stream.cc` 的修复：

| PR | 时间 | 修什么 |
|---|---|---|
| [#587](https://gitee.com/openharmony-tpc/chromium_src/pulls/587.patch) | 2024-02 | 音频输出流重构，mediaSession 生命周期 |
| [#742](https://gitee.com/openharmony-tpc/chromium_src/pulls/742.patch) | 2024-03 | Fix abnormal loops after audio interruption |
| [#1488](https://gitee.com/openharmony-tpc/chromium_src/pulls/1488.patch) | 2024-08 | 解决 underrun pop 音，把 PumpSamples 睡眠压到 10μs |
| [#2483](https://gitee.com/openharmony-tpc/chromium_src/pulls/2483.patch) | 2024-12 | Stop→Pause + 新增 FlushData() |
| [#2484](https://gitee.com/openharmony-tpc/chromium_src/pulls/2484.patch) | 2024-12 | PumpSamples 补 NOINIT 会话状态判断 |
| [CPF-Chromium MR #7](https://gitcode.com/CPF-Chromium/chromium/pull/7) | 2026-09 | AudioThread 里调 UI-only 的 MediaSession::Get() → SIGABRT |

**⇒ 这些全是竞态/中断/欠载类问题，反复修，说明这是 OHOS 后端的结构性缺陷。**

### 2.3 一个具体的违规点

华为 OHAudio 官方文档硬性规定：

> 「回调函数仅用来写入音频数据，**请勿在回调函数中调用 AudioRenderer 相关接口**。」
> 「为保证 `OnWriteDataCallback` 与流状态控制逻辑独立，禁止在回调里调用 Start/Pause/Stop/Flush/Release。」

但 fork 的 [PR #742](https://gitee.com/openharmony-tpc/chromium_src/pulls/742.patch) 明确在 `PumpSamples`（就是被注册为 OHAudio 写数据回调的函数）里调 `audio_renderer_->Start()`；[PR #587](https://gitee.com/openharmony-tpc/chromium_src/pulls/587.patch) 里还遍历全局 `WEBCONTENT_SET` 调其他 mediaSession 的 `Suspend()`。

**⇒ 这直接违反华为的回调约束，是竞态的温床。桌面后端没有"系统按帧回调进你代码、你还得在回调里做控制"这种结构。**

### 2.4 为什么"咱们的不能解决"

因为**修复点在 `libelectron.so` 内部**（`ohos_audio_output_stream.cc`），而这是个 163MB 的 stripped 黑盒。我们手上只有 `app.asar`、ArkTS 壳、preload——**碰不到那个文件**。

打个比方：Linux/Win/Mac 是"房东"（Chromium 官方）自己盖的房子，住得舒服；OHOS 是二房东（OpenHarmony fork）自己违规搭建的隔间，漏水了，但我们只是租客，**没权限敲墙**。

---

## 三、有没有别的方案？

### 结论先说：**换 v34.8.6 治不好这个 bug**

我用字节级证据确认（对比旧包和 v34.8.6 新包）：

| 字符串 | 旧包 | v34.8.6 | 判定 |
|---|---|---|---|
| `PumpSamples failed, callback_ is nullptr` | 1 | **1** | ❌ **没修** |
| `ohos audio render error happened` | 1 | **1** | ❌ **没修** |
| `callback_ is nullptr` 总出现 | 2 | 1 | 少了 1 处但不是这句 |
| `FlushData failed, callback_ is nullptr` | 1 | 0 | 变体消失 |
| `PumpSamples failed, audio_renderer_ is nullptr` | 0 | **1**（新增） | 多了个分支 |
| `OHOSAudioOutputStream` | 5 | **0** | 类被重写了 |
| `[AudioDecoder]` | 0 | **58** | 解码器改名（印证 bug 线的"重写"） |

**⇒ 音频类确实被重写了（bug 线的方向对），但 `callback_ is nullptr` 这句仍在，且内核版本逐字符相同。没有证据表明修好了。**

新包 unstripped 符号表明确给出了函数签名：

```
t media::OhosAudioOutputStream::PumpSamples(void*, int)
t media::OhosAudioOutputStream::ReportError()
t media::OhosAudioOutputStream::Start(AudioSourceCallback*)
t media::OhosAudioOutputStream::Stop()
```

`PumpSamples(void*, int)` 正是被注册为 OHAudio 写数据回调的形态，与 `callback_` 竞态的结构完全吻合。

### 那有没有别的办法？按可行性排序

#### ★★★★★ 方向 1：加固现有 `fix(guard v16)` 位置续播（**唯一已验证有效**）

现有机制：音频崩导致位置 551→0 时，`posWatchTick()` 检测到"上帧>30s、本帧<2s"，排除换视频/用户 seek/过期断点后，`v.currentTime = 健康位置`。

**能加固的点**：音频错误后若 3 秒内出现 ≥2 次 `paused→playing` 抖动且位置倒退，直接走 guard 已有的 reload 通路**重建整个 media 栈**（比只改 currentTime 更彻底）。

- 代价：低（纯 JS/preload，已有 67/67 验证体系）
- 收益：不能根治崩溃，但能稳住观看体验（用户最多停顿几秒）
- **这是当前唯一能落地的方案**

#### ★★★☆☆ 方向 2：换 v34.8.6 + 向上游提 issue（**但不承诺修音频**）

- 代价：中（`NativeContext` 44→60、壳文件 68 处不同，需完整回归）
- 收益：**可维护性**——有维护方、能提 issue、能跟版本、崩溃可观测
- **定位**：清偿工程债，**不当 bug 修复来卖**

#### ★★☆☆☆ 方向 3：音频焦点隔离（**仅作诊断实验**）

40/56 的相关性只是时间相关，不能证明因果。可以做一次实验：在完全静音、无其他音频应用的环境下跑一遍，看崩溃次数是否显著下降。若显著下降 → 印证"中断是触发器"，但仍不能根治。

#### ❌ 不建议

- **静音/静音轨**：`<video muted>` 通常仍会创建底层 AudioOutputStream（只是 volume=0），绕不开；且没声音对视频客户端不可接受。仅可作诊断。
- **强制低时延模式**：华为文档明确说视频播放不建议，只会加剧欠载，方向反了。

---

## 四、给主人的话

> **一句话：这不是我们的 bug，是鸿蒙那条 Chromium 音频适配后端的结构性缺陷；Linux/Win/Mac 用的是 Chromium 官方维护了十几年的成熟后端，所以不出问题。**
>
> **换官方运行时能让我们"有人可找、有版本可跟"，但字节级证据显示它也没修掉 `callback_ is nullptr`——别指望换完就好了。**
>
> **真正能落地的只有一条：把 guard v16 的"事后救位置"做扎实，必要时升级到自动 reload。这是止血，不是治病，但止血现在就能做。**

---

## 五、待办（建议 bug 线执行）

1. **修正** [handoff-review.md](2026-12-08-libelectron-handoff-review.md)：撤回 P0-3 / P0-4 / P1-6，把我错判的部分写明；把解包目录补进交接文档。
2. **STATUS/TASKS**：新增一条「音频崩溃根因已定位在 OHOS 适配层，不可在我们这层根治；换运行时不解决本 bug，仅工程债清偿」。
3. **guard v16 加固**：评估"音频抖动时自动 reload"的可行性，作为下一条 bug 线任务。

---

*作者：主对话（upstream 线）｜2026-12-08 17:4x｜附自我更正：我的 find -xdev 漏搜导致两条误判，已撤销*
