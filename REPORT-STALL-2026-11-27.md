# 播放卡顿（起播卡住 / 播放中冻结）根因分析

> **分析者**：dsh（主对话）
> **时间**：2026-11-27 21:5x
> **日志**：`logs/export-20261127-213647/`（流式抓取，20:51–21:36 共 45 分钟，`hilog-full.txt` 1.33M 行）
> **基线**：asar `652ad7c7`（上游 v1.20.0-3 + 7 文件补丁），HAP 20:07。
> **结论先行**：**不是网络慢，是解码管线卡死**；用户看到的「下载速度几 k」是**结果不是原因**。

---

## §1 现象（主人描述）

1. 点开视频长时间加载不出来，系统下载速度只有几 k，不像在缓存；
2. 必须等「守卫」重新加载、或切到别的视频再换回来才恢复；
3. 看着看着暂停、再点开始，又变成加载中、没速度，同样要等守卫；
4. 前几个版本就有，**不是本版本引入**。

---

## §2 日志实测：两种情况，两个自愈机制

### 2.1 场景 A：起播卡住（新视频，pos=0）

```
21:26:21.803  status received: state=paused  pos=0        ← 点开视频
21:26:22.028  Initialize [WiseplayDRM] decoder_type_ | OHOSVideoDecoder
21:26:22.033  CreatePlatformVideoDecoder
21:26:22.264  MediaCodecDecoderBridgeImpl CreateVideoBridgeDecoderByMime
21:26:22.346  CodecBridgeCallback::OnStreamChanged Output Form…   ← 解码器已拿到数据
（之后 16 秒：currentTime 停在 0，readyState=1，无任何帧输出）
21:26:38.164  probe event=guard  mode=B&n=1&frozen=16&rs=1        ← v12 形态B 触发
21:26:38.197  status received: state=playing  pos=0
21:26:44.163  status received: state=playing  pos=5.40            ← 恢复
```

**v12 形态B 的恢复动作只是 `v.play()`**（见 `media-bridge-snippet.js` 的 `guardRecoverTick`）——
一次 `play()` 就恢复了。**说明解码管线并没有坏，只是没人再踢它一脚。**

### 2.2 场景 B：播放中冻结（pos≈38.9，元素自报 playing）

```
21:35:46.142  Initialize [WiseplayDRM] decoder_type_ | OHOSVideoDecoder   ← 解码器重建
21:35:46.221  INFO  ohos_video_decoder.cc(477) QueueInput[WiseplayDRM] wait for key
21:35:46.221  ERROR ohos_video_decoder.cc(534) OhosVideoDecoder::DequeueOutput failed   ← 反复
21:35:51.28   ERROR RendererInClientInner: [DrainAudioStreamInner] Drain failed. Illegal state:3
21:35:51.288  AudioRenderer Release, result:0                              ← 音频流被释放
21:35:51.659  QueueInput wait for key / DequeueOutput failed（继续）
（之后 11 秒：currentTime 冻结在 38.905799，paused=false，readyState=1）
21:36:03.169  probe event=guard  fired=1&n=1&frozen=10995&rs=1&pos=38.906   ← v11 触发
21:36:03.508  event=unload ... → location.reload()
21:36:07.031  event=guard seek_restore=38.9 try=1                          ← 回原位
21:36:11.220  status received: state=playing  pos=39.05                   ← 恢复
```

**判据（为什么断定不是网络）**：

| 证据 | 说明 |
|---|---|
| 元素 `paused=false`（自报 playing） | 播放器以为在播 |
| `currentTime` 冻结 11–16 s | 时间轴完全不动 |
| `readyState=1`（HAVE_METADATA） | 有元数据，**但当前点取不到可播数据** |
| `buffered` **覆盖**当前播放点（守卫的 `covers` 判定为真，否则不会 fire） | **数据已经在缓冲里** |
| 网络下载几 k | 因为 MSE 的 append 管线被解码器堵住 → 播放器不再请求新分片 → 系统下载量自然归零 |

