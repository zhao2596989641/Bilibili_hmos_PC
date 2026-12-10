# 更换 libelectron.so 运行时：v34.8.6 迁移实录（2026-12-10）

> 执行：主对话（upstream 线）｜时间：2026-12-10 16:2x–16:3x
> 起因：主人明确要求「不要再修备份包了，直接迁移新 so」
> **结果：迁移完成 + 顺带揪出真正的白屏根因（我们自己补丁里一个作用域 bug）**

---

## 〇、一句话结论

> **so 换完了：`libelectron.so` 163,343,192 → 166,750,776B（CPF v34.8.6，Chromium 132.0.6834.161 同内核）。**
> **换的过程中发现：视频页白屏不是 so 的问题，是我们自己的 `fix(player-emit-diag)` 补丁里
> 引用了作用域外的 `sM`，导致 `createOrFocusPlayerWindow` 直接抛异常。已删并加断言。**
> **那个 bug 从 `a3365fcb` 一路带到 `4e28bbc6`，四个版本全中招 —— 所以之前怎么修都白屏。**

---

## 一、先认错：我之前跑偏了

主人批评得对：

| 我的错误 | 应该做的 |
|---|---|
| 反复在桌面上放"修复包" | 桌面只放**能回退的基线包**，测试包不该占位 |
| 一直在修 asar/备份包 | **换 so 才是主人要的正事** |
| 把"验证前一版交接"当成主要产出 | 交接核验是次要的，迁移是主线 |

已把桌面上我放的两个"修复包"删掉，只留：
- `bilibili-HMOS-基线包-a3365fcb-20261208.hap`（**主人的回退包，317,936,133B**）
- 本次新包（测试用）

---

## 二、迁移执行（严格按"只换运行时，不碰业务"）

### 2.1 先备份整套旧运行时

`tools/backups/so-old-20261210/`（184MB）：

```
libelectron.so / libadapter.so / libffmpeg.so / libc++_shared.so
icudtl.dat / resources.pak / snapshot_blob.bin / v8_context_snapshot.bin
chrome_100_percent.pak / chrome_200_percent.pak / electron / locales/
```

**⇒ 一行命令可完全回滚。**

### 2.2 换的三个 so

| 文件 | 旧 | 新 |
|---|---|---|
| `libelectron.so` | 163,343,192 | **166,750,776** |
| `libadapter.so` | 1,586,024 | **7,669,536**（近 5 倍，对应新增 17 个接口 + 重写音频/解码） |
| `libffmpeg.so` | 2,181,528 | **2,181,544** |
| `libc++_shared.so` | 7,519,624 | **保留我们的**（新包 release 里不带） |

### 2.3 换的 resfile 资源（V8/ICU 强绑定，必须整套）

`icudtl.dat` / `resources.pak`(5,776,278→5,777,574) / `snapshot_blob.bin`(79,112→79,088) /
`v8_context_snapshot.bin` / `chrome_*.pak` / `electron` / `locales/*.pak`

### 2.4 **绝对没碰的**

- `resources/app.asar`（B 站应用本体）
- `AppScope/app.json5`（bundleName / versionName / appClone）
- `build-profile.json5`（compileSdkVersion 26.0.1）
- 我们独有的 5 个适配器（`ContinuationShareAdapter` / `MediaSessionAdapter` /
  `QuickBarProgress` / `QuickBarTasks` / `ShareMetaService`）

---

## 三、唯一的接口破坏性变更（已改）

逐项 diff `NativeContext`：**44 → 60 成员**，其中

| 类别 | 数量 | 处理 |
|---|---|---|
| **删除** | **1** | `runOtherProcessType(processType)` → 被 `runArkProcess(entryParams, fdsFrom, fdsTo)` 取代 |
| 新增（可选） | 17 | 折叠屏、应用接续、托盘退出、JIT 开关等；不实现也能跑 |
| **签名变化** | **0** | 其余 43 个方法**一模一样** |

改了两个文件：

1. `web_engine/src/main/ets/interface/CommonInterface.ts`
   ```diff
   - runOtherProcessType: (processType: number) => void;
   + runArkProcess: (entryParams: string, fdsFrom: number[], fdsTo: number[]) => void;
   ```

2. `web_engine/src/main/ets/process/WebChildProcess.ets` —— 按新包实现重写
   （`onStart(args?: ChildProcessArgs)`，从 `args.entryParams` / `args.fds` 取参数）

**编译通过**（仅 2 条既有的 `GestureEvent` 警告）。

---

## 四、🔴🔴 白屏真凶：不是 so，是我们自己的补丁

