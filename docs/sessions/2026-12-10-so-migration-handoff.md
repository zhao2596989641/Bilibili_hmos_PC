# 交接：libelectron.so 换运行时（CPF v34.8.6）—— 第 6 个卡点已修，待验

> **交接人**：主对话（upstream 线）｜**时间**：2026-12-10 19:5x
> **接手人**：下一对话
> **当前状态**：**换 so 已完成 6 处契约适配，编译通过，最新包已出，等真机验证**
> **⚠️ 最重要的一条**：**换 so 不是"换个 .so"，是换一整套接口契约**。已踩完 6 个坑，可能还有。

---

## 〇、一句话现状

> **so 已换成 CPF v34.8.6（Chromium 132.0.6834.161 同内核）。为让它跑起来，壳工程改了 6 处。
> 每次修完崩溃都往前走一层：ICU崩溃 → 进程启动 → 窗口创建 → C++ SIGABRT → JS 崩溃。
> 最新一版修了 DI 注入，等真机验证。**

| 项 | 值 |
|---|---|
| asar | **`5b54c758`** / 78,561,940B / 67-67 |
| HAP | **326,924,657B** / 2026-12-10 19:41 |
| `libelectron.so` | **166,750,776B**（旧 163,343,192） |
| `libadapter.so` | **7,669,536B**（旧 1,586,024） |
| `libffmpeg.so` | **2,181,544B**（旧 2,181,528） |
| 桌面包 | `bilibili-HMOS-新so-v34.8.6-DI注入修复-20261210.hap` |
| 回退包 | `bilibili-HMOS-基线包-a3365fcb-20261208.hap`（**没动，可随时回退**） |
| HEAD | `b0ab787`，已推 GitCode |

---

## 一、为什么换 so（背景，给不了解上文的人）

主人最初的需求：**音频崩溃 `PumpSamples failed, callback_ is nullptr` 治不好**，怀疑是旧 so（2026-03 停更的转手分发版）的问题，决定换 CPF-Electron 官方维护版。

**已确认的前提**（前序会话实测）：
- CPF v34.8.6 的内核 `Chrome/132.0.6834.161` 与我们**逐字符相同**
- **但它修不了音频 bug**（`callback_ is nullptr` 字符串仍在）
- 换 so 的真实价值是：**有维护方、可提 issue、可跟版本、有 unstripped 符号表**

**⚠️ 主人明确表态过**：桌面上只放**回退用的基线包**，不要反复放修复包占位。

---

## 二、已修的 6 个卡点（按时间顺序，每个都有实证）

### 卡点 1：`NativeContext` 接口 44 → 60 成员

**症状**：编译失败。

**根因**：新 `libadapter.so` 的 NAPI 导出面变了。

| 类别 | 数量 | 说明 |
|---|---|---|
| 删除 | 1 | `runOtherProcessType(processType)` |
| 新增 | 17 | `runArkProcess` / `OnAbilityStartedCB` / `IsSupportNodeHandleFeature` / 折叠屏 / 续播 / 托盘退出 等 |
| 签名变化 | **0** | 其余 43 个方法一模一样 |

**改动**：`web_engine/src/main/ets/interface/CommonInterface.ts` 重建为 60 成员，补 `TrayExitResponse` 枚举，`IParams.callback` 改可选。

---

### 卡点 2：`ChildProcess` 启动协议换代

**症状**：进程起不来。

**根因**：`libadapter` 的符号是
```cpp
RunArkProcess(const char* entryParams, unsigned long,
              const vector<int>& fdsFrom, const vector<int>& fdsTo)
```
新运行时要求**显式传入 entryParams + fd 表**；我们用的还是老的单参数
`childProcessManager.startChildProcess(srcEntry, APP_SPAWN_FORK)`。

**改动 4 个文件**（整体对齐新包）：
- `web_engine/src/main/ets/adapter/ProcessAdapter.ets`
- `web_engine/src/main/ets/jsbindings/ProcessAdapterBind.ets`
- `web_engine/src/main/ets/process/WebChildProcess.ets`
- `electron/src/main/ets/process/CustomChildProcess.ets`（**注：原版 `onStart()` 无参，会把框架传的 args 丢掉**）

---

### 卡点 3：命令行 argv —— `icu_util.cc(228)` SIGTRAP