→ **因果相反：不是「网络慢导致卡」，是「解码器不出帧 → 播放器不再下载 → 看起来网络没速度」。**

### 2.3 解码器侧错误与卡顿的时间重合（决定性）

`OhosVideoDecoder::DequeueOutput failed` 全程 57 次，按分钟聚簇：

```
21:04(13)  21:23(15)  21:25(6)  21:26(5)  21:28(12)  21:33(5)  21:35(7)
```
与两次自愈触发（21:26:38 / 21:36:03）**完全重合**；`av_codec_service` 错误同样在 21:25 出现 130 条、
21:26 出现 69 条的尖峰（基线约 5–14/分钟），其中：
- `Cannot find surface, uniqueId: N`（27 条，21:25–21:26）
- `Surface has been connect, uniqueId: N`（13 条）
- `get hdi service hmi_service failed, -1`、`[ApsManagerProxy::GetEvent] SendRequest is failed`

---

## §3 根因判断

**卡点在我们改不了的地方**：`libelectron.so`（Chromium 的 `ohos_video_decoder.cc` / `ohos_media_decoder_bridge_impl.cc`）——
OHOS 硬件解码器（`[WiseplayDRM]` 桥）在特定时机进入
「`QueueInput wait for key` + `DequeueOutput failed`」的僵局，不再产出帧，但 `<video>` 的 `paused` 仍是 false。
叠加音频侧 `Drain failed. Illegal state:3` + `AudioRenderer Release`，整条 media pipeline 失去时钟源。

**为什么「切到别的视频再换回来」「守卫重载」都好使**：两者都是**重建 media pipeline**（新页面 / 新解码器实例）。
→ 只要重建就恢复。**这就是可用的杠杆。**

历史背景：不是本版本引入（主人确认），且与 PERF 结论一致——
`GpuMemoryBuffers: Software only`（零拷贝缺失）+ 硬件解码桥，属移植层长期问题（见 `性能优化交接.md`）。

---

## §4 现有自愈为什么「慢」而且「丑」

| 机制 | 触发条件 | 耗时 | 恢复动作 | 问题 |
|---|---|---|---|---|
| **v11 T-GUARD**（播放中冻结） | `frozen≥10000ms` **且** `buffered covers` 且 `rs≤2`（或 45s 兜底） | **≥10 s** | `location.reload()` 整页重载 + `seek_restore` | 重载 = 播放器全重建（3–5s 白屏 + 重新拉流），体感最差 |
| **v12 形态B**（起播失败） | `paused && pos<1 && rs≤2` + 页面 complete/visible/focused + **最近 15s 无用户输入** + `frozen≥15000ms` | **≥15 s** | `v.play()` 重试（最多 2 次，间隔 10s） | 阈值太保守；`play()` 明明就够了，却要等 15 秒 |

**关键发现：v12 只用 `play()` 就恢复了起播卡死。** 这个便宜手段完全可以缩短到几秒。
v11 之所以直接上重载，是因为当年只想到「整页最彻底」。

---

## §5 建议修法（preload 侧，低风险，分两级）

> 全部落在 `main/assets/media-bridge-snippet.js`，改完按 §5.3 流程重拼/自检/构建。

### 5.1 v12（起播卡住）：把 15s 收紧到 5–6s

```js
var GB_FROZEN_MS = 6000;   // 原 15000
var GB_GAP_MS = 4000;      // 原 10000（两次 play() 间隔）
```
原有安全门（`paused`、`pos<1`、`rs≤2`、`document complete`、`visible`、`hasFocus`、**最近输入静默**）全部保留——
这几条已经排除了「用户刚点开还没缓冲」的误判，缩阈值不会误伤慢网。

### 5.2 v11（播放中冻结）：先「轻推」，失败才重载

在 `guardTick` 里，把「直接 `location.reload()`」改成两级阶梯：