### 真机日志（主人 16:2x 导出）

```
16:24:27.110  (WindowFactory) › Player window created!
16:24:27.110  (WindowFactory) › player-emit: ready=false url= params=null
16:24:27.251  E  uncaughtException ReferenceError: sM is not defined
                 at N.createOrFocusPlayerWindow (main/app.js:10:142039)
```

### 根因

我们之前为排查白屏加的诊断补丁 `fix(player-emit-diag)` 里，把人家的代码写坏了：

**上游原版：**
```js
this["configService"]["playerWindowReady$"]["pipe"](...)
```

**我们的坏版：**
```js
this[sM(620, "jx(6")]["playerWindowReady$"]["pipe"](...)
//   ^^^^^^^^^^^^^^  sM 是别的函数里声明的解混淆别名，这里根本不存在
```

`createOrFocusPlayerWindow` 一抛异常 ⇒ **播放窗永远建不出来** ⇒ 视频页白屏。

### 影响范围（这是重点）

| asar | 有 sM 跨界 | 说明 |
|---|---|---|
| v1.20 / v1.21 上游 | ❌ 无 | 原版干净 |
| `a3365fcb` | ✅ **有** | 坏补丁从这里进来 |
| `selfconsistent` (`7f783cf8`) | ✅ 有 | |
| `4907b5dd` | ✅ 有 | |
| `4e28bbc6` | ✅ 有 | |
| **`5b54c758`（本版）** | ❌ **已删** | 恢复上游原样 |

**⇒ 之前「视频页坏」的所有版本都栽在同一个地方，跟 player 外壳/core.js 版本一点关系都没有。**
交接说的「版本错配」根本不是原因。

### 修法

整段删除那 580 字节的诊断代码，**逐字节恢复成上游原版**（已验证与 v1.21 上游该段完全一致）。

---

## 五、断言加固（防再犯）

`tools/verify_patches.py`：

```diff
- ('main/app.js', 'player-emit 诊断', f_app, cnt(f_app, 'fix(player-emit-diag)'), ...)
+ ('main/app.js', 'player-emit 诊断已退役', f_app, no_undefined_sM,
+  '防止 createOrFocusPlayerWindow 里再出现作用域外的 sM'),
```

判据：**每一处 `sM(`，与最近一处 `const sM = f` 之间不得跨函数边界。**

**双向验证：**
- 修好的包 → `sM( 共6处，跨作用域=0` ✅ 通过
- 旧坏包（1804eb）→ `sM( 共8处，跨作用域=2` ❌ 被抓住

---

## 六、产物

| 项 | 值 |
|---|---|
| asar | **`5b54c758`** / 78,561,940B / **67-67** |
| HAP | **326,838,563B** / 2026-12-10 16:32 / 无 .bak |
| HAP 内 so | libelectron 166,750,776 / libadapter 7,669,536 / libffmpeg 2,181,544 ✅ 全是新包 |
| HAP 内 asar | `5b54c758` 与构建源一致 ✅ |
| 桌面 | `bilibili-HMOS-新so-v34.8.6-白屏修复-20261210.hap` |

---

## 七、回滚方法（一行）

```bash
# 回退 so + resfile 到旧运行时
cp tools/backups/so-old-20261210/*.so codes/bilibili-electron-HarmonyOS/electron/libs/arm64-v8a/
cp tools/backups/so-old-20261210/{icudtl.dat,resources.pak,snapshot_blob.bin,v8_context_snapshot.bin,chrome_100_percent.pak,chrome_200_percent.pak,electron} codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/
cp -r tools/backups/so-old-20261210/locales/* codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/locales/
# 接口也要退回
# CommonInterface.ts: runArkProcess -> runOtherProcessType
# WebChildProcess.ets: 用 git checkout 还原
```

或用桌面基线包 `bilibili-HMOS-基线包-a3365fcb`（但那是 asar a3365fcb + 旧 so 的组合，可直接装）。

---

## 八、下一步（等真机）

1. 装 `bilibili-HMOS-新so-v34.8.6-白屏修复-20261210.hap`
2. **重点看三件事**：
   - 视频页能不能正常播（白屏是否消失）
   - **音频 `PumpSamples failed, callback_ is nullptr` 是否还在**（换 so 的核心目的）
   - 窗口/托盘/主题等老功能有没有回归
3. 若音频还在崩 → 说明换 so 治不了这个（与之前判断一致），回到 guard v16 止血路线
4. 若一切正常 → 可以开始考虑退役部分补丁

---

*执行：主对话（upstream 线）｜2026-12-10 16:3x｜so 已换 + 白屏真因已定位并修复*
