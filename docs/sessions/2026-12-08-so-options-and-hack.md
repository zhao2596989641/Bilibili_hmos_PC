# 有没有别的 so / 自己搓一个？—— 可行性与成本评估

> 作者：主对话（upstream 线）｜2026-12-08 18:0x
> 起因：主人问「有没有别的 so 或者自己搓一个？」
> **本轮有一个颠覆性发现：那句 INFO 日志不是 bug 本身，真正致害的是紧随其后的 `OnError`。**

---

## 〇、颠覆性发现（先看这个）

主人一直说的「`PumpSamples failed, callback_ is nullptr` 这个 bug」，其实**我们一直在误读它**。

### 56 次日志的真实形态

```
12-07 18:47:42.841  I .../chromium: [...:INFO:ohos_audio_output_stream.cc(359)] PumpSamples failed, callback_ is nullptr
12-07 18:47:42.841  E .../chromium: [...:ERROR:ohos_audio_output_stream.cc(302)] ohos audio render error happened
```

我逐个统计了日志：**56 次 INFO，56 次 ERROR，56/56 次 INFO 后 0-3 行内紧跟 ERROR**。

### 这意味着什么

| 我们一直以为 | 真相 |
|---|---|
| `PumpSamples failed, callback_ is nullptr` 是崩溃点 | ❌ **它是一条 INFO 级日志，说明代码里已经有空指针保护** |
| 需要"加 callback_ 空指针保护" | ❌ **保护早就有了**（`if(!callback_) { LOG(INFO)...; return; }`） |
| 崩溃让位置归零 | ❌ **真正让位置归零的是下一句 `OnError(kUnknown)`** |