```
frozen ≥ 4000 && covers && rs ≤ 2
  → 第 1 级（便宜）：seek 微调 v.currentTime = t + 0.06
      （强制解码器重新要关键帧 → 实测该僵局的唯一解就是重建解码器）
      等 2000ms，若 currentTime 已推进 → 结束，不打日志噪音
  → 第 2 级（原逻辑）：仍冻结 → location.reload() + seek_restore（保留现有 10s/45s 阈值作为兜底）
```

实现要点：
- 新增 `guardNudged` / `guardNudgeAt` 状态，**每个视频只轻推一次**，避免反复 seek；
- 轻推前同样记 `guardPendingSeek`（防止微调后位置丢失）；
- 日志新增 `probe('guard','nudge=1&frozen=…')`，便于下次日志验证命中率；
- **保留** `GUARD_MAX_FIRE=2 / GUARD_WINDOW_MS=600000` 的防循环上限。

### 5.3 改完的验证流程（照 §5.3 老 SOP）

```bash
cd codes/.../resfile/resources
node --check app/main/assets/media-bridge-snippet.js     # 先 unset NODE_OPTIONS
# 重拼 preload = tools/preload_header.bin(61,267B) + snippet
python3 tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/new_preload.js --dry-run
python3 tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/new_preload.js
cp /tmp/new_preload.js app/main/assets/bili-preload.js
python3 tools/verify_patches.py --expect-md5 <新>          # 必须 50/50
node <devecocli>/cli.js build                             # 本机可构建（25s）
python3 tools/verify_hap.py --expect-md5 <新>
```

### 5.4 另一条路（可选，上游/黑盒向）

`bilibili-flags.conf` 通道可注入 Chromium 开关（主进程 `parseElectronFlag()` 读 `${userData}/bilibili-flags.conf`，
`app.commandLine.appendSwitch`）。若上面两级还不够，可试点**关闭硬件解码**验证是否与 `[WiseplayDRM]` 桥相关：
`--disable-accelerated-video-decode`。**但**：本项目实测 `MediaCodecVideoDecoder` 硬解确实在用，
关闭会显著加重 CPU（风扇/功耗），只能当**诊断实验**，不能当默认方案。

---

## §6 顺带发现（不是本次重点，登记备查）

1. **托盘图标超限仍在**：本次 45 分钟内 `JsStatusbarManager: The size of the pixelmap exceeds the limit.` **11 次**
   （20:52 / 21:05 / 21:36… 常见于 `writeEndEvent error` 之后）。
   ⚠️ 本次日志窗口从 20:51 开始，**应用启动（约 19:28）不在窗口内**，所以没采到 `tray icon loaded: … NxN` 那行，
   **无法确认 B1 缩放后的实际尺寸**；但错误仍在 → B1 可能只修了「托盘图标」这一路，
   还有别的路径（菜单项图标 / hover 重绘）在喂超限 PixelMap。**需下一次含启动段的日志复核**，不要现在下结论。
2. **media bridge 连接「开了立刻被对端关」**：`conn opened id=N` 后 5ms 内 `conn closed (peer-close)`，
   keep-alive 实际没复用起来（同一时刻 `NETSTACK: connection closed by peer`）。属性能项，不影响播放。
3. `av_codec_service` 的 `CheckClientValid: Failed to get SystemAbility[XPERF_SA_ID]` 是系统噪音，
   与卡顿无关（数量与卡顿不同步）；真正相关的是 `Cannot find surface` / `hmi_service failed` / `DequeueOutput failed`。

---

## §7 一句话给主人

**你看到的「没速度」是假象**：数据其实在缓冲里（守卫的 `covers` 判定为真，否则它不会触发），
是**鸿蒙硬件解码器僵死不再出帧**，播放器因此停止请求新分片，系统下载量才掉到几 k。
现有两个自愈补丁都能救，但一个要等 10 秒还整页重载（体感最差），一个要等 15 秒。
**修法很明确：把「一次 `play()` / 一次 seek 微调」这种便宜手段提前到 4–6 秒，重载只做最后兜底。**
---

## §8 实施记录（2026-11-27 22:04 已落地并出包）

**结论：按 §5 方案已改完、已自检、已构建。基线 asar `3150fb1f`，HAP 22:04 / 315,012,529B。**