**症状**：
```
E [ERROR:icu_util.cc(228)] Invalid file descriptor to ICU data received.
signal: 5 (SIGTRAP)
```

**根因链**（反汇编 `lib.unstripped/libelectron.so` 定位，不是猜）：
1. `base::i18n::InitializeICU()` → `PathService::Get(key=5)` + `AppendASCII("icudtl.dat")`
2. key==5 = `DIR_ASSETS` → `base::PathProviderOHOS` → **`base::ParseAssetsOHOS()`**
3. `ParseAssetsOHOS` → `CommandLine::GetSwitchValueASCII("assets")` ← **只认 `--assets` switch**
4. `libadapter RunBrowser` → `CommandLine::Split(entryParams)` → `BuildArgcArgv` → `StartMainProcess(argv)`
   ⇒ **argv[0] 必须是程序名**

**我们的问题**：三个组件的 `buildArgs()` 都是
```typescript
let vec_args = ['--bundle-installation-dir=' + getContext().resourceDir];
//  ↑ argv[0] 是个开关，不是 "electron"，且无任何默认开关
```

**改动**：搬入 `CmdArgsHelper.ets` + `CommandLineAdapter.ets`，三个 `buildArgs()` 改用
`CmdArgsHelper.buildArgs(uri, relaunchArgs)`，产出标准 argv（`"electron"` + `--use-gl=egl` + `--ozone-platform=ohos` + `--no-zygote` + `--bundle-installation-dir=<resDir>` + uri + …）。

---

### 卡点 4：缺 NodeHandle（同层渲染）页面

**症状**：cppcrash SIGABRT。

**根因**（崩溃转储实证）：
```
LastFatalMessage: [OnSurfaceCreated] crash occured on callback: 0x5bc41eeea0
#02 libadapter std::__libcpp_verbose_abort
#05 XComponentManager::OnWidgetAvailable
#06 NodeHandleXComponentImpl::OnSurfaceCreated()+172
#08 libace_compatible XComponentPattern::OnSurfaceCreated()
```
新 so 在支持同层渲染的设备上会走 **NodeHandleXComponentImpl** 路径，要求 ArkTS 侧提供 `NodeContent`。

**改动**：搬入 5 个文件 + 2 条路由：
- `web_engine/src/main/ets/common/NodeHandleManager.ets`
- `web_engine/src/main/ets/components/WebNodeHandleWindow.ets`
- `web_engine/src/main/ets/components/WebNodeHandleSubWindow.ets`
- `electron/src/main/ets/pages/NodeHandleWindow.ets`
- `electron/src/main/ets/pages/NodeHandleSubWindow.ets`
- `main_pages.json` 注册两条路由
- `web_engine/Index.ets` 导出

---

### 卡点 5：`getContentPath()` 永远返回 Index

**症状**：还是同一个 SIGABRT。**页面虽然打进了包，但从来没被加载。**

**根因**：
```typescript
// 我们的（错）
protected getContentPath(): string { return 'pages/Index'; }

// 新包（对）
protected getContentPath(): string {
  if (this.nativeContext.IsSupportNodeHandleFeature()) {
    return 'pages/NodeHandleWindow';
  }
  return 'pages/Index';
}
```

**证据**：真机日志只有 `NodeHandleImpl Initialize success`，
**没有任何 `WebNodeHandleWindow aboutToAppear` 的日志**。

**改动**：`web_engine/src/main/ets/ability/WebBaseAbility.ets`，按 `IsSupportNodeHandleFeature()` 动态选页，加 try/catch 兜底。

---

### 卡点 6（最新，刚修，待验）：`NodeHandleManager` 没注册进 DI 容器

**症状**：崩溃类型从 cppcrash 变成 **jscrash**（这本身是好消息，说明 C++ 层过了）：
```
Reason: Error
Error message: No matching bindings found for serviceIdentifier: NodeHandleManager
  at WebNodeHandleWindow (web_engine/src/main/ets/components/WebNodeHandleWindow.ets:54:38)
  at NodeHandleWindow (electron/src/main/ets/pages/NodeHandleWindow.ets:88:7)
```

**根因**：搬了 `NodeHandleManager.ets` 类文件，但没在 DI 容器 bind。