OHOS fork 源码 `ReportError()` 原文（[132 pinned](https://raw.gitcode.com/openharmony-tpc/chromium_src/raw/47199e5c1dc1ff1e3d8c5131e70b1f44cbcb7c86/media/audio/ohos/ohos_audio_output_stream.cc)、[CPF v144](https://raw.gitcode.com/CPF-Chromium/chromium/raw/v144-openharmony/media/audio/ohos/ohos_audio_output_stream.cc) 逐字相同）：

```cpp
LOG(ERROR) << "ohos audio render error happened";
reference_time_ = base::TimeTicks();
timer_.Stop();
if (callback_) {
  callback_->OnError(AudioSourceCallback::ErrorType::kUnknown);   // ← 真凶
}
```

**⇒ 修复思路从「加空指针保护」变成「抑制这次 OnError 上报」。这直接改变了二进制补丁的可行性。**

---

## 一、有没有别的 so？—— 没有能修这个 bug 的

### 现存全部 OHOS Electron 运行时

| 发行版 | 内核 | 音频 bug | 判定 |
|---|---|---|---|
| **现用 so**（分发者转手，2026-03 停更） | `132.0.6834.161` | 有 | 现状 |
| **CPF v34.8.6**（本机 `cpf_probe`） | `132.0.6834.161` 逐字符相同 | **有**（实测字符串仍在） | ❌ 不修 |
| **CPF v37.2.0 / v37.2.1** | Chromium 138 线 | **有**（源码 L500 仍在） | ❌ 不修 |
| **CPF v40.0.1** | Chromium 144 线 | **有**（CPF-Chromium v144-openharmony 源码仍在） | ❌ 不修 |
| `openharmony-sig/electron` 官方 | 源码/构建入口 | — | 没找到匿名预编译 so |
| `zhangqingnan_codeing/Electron_CPF` | CPF 的 fork/镜像 | — | 不是独立来源 |

**全部可匿名下载，无需华为账号。** 但**没有一版修了这个音频问题**。

### 一个反直觉的坑：`144_trunk` 里字符串"消失"了，但那不是修复

我实测 `openharmony-tpc/chromium_src@144_trunk` 的源码：`callback_ is nullptr` **0 次**。乍看像修好了，**其实是删掉了空指针判断**：

```cpp
// 144_trunk：直接解引用，没有 if(!callback_)
int frames_filled = callback_->OnMoreData(delay, now, 0, audio_bus_.get());
```

**⇒ 竞态条件还在，只是不再打日志。真机若遇到同样的 use-after-stop，会变成真正的 SIGSEGV，比现在更糟。千万别把它当解药。**

（注意：CPF v40 用的是 `CPF-Chromium/chromium@v144-openharmony`，那版**保留**了保护，不是这个 `144_trunk`。）

---

## 二、自己搓一个 so？—— 三条路，代价天差地别

### 路线 A：完整源码自编 —— 真实存在，但重

CPF 的构建链**是齐的**（我读过脚本）：

- [build_all.sh](https://raw.gitcode.com/CPF-Electron/Electron/raw/v34.0.2-openharmony/build_all.sh)：clone → git lfs pull → repo init → pinned manifest → repo sync → override_files → 编译
- [chromium_pinned.xml](https://raw.gitcode.com/CPF-Electron/Electron/raw/v34.0.2-openharmony/chromium_pinned.xml)：锁 ~113 个 Chromium 子仓到确切 commit（解决补丁漂移）
- SDK：`ohos-sdk-linux-6.1.1.125`

**成本**（README 原文）：**Ubuntu 22.04 / x86_64 / 磁盘 >200G / 内存 >32G / 全量 Chromium 编译数小时**。

**⇒ 旧文档里「自己编 Chromium for OHOS 不可能」要修正：脚本链是齐的，只是我这台鸿蒙 PC 上跑不动（没有 Ubuntu x86_64 + 200G）。**

### 路线 B：cherry-pick 音频 patch —— 不划算

OHOS fork 有一串针对 `ohos_audio_output_stream.cc` 的修复（[#742](https://gitee.com/openharmony-tpc/chromium_src/pulls/742.patch)/[#2483](https://gitee.com/openharmony-tpc/chromium_src/pulls/2483.patch)/[#2484](https://gitee.com/openharmony-tpc/chromium_src/pulls/2484.patch) 等）。但：

- 这些多是 114_trunk 时代的，132 pinned 里已含 `FlushData` / `IdlePumpSamples` 等后续形态，**直接 cherry-pick 大概率冲突或重复**；
- 而且它们修的是"欠载/中断循环"，**没一条修掉我们要的 `OnError` 误报**；
- 就算写个新 patch（比如 `ReportErrorInternal` 里不调 `OnError`），仍要走路线 A 的全量编译。

**⇒ 代价 = 路线 A，且要先代码级 diff，不划算。**

### 路线 C：二进制补丁 —— **最现实，且因"真凶是 OnError"而变得可行**

这是本轮最值得记的一条。

**前提条件已具备**：本机 `cpf_probe/libelectron/lib.unstripped/libelectron.so`（1.12GB，**未 strip**）可作符号参照：

| 项 | 值 |
|---|---|
| BuildID | `848128334a1998fcc5732e989d77b299ff96432d` |
| `PumpSamples(void*, int)` | 地址 `0x3d942bc`，大小 `0x2a8` |
| `callback_` 成员偏移 | 对象 `+176`（`ldr x0,[x19,#176]` → `cbz` → 日志） |
| `audio_renderer_` 成员偏移 | 对象 `+224` |

**关键纠正**：反汇编证明 `callback_` 空指针保护**已经存在**（`cbz` 命中后打 INFO 再解锁返回）。**再"加保护"没意义。**

**真正可补的点**：`ReportErrorInternal` 里的 `callback_->OnError(kUnknown)` 调用。可用 AArch64 定长 4 字节指令做原地 NOP / 早返回——**不改字节长度、不破坏 PACIBSP/AUTIBSP 配对**。

**但要补的是我们的旧包（stripped，BuildID `45f9b055...`），不是 v34.8.6**：
- 用 BuildID + unstripped 函数字节签名，在旧包 `.text` 里搜 `PumpSamples` 的字节模式来定位；
- 改完 → 替换 `electron/libs/arm64-v8a/libelectron.so` → hvigor/DevEco 出包 → `signingConfig: default` 重签。

**风险**：无源码级测试，改错就是 SIGABRT / 非法指令，只能真机回归。**这是唯一可能真正止住"位置归零"的根治尝试。**

### ❌ 独立 audio adapter so —— 不通

`libelectron.so` 的 `NEEDED` 含 `libadapter.so`，但 `OhosAudioOutputStream` 是**编进 libelectron.so 内部的 C++ 类**，不是动态导出符号。`libadapter.so` 只是 ArkTS↔NativeContext 桥。HAP 沙箱也不能 LD_PRELOAD 注入。**这条路堵死。**

---

## 三、绕开音频后端：ArkWeb 原生 AVPlayer —— 方向对，但不是轻活

### 能力本身【已证实】

鸿蒙官方 [托管网页中的媒体播放](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-takeovers-web-media) 支持 `enableNativeMediaPlayer` + `onCreateNativeMediaPlayer` + XComponent 同层渲染；[AVPlayer 流媒体](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/streaming-media-playback-development-guide) 明确支持 HLS m3u8 / DASH .mpd / mp4 / HTTP-FLV。

**技术上，AVPlayer 确实能绕开 Chromium 的 OHOS AudioOutputStream。**

### 但对我们不成立

1. `onCreateNativeMediaPlayer` 是 **ArkWeb `Web` 组件**的 API。我们现在跑的是 `libelectron.so` 里的 Chromium，**不是 ArkWeb**。要用它必须先走路线 C（ArkWeb 重写），成本是换 so 的 **5–10 倍**。
2. MSE 死穴仍在：`lib/core.js`（10MB）里 dash.js 157 处、`__dashjs_factory_name` 117 处、`new MediaSource` 1 处、`addSourceBuffer` 2 处、**`blob:` URL**。官方媒体接管文档**没有接管 MSE/blob 源的示例**。
3. B 站是否对所有视频都返回单 URL mp4/m3u8？**未验证**。DASH 的 MPD 是 dash.js 前端组装的，导出成 AVPlayer 能吃的格式 + 弹幕同步，全是未知数。

**⇒ 不是"轻量绕过"，是一次完整运行时重写。**

---

## 四、给主人的排序建议

| 排名 | 路线 | 代价/风险 | 收益 |
|---|---|---|---|
| **1** | **加固 guard v16**（事后救位置 + 抖动自动 reload） | 低，纯 JS | 止血，不治根 |
| **2** | **换 CPF v34.8.6** | 中，半天~两天 | 清偿工程债 + **拿到 unstripped 符号**（为路线 3 铺路） |
| **3** | **二进制补丁抑制 `OnError`** | 中高，需 arm64/逆向 + 真机回归 | **唯一可能根治** |
| ❌ | 自编整条 Chromium so | >200G/32G/数小时，本机跑不动 | 无必要 |
| ❌ | 升 v37/v40 押注音频修复 | 源码证明没修 | 无 |
| ❌ | ArkWeb 原生 AVPlayer | 成本 5–10 倍 + MSE 未验证 | 无 |

**一句话**：别的 so 都救不了；自己搓整条 so 是"能但重得不值"；**真正有希望的是拿 unstripped 符号做二进制补丁，把 `ReportError → OnError(kUnknown)` 这条上报掐掉——因为位置归零是它触发的，不是那句 INFO 日志。**

---

## 五、下一步建议（等主人拍板）

1. 若选路线 3：先在有符号的 v34.8.6 上反汇编 `ReportErrorInternal`，确认 `OnError` 调用点和指令序列；再用字节签名在旧包定位对应位置（**注意两包代码不同，不能盲改**）。
2. 做一个**只改 4 字节**的最小补丁，先在 v34.8.6 包上做真机实验（它有 unstripped 参照，风险可控）。
3. 保留现有 guard v16 兜底，双保险。

---

*作者：主对话（upstream 线）｜2026-12-08 18:0x｜核心发现：真凶是 OnError 而非 INFO 日志，二进制补丁因此变得可行*