### 8.1 改动（`app/main/assets/media-bridge-snippet.js`，+3,268B）

| 项 | 原值 | 新值 | 说明 |
|---|---|---|---|
| `GB_FROZEN_MS`（v12 起播等待） | 15000 | **6000** | 日志实证：一次 `v.play()` 就恢复，白等 15s |
| `GB_GAP_MS`（v12 两次重试间隔） | 10000 | **4000** | 配合上一条 |
| 新增 `GUARD_NUDGE_MS` | — | **4000** | v11 轻推触发阈值（远早于重载的 10s） |
| 新增 `GUARD_NUDGE_WAIT_MS` | — | **3000** | 轻推后等画面推进的时间 |
| 新增 `GUARD_NUDGE_STEP` | — | **0.15s** | 微调步长（>0.1 才算"动过"，肉眼不可见） |

v11 `guardTick` 的新流程：

```
冻结 ≥ 4s && buffered 覆盖 && rs≤2 && pos≥1
   → 第一级：v.currentTime = t + 0.15（轻推，重建解码路径），return
   → 3s 内位置没推进 0.3s+ → nudgeFailed → 直接走原整页 reload（不再等 10s）
   → 若推进了 → 正常播放，不重载（后续再冻结也只有 10s/45s 兜底，不重复轻推）
```

**安全边界（全部保留）**：每视频只轻推一次（`guardNudged`）、换视频/换源自动重置
（`guardNudgedSrc` 比对）、`pos<1` 的起播阶段不轻推（交给 v12）、
原 `GUARD_FROZEN_MS=10000` / `GUARD_HARD_MS=45000` / `GUARD_MAX_FIRE=2` 防循环窗口全部不动。

### 8.2 验证

| 项 | 结果 |
|---|---|
| `node --check` snippet / 重拼后的 preload | ✅ 通过 |
| 轻推状态机单测（按真实时序模拟） | ✅ 路径 A：4.5s 轻推 → 恢复 → **不重载**；路径 B：4.5s 轻推 → 无效 → **7.5s 重载**（原 10s+） |
| preload 构建链 | header 61,267 + snippet 106,387 = **167,654B**，四条断言全过 |
| `verify_patches --expect-md5 3150fb1f` | ✅ **52/52**（新增 2 条断言：轻推标记 + v12 阈值） |
| 与上游原包比对 | 仍只有 7 个文件不同，全在白名单 |
| 构建源 `.bak` | 0（`patch_asar.py` 的自动备份已移到 `tools/backups/`） |
| `devecocli build` | ✅ `BUILD SUCCESSFUL`（约 25s） |
| `verify_hap.py --expect-md5 3150fb1f` | ✅ HAP 内 asar = 构建源 = 期望 |

产物：`codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap`（**22:04 / 315,012,529B**）
回滚点：`tools/backups/app.asar.bak-652ad7c7`；旧 HAP 备份 `/tmp/mig/hap-prev-652ad7c7.hap`。

### 8.3 装机后怎么验（判据）

1. **点开视频卡住** → 期望 **6s 左右**自动恢复（原来 15s+）；日志：`event=guard&...mode=B`
2. **播放中冻结** → 期望 **4–5s** 内恢复且**不出现整页白屏重载**；日志：`event=guard&...nudge=1`，
   **不应**出现 `fired=1`（出现了说明轻推没救活，走了重载兜底）
3. 若见到 `nudge=1` 后紧跟 `fired=1`：轻推无效比例高 → 说明该僵局 seek 也救不了，下一步考虑
   「轻推改成 `load()` 重建」或调 `GUARD_NUDGE_STEP`
4. 回归：正常播放**不应**出现任何 `nudge=1`（误触发指标）；`mode=B` 同理，正常起播不该有

> 注：`nudge=1` 是探针日志，一次会话出现几次属正常（那是真卡了被救回来）；
> 若正常网速下频繁出现，说明 `GUARD_NUDGE_MS=4000` 偏激进，可回调到 6000。