```typescript
// 新包 CommonModule（5 个）
bind(AbilityManager).toSelf();
bind(DragParamManager).toSelf();
bind(SystemFloatingWindowManager).toSelf();
bind(PopupWindowManager).toSelf();      // ← 我们连类都没有
bind(NodeHandleManager).toSelf();       // ← 没注册

// 我们原来（3 个）
```

**改动**：搬入 `PopupWindowManager.ets`，`CommonModule.ets` 对齐新包补两个 bind。

---

## 三、⚠️ 还没做的（下一轮优先）

### 3.1 新包有、我们缺的 8 个 ets

```
web_engine/ability/ContinueAbility.ets
web_engine/adapter/AutoUpdaterAdapter.ets
web_engine/adapter/EtsBridgeAdapter.ets
web_engine/adapter/ShareAdapter.ets
web_engine/jsbindings/AutoUpdaterAdapterBind.ets
web_engine/jsbindings/EtsBridgeAdapterBind.ets
web_engine/jsbindings/ShareAdapterBind.ets
electron/entryability/StatusBarEntryAbility.ets
```

**注意**：不能无脑全搬！我们有自己的替代实现：
- 我们的 `ContinuationShareAdapter`（应用接续）**可能已覆盖 `ContinueAbility`** —— 需逐个判断
- 我们的 `StatusBarManager`（状态栏）vs 新包 `StatusBarEntryAbility` —— 需判断
- `AutoUpdaterAdapter` / `EtsBridgeAdapter` / `ShareAdapter` 是全新能力，可选

**判据**：先看真机还崩不崩，再决定要不要补。**不要为了"对齐"而盲目搬，会覆盖我们的功能。**

### 3.2 新包的 module.json5 差异

新包 `electron/src/main/module.json5` 与我们有差异（`process: ':browser'` 两边都有，主要差在 icon/startWindow/continueType 等 UI 配置）。**目前判断不影响运行**，但若出现窗口相关问题要回来看。

### 3.3 `libc++_shared.so`

- 我们保留了旧的 7,519,624B（HAP 里会被 hvigor strip 成 1,334,704B）
- **新包 release 里不带这个文件**（新 so 静态链接了 libc++）
- 目前没证据说它是问题，但若出现 `std::__libcpp_verbose_abort` 类崩溃要怀疑

### 3.4 音频 bug 本身

**换 so 治不了**（字节级实测 `callback_ is nullptr` 两包都有）。
最终还是要回到 guard v16 止血路线。**别把换 so 当音频修复承诺给主人。**

---

## 四、调试方法论（血泪教训，务必遵守）

### 🔴 4.1 崩溃先看 `cppcrash-*.log` / `jscrash-*.log`，不要只看 hilog

**我在这上面浪费了主人 4 轮时间。** `logs/` 里 hilog 和 cppcrash 是**同时导出**的，
cppcrash 里有完整堆栈，hilog 只有零散日志。

```bash
# 第一步永远是这个
ls -t logs/cppcrash-*.log logs/jscrash-*.log 2>/dev/null | head -3
grep -a -E 'Reason:|LastFatalMessage:|^#[0-9]' <最新那个> | head -20
```

### 4.2 反汇编用 unstripped 参照版

```
/data/storage/el2/base/haps/entry/files/cpf_probe/libelectron/lib.unstripped/
  libelectron.so     1.12GB  not stripped
  libadapter.so      not stripped
```
**先核对 BuildID 一致**再反汇编：
```bash
readelf -n <unstripped> | grep 'Build ID'
# 应与崩溃报告里的 libadapter.so(...) 括号内一致：312b4460...
```

### 4.3 新包解包产物位置（别再用 `find -xdev` 找死）

```
/data/storage/el2/base/haps/entry/files/cpf_probe/
  v3486.zip                           348,924,781B
  libelectron_132.tar.gz              352,357,512B
  libelectron/ohos_hap/               完整壳工程（143 个 ets）
  libelectron/lib.unstripped/         符号参照
```
⚠️ **HarmonyOS DSH 环境禁止用 `find / -xdev`** —— `/storage` 和 `/data` 是不同挂载点，会漏搜。

### 4.4 换 so 的通用方法论

**新运行时是"契约式"的**（旧的是"自给自足"式）。它假设壳会主动提供一整套服务。
遇到崩溃就按这个顺序查：
1. C++ 堆栈里的函数名 → 反汇编 unstripped → 看它读什么字段/调什么虚函数
2. 那个字段/对象由 ArkTS 侧哪个调用填充 → grep 新包对应文件
3. 对比我们的壳有没有那个调用

---

## 五、构建与验证命令

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
unset NODE_OPTIONS

# 构建（约 30s~2min）
cd codes/bilibili-electron-HarmonyOS
node /storage/Users/currentUser/.deveco/bin/devecocli build --product default --build-mode debug

# 验证 HAP 内 asar
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
python3 tools/verify_hap.py --expect-md5 5b54c758

# 验证补丁
python3 tools/verify_patches.py --expect-md5 5b54c758

# 🔴 构建前必做：把 .bak 移出 resfile，否则会被打进 HAP（曾导致 395MB）
find codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile -name '*.bak*' -exec mv {} tools/backups/ \;

# 构建后核对体积（正常约 327MB，>340MB 说明塞了多余 asar）
unzip -l .../electron-default-signed.hap | grep -c bak   # 必须是 0
```

---

## 六、回滚方法（一行，随时可用）

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
# 回退 so + resfile
cp tools/backups/so-old-20261210/*.so codes/bilibili-electron-HarmonyOS/electron/libs/arm64-v8a/
cp tools/backups/so-old-20261210/{icudtl.dat,resources.pak,snapshot_blob.bin,v8_context_snapshot.bin,chrome_100_percent.pak,chrome_200_percent.pak,electron} codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/
cp -r tools/backups/so-old-20261210/locales/* codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/locales/
# 壳代码回退
git checkout d0ac55e~1 -- codes/bilibili-electron-HarmonyOS/web_engine/src/main/ets codes/bilibili-electron-HarmonyOS/electron/src/main/ets codes/bilibili-electron-HarmonyOS/web_engine/Index.ets
```

**或者直接装桌面回退包** `bilibili-HMOS-基线包-a3365fcb-20261208.hap`（317,936,133B）。

---

## 七、⚠️ 主人已明确表达的不耐烦点（务必注意）

1. **不要反复往桌面放包** —— 桌面只放回退包 + 当前测试包，其他的清掉
2. **不要修备份包** —— 主线是换 so，不要跑去修 asar/备份
3. **效率** —— 主人已经问了 5 次"还是闪退"，每次都在等结果。**必须一次比一次有实质进展，且要主动查 cppcrash**

---

## 八、下一步具体建议

```
1. 【立刻】装 bilibili-HMOS-新so-v34.8.6-DI注入修复-20261210.hap
2. 【看日志】先看 logs/jscrash-*.log 和 logs/cppcrash-*.log（新的那个）
3. 【分情况】
   a. 如果又是 jscrash 说某个服务找不到 → 继续补 DI 注册（大概率还有 SystemFloatingWindowManager 之类）
   b. 如果 cppcrash 又是 SIGABRT → 看堆栈新位置
   c. 如果窗口起来了但白屏 → 转去看渲染层/asar
   d. 如果正常启动 → 验证音频是否还崩，然后考虑退役补丁
4. 【判断是否止损】如果补到第 8-10 个卡点还没完，建议跟主人商量回滚，
   把换 so 作为独立课题（需要完整移植壳工程，不是几处适配能搞定）
```

---

## 九、相关文档

| 文档 | 内容 |
|---|---|
| [2026-12-10-so-migration.md](2026-12-10-so-migration.md) | 换 so 执行记录（前 2 个卡点） |
| [2026-12-08-so-options-and-hack.md](2026-12-08-so-options-and-hack.md) | 换 so 可行性评估 + 二进制补丁方案 |
| [2026-12-08-audio-answer-and-correction.md](2026-12-08-audio-answer-and-correction.md) | 音频 bug 根因（为什么换 so 治不了） |
| [2026-12-08-libelectron-handoff.md](2026-12-08-libelectron-handoff.md) | bug 线的原始交接（**注意：其中结论 8「B站不是MSE」是错的**，已在 review 里更正） |
| [2026-12-08-libelectron-handoff-review.md](2026-12-08-libelectron-handoff-review.md) | 我对上面那份交接的核验回执 |
| `docs/STATUS.md` §二之九/二之十 | 换 so 状态 + 白屏真因 |

---

*交接人：主对话（upstream 线）｜2026-12-10 19:5x｜6 个卡点已修，第 7 个可能还在路上*
