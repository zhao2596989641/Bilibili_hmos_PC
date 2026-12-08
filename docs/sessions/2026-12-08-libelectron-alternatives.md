# libelectron.so 替代方案评估（2026-12-08）

> 起因：主人指出「一直等 lib 维护」是个根本性误判 —— 以为 `libelectron.so` 是鸿蒙官方专属库，
> 实际它是**一个个人仓库分发的自编译黑盒**，无人维护。补丁越打越臃肿、维护越来越难，
> 根因是这个运行时本身不可修。本轮任务是找替代方案，实在不行评估手搓。

---

## 一、先把「敌人」量清楚：libelectron.so 到底是什么

前面几轮的认知（包括我自己写进 `docs/UPSTREAM.md` 和 `NOTICE.md` 的）都停在
「163MB C++ 黑盒、不可改」。本轮做了二进制层面的实测，结论要更准确也更严重。

### 1.1 实测数据（`readelf` / `nm` / `strings` 直接量出）

| 项 | 实测值 | 命令 |
|---|---|---|
| 文件大小 | 163,343,192 B（155.8 MB） | `ls -la` |
| ELF 类型 | `ELF shared object, 64-bit LSB arm64, stripped` | `file` |
| **`.text` 段** | **126,301,076 B（120.4 MB）** | `readelf -S` |
| 动态导出符号 | 1,942 | `nm -D --defined-only \| wc -l` |
| 动态导入符号 | 1,331 | `nm -D -u \| wc -l` |
| **依赖的鸿蒙 NDK 库** | **33 个** | `readelf -d \| grep NEEDED` |
| **内核版本** | **Chromium 132.0.6834.161** | `strings \| grep 'Chrome/'` |
| **Electron 版本串** | **`0.0.0-no-git-tag-found`** | 同上 |

### 1.2 结论修正（重要）

**旧认知（错）**：libelectron 是「鸿蒙移植层」，一个把 Electron 接到鸿蒙上的薄适配层。

**实测认知（对）**：它是**一整套自编译的 Electron 运行时**。

证据链：

1. **`.text` 有 120.4MB** —— 鸿蒙适配层不可能有这么大的代码段。这只能是 Chromium + V8 + Node 的完整实现。
2. **`Chrome/132.0.6834.161` 字符串内嵌** —— 内核版本被编进去了。
3. **`0.0.0-no-git-tag-found`** —— 这是 `git describe` 在**没有打过 tag 的源码树**上生成的版本串。
   说明编译者拿了一份 Chromium/Electron 源码自己编，且**没打 tag、没发版本**。
4. **导入 33 个鸿蒙 NDK 库**（`libnative_window`、`libohaudio`、`libnative_media_vdec`、`libace_ndk.z`、
   `libnative_drawing`、`libpasteboard`、`libudmf`、`libnative_vsync`……）——
   这些是它**作为 Chromium 嵌入方**去调用鸿蒙系统能力的接口，不是「薄适配」。
5. **导出 1942 个符号，里面能看到完整 Node.js API**（`node::CreateEnvironment`、`node::Start`、
   `node::Buffer::New`、`node::loader::ModuleWrap::*`）、**Electron 的 IPC 绑定**
   （`electron_common_clipboard`、`electron_renderer_ipc`、`electron_renderer_web_frame`）、
   **完整的内置 JS bundle**（`sandboxed_renderer.bundle.js`、`isolated_renderer.bundle.js`、
   `renderer.bundle.js`、`worker.bundle.js` 全部以明文打进 `.rodata`）。

**所以「等上游修」这件事从来就不成立** —— 没有「上游」，只有一个编译了它然后没再管的人。

### 1.3 谁在维护（已核实，来源：GitHub API + 仓库内容）

| 项 | 值 |
|---|---|
| 分发仓库 | `5-Super-Rookie-5/bilibili-electron-HarmonyOS` |
| 维护者 | **sunshuyu**（GitHub id 52561947，个人账号），邮箱 `1582956180@qq.com` |
| 创建 | 2025-12-01 |
| **最后 push** | **2026-03-07**（`27dd60f`，"update Bilibili to the latest version 1.17.5.4682"） |
| 全部 commit | **5 个** |
| 状态 | 未归档，但实质停更；41 star / 4 open issue / MIT |
| `libelectron.so` 在这个仓库里 | **134 字节的 Git LFS 指针** |

**关键推论**：连 sunshuyu 自己都只是**转手分发**（LFS 指针说明他没把 so 提交进 git 历史）。
真正编译这个 Chromium-for-OHOS 的人/组织，在项目所有文档里**没有任何记录**。

---

## 二、我们和这个黑盒的耦合面到底有多宽（实测）

这一步决定「换掉它」是重写整个项目，还是只换一层壳。**实测结论比预期乐观得多。**

### 2.1 ArkTS 壳 ↔ libelectron 的接触面：**43 个方法 + 1 个字段 = 44 个成员**

`web_engine/src/main/cpp/types/libadapter/index.d.ts` 只导出一个函数：

```ts
export const getNativeContext: (contextType: number) => NativeContext;
```

`NativeContext` 接口（`web_engine/src/main/ets/interface/CommonInterface.ts:63`）就是**全部接触面**，
实测逐项枚举：**43 个方法 + 1 个字段（`JSBind`）**。

- **1 个启动入口**：`runBrowser(vec_args: string[])` —— 整个 Electron 从这里起来
- **1 个渲染进程入口**：`runOtherProcessType(processType)`
- 另有 `registerLifecycle` / `openFile` / `readImageFromReceiver` / `BrowserDestroyed`
- **其余 37 个**全是窗口/输入/主题/拖拽/通知回调（`OnWindowRectChange`、`OnPanEventCB`、
  `SetThemeSource`、`OnDropCB`、`OnNotificationClickCallback` ……）

**关键洞察**：这 44 个成员里，**除了 `runBrowser` 和 `runOtherProcessType`，其余全是「把鸿蒙系统事件
转给 Electron」的胶水**。如果不用 Electron 了，那 37 个回调 + 4 个杂项**根本不需要**——ArkWeb 自己
就是原生组件，它的窗口/输入/拖拽事件由 ArkTS 直接接。

> **另有一条硬证据（本轮新查）**：把这个 `NativeContext` 接口文件与上游壳 `27dd60f` 的同一文件对比，
> **逐字节完全相同（2776 字节）**。说明这个接口面**我们一行都没改过**，完全继承自上游壳。
> → 换运行时如果新版的接口变了，那是「上游壳之间的差异」，改法有明确参照，不是我们自己的历史包袱。

### 2.2 前端 ↔ 主进程的接触面：**40 个 IPC 通道，桥只有 2 个方法**

`main/assets/bili-preload.js` 里 `contextBridge.exposeInMainWorld('biliBridge', {...})`，
整个对象**只有两个方法**：

```js
callNativeSync: (...args) => ipcRenderer.sendSync(...args),   // → ipcMain.on
callNative:     (...args) => ipcRenderer.invoke(...args),     // → ipcMain.handle
```

把 `render/` 下所有 bundle 里 `callNative*(` 的通道名抓出来，**去重后正好 40 个**：

```
app/launchAction            auth/setCookies             window/biliPetAction
config/setDownloadConfig    config/setCustomConfig      app/mainProcessReady
config/getCustomConfig      config/getSystemFont        config/setTheme
config/setDownloadPath      system/gamepadAction        report/reportMainAppLog
update/updatePatchNow       window/openInAppBrowser     auth/switchAccount
download/downloadURL        system/getFontsInfo         config/setSystemFont
config/getIsQuitDialogPoped config/setIsQuitDialogPoped config/setGeneralConfig
config/getDownloadInfo      config/getDlParallelNum     system/getAppCache
system/clearAppCache        window/resetStatus          system/clearDNSCache
config/getUseMediaSession   config/setIsDevMode         update/checkForUpdate
system/getBuvidWlCode       system/getBucketInfo        window/openAppLogWindow
window/openLiveRoomWindow   window/openLiveNowWindow    config/getIsShowConsoleLog
config/setIsShowConsoleLog  app/restart                 app/relaunch
auth/reloadUserInfo
```

### 2.3 主进程自身的结构：NestJS 风格事件总线，Electron API 只是最外层

`main/app.js` 里 IPC 注册走的是一个通用装饰器 `gw(g, h)`：

```js
function gw(g, h) {
  ...
  m && gz["ipcMain"]["on"](g, (...r) => ce(g, true, ...r));      // withSync
  n && gz["ipcMain"]["handle"](g, (...r) => ce(g, false, ...r)); // withAsync
  return applyDecorators(UseFilters(o), gv(g, i, l), MessagePattern(g), q);
}
```

即：主进程业务逻辑挂在**消息总线**上，`ipcMain` 只是把总线接到 Electron 的一层薄壳。
**这意味着替换运行时不需要重写业务逻辑，只需要把总线重新接到 ArkTS 上。**

Electron API 使用面（`main/app.js` 892KB 内统计）：

| API | 次数 | API | 次数 |
|---|---|---|---|
| `webContents` | 187 | `Menu` | 55 |
| `screen` | 54 | `session` | 36 |
| `Tray` | 33 | `Notification` | 30 |
| `BrowserWindow` | 28 | `shell` | 26 |
| `dialog` | 22 | `protocol` | 18 |
| `app.` | 17 | `autoUpdater` | 16 |
| `globalShortcut` | 7 | `nativeTheme` | 6 |
| `systemPreferences` | 3 | `ipcMain` | 2 |
| `clipboard` | 1 | | |

**每一项在 ArkWeb/ArkTS 上都有官方对应物**（见第三节）。

### 2.4 前端本体：标准 Web 应用，几乎不依赖 Node

| 项 | 实测 |
|---|---|
| `app.asar` 条目总数 | **7,842** |
| 解包总大小 | 73.6 MB |
| 其中 `.js` | 4,438 |
| `.map` | 1,452 |
| `.json` | 549 |
| `render/assets` 下 JS bundle | 79 个（最大 `index.55978b26.js` 798KB） |
| **前 20 大 bundle 里的 `require()`** | **只有 3 处**：`util`×2、`crypto`×1 |

**渲染层基本是纯 Web**。`preload` 的 Node 依赖也只有 5 个：`electron`、`fs`、`http`、`os`、`path`。

---

## 三、ArkWeb 能力边界（基于官方文档 MCP 检索，非记忆）

> 数据来源：`mcp__harmonyos_developer_knowledge__searchDocuments`，逐条摘录官方文档原文。

### 3.1 ⭐ 决定性正面结论：**ArkWeb 内核就是 Chromium M132，与我们同代**

官方《ArkWeb简介》约束与限制原文：

| 系统版本 | Chromium 版本 |
|---|---|
| HarmonyOS 4.0 及之前 | M99 |
| HarmonyOS 4.1–5.1 | M114 |
| **HarmonyOS 6.0** | **M132（默认）** / M114（可选） |
| **HarmonyOS 6.1** | **M132** |
| HarmonyOS 7.0 | M144（默认）/ M132（可选） |

我们现在跑的是 **Chromium 132.0.6834.161**。
**HarmonyOS 6.0/6.1 的 ArkWeb = Chromium M132。同代，不会降级。**

这一条基本消灭了「换内核导致前端不兼容」这个最大风险。

还可以主动锁版本：`setActiveWebEngineVersion(ArkWebEngineVersion.M132)`（须在 `initializeWebEngine()` 前调）。

### 3.2 逐项能力对照（Electron 需求 → ArkWeb 支持度）

| 我们现在依赖的 | ArkWeb 对应 | 判定 |
|---|---|---|
| 加载本地站点（`app.asar` 解包目录） | `onInterceptRequest` + `setResponseData(fd)`（响应体可直接喂**文件句柄**，内核负责关闭）→ 虚拟域名 `https://app.local` | ✅ |
| 自定义协议 `app://` | `customizeSchemes` / NDK `OH_ArkWeb_RegisterCustomSchemes`（**必须在引擎初始化前**，否则错误码 17100020） | ✅ |
| **preload 注入** | **`javaScriptOnDocumentStart(scripts)`** —— 官方就是这个定位，是 preload 的等价物，且支持 `scriptRules` 按 URL 过滤 | ✅ |
| `contextBridge.exposeInMainWorld` | `javaScriptProxy`（属性形态，构建即注册）/ `registerJavaScriptProxy`（**需 refresh 才生效，不适合做 preload**） | ✅ |
| `ipcRenderer.sendSync` | NDK `registerJavaScriptProxyEx` + `ArkWeb_ProxyMethodWithResult`，**API 18 起支持 bool/string 返回值**（JS→原生同步） | ✅ |
| `ipcRenderer.invoke`（原生→JS） | `runJavaScript` / `runJavaScriptExt`（**只有异步**，无同步返回） | ⚠️ 需改造 |
| 多窗口 / `window.open` | `multiWindowAccess` + `onWindowNew` + `event.handler.setWebController()`（**不调用会阻塞渲染进程**） | ✅ |
| `frame:false` + 自绘标题栏 | `setWindowDecorVisible(false)` + `setWindowDecorHeight()` + `startMoving()` | ✅ |
| `Tray` 托盘 | `statusBarManager.addToStatusBar()` + `StatusBarViewExtensionAbility`（`SystemCapability.PCService.StatusBarManager`，PC 专属 Kit） | ✅ |
| `Notification` | `notificationManager.publish()` + `wantAgent` | ✅ |
| `clipboard` | `pasteboard` + Web 组件原生剪贴板菜单 | ✅ |
| `dialog.showOpenDialog` | `onShowFileSelector` + `FileSelectorResult.handleFileList()` | ✅ |
| `globalShortcut` | `keyboardShortcut()`（组件级）+ `onKeyPreIme` | ✅ |
| `session` 下载 | `setDownloadDelegate` + `resumeDownload`（**能断点续传，但不能控制分片数**） | ⚠️ |
| `screen` | `display` | ✅ |
| `nativeImage` | `image.PixelMap` | ✅ |
| `autoUpdater` | 无对应（走应用市场或自建） | ❌ 需重写 |
| 崩溃恢复 | **`onRenderExited(renderExitReason)` + `onRenderProcessNotResponding`** | ✅ 比现在强 |

### 3.3 三个必须实测的空洞（不能纸上谈兵）

**(A) B 站是 DASH + MSE，`<video>` 是 `blob:` URL**

`onCreateNativeMediaPlayer` 的 `mediaInfo.mediaSrcList` 对 MSE 源只给 `SourceType.MSE` 枚举值；
官方示例**全部**是「从 `sourceList` 里挑一个 mp4/m3u8 丢给 AVPlayer」。
**文档中未找到「如何接管 MSE/blob 源」的示例或方法。**

两条可能：
- ① 不接管，让 ArkWeb 内核自己播（M132 大概率支持 MSE，但**文档未明说**）
- ② 改 `app.asar` 播放器，把 DASH 的 MPD 地址通过 JSBridge 交给原生 AVPlayer（AVPlayer 官方支持 DASH）

**(B) 同层渲染下弹幕会不会被 Surface 遮挡**

一旦 `<video>` 交给原生 Surface（XComponent），网页 DOM **无法覆盖其上**。
B 站弹幕是 Canvas 覆盖在 video 上的，**这个叠放关系文档里没写，必须实机验证**。

**(C) `onInterceptRequest` 拿不到 POST Data**

B 站的登录/点赞/投币/发弹幕大量走 POST。要拦截 POST 得换 `WebSchemeHandler`（有 `getHttpBodyStream()`）。

### 3.4 一个重要的「没有限制」

官方 FAQ《ArkWeb组件安全》明确写：

> 「注：**纯网页浏览、资源搜索等需要访问全网内容的场景（例如开发浏览器应用）不受本文限制。**」

且《ArkWeb简介》使用场景里直接列了「浏览器网页浏览场景」。
**不像 CEF 那样有「不得用于浏览器」的授权限制。** 这点对我们是实质利好。

---

## 四、⭐ 外部替代运行时调研 —— 找到了真正的替代品

> 调研方式：GitHub API / GitCode / npm registry / Electron 官方 releases API / 官方论坛，全部实测可达性。

### 4.1 最重要的发现：Electron for OHOS 一直是**官方/社区在维护的**

我原来（以及项目文档）的认知是「libelectron 是个没来源的野包」。**这个认知要修正一半**：

- **有官方链路**：华为论坛《Electron 框架 HarmonyOS 开发指导》明确写「鸿蒙上需以 `libelectron.so`、
  `libadapter.so` 与 ArkTS 源码为核心接入 Electron 框架」，Electron 已于 2025-06 开源到 OH 社区。
- **有活跃社区发行版**：`CPF-Electron/Electron`（GitCode/AtomGit），MIT，**54 提交 / 4 分支 / 4 tag**，
  README 有完整构建文档和 2027 年路线图。
- **有官方 SIG 仓**：`openharmony-sig/electron`，Star 100 / Fork 20 / **71 提交**。

**所以我们手上这个 `0.0.0-no-git-tag-found` 不是「唯一的野包」，而是「有人自己从源码编了一份、没打 tag、
然后不再维护」的那一份。官方/社区那份一直在，且还在更新。**

### 4.2 ⭐⭐ 决定性事实：Electron 34 = Chromium 132.0.6834 = 与我们同线

**我亲自用 Electron 官方 releases API 核实过**（`https://releases.electronjs.org/releases.json`）：

```
34.5.8  chrome=132.0.6834.210  node=20.19.1
34.5.7  chrome=132.0.6834.210  node=20.19.1
...
34.4.1  chrome=132.0.6834.210  node=20.18.3
```

以及 `v34.0.2/DEPS` 原文：

```python
'chromium_version': '132.0.6834.159',
'node_version':     'v20.18.1',
```

**我们的 so 是 `Chromium 132.0.6834.161`。**
**Electron 34 全系是 `132.0.6834.159 / .210`。**

→ **同一个 Chromium 主版本（132）、同一个 patch 线（6834）。**
渲染层、Web API、CSS 特性、B 站前端兼容性风险**接近零**。
这不是「升到 144 要全量回归」那种赌博，是**同版本对齐**。

### 4.3 预编译包可匿名下载（实测 HTTP 头）

```
$ curl -sI https://gitcode.com/CPF-Electron/Electron/releases/download/v40.0.1/v40.0.1.20261028.2-release.zip
HTTP/1.1 200 OK
Content-Type: application/x-zip-compressed
Content-Length: 385446137          # 367.6 MB
Last-Modified: Wed, 28 Oct 2026 11:51:46 GMT
```

**不需要华为账号、不需要登录。** 这一点和老资料里「需用华为账号登录 CodeHub 下载」完全不同。

### 4.4 各版本线对照

| 名称 | 仓库 | 维护状态 | Chromium / Node | 备注 |
|---|---|---|---|---|
| **Electron 34 鸿蒙化** | `zhangqingnan_codeing/Electron_CPF` `v34.0.2-openharmony` | **维护中（官方标注「最稳」）** | **132.0.6834 / Node 20.18.1** | **与我们现在同线 → 首选** |
| Electron 40 鸿蒙化 | `CPF-Electron/Electron` `v40.0.1-release` | 活跃，有 2027 路线图 | 144.0.7559.76 / Node 24.11.1 | 跨 12 个大版本，需回归 |
| Electron 37 鸿蒙化 | 同仓 `v37.2.0-openharmony` | 官方称「刚出可能不稳」 | 138 / Node 22.16.0 | 中间选项 |
| Electron 25 鸿蒙化 | 历史版本 | **日落中**（官方原话「逐渐不再维护」） | 114 | 不要选 |
| **bilibili-electron-HarmonyOS（现用）** | `5-Super-Rookie-5` | **实质停更**（9 提交，最后 2026-03-07） | 132.0.6834.161（自编译无 tag） | 当前这份 |

### 4.5 配套工具链已成熟

- `@electron-ohos/electron-builder`（latest `26.8.8`）
- `@ohos-ports-electron/electron-builder`（`27.0.0-alpha.15-electron-oh.0`，2026-12-07 还在发版）

即：**把 Electron 工程打成 hap/app 这件事已经有现成工具，不用自己写打包脚本。**

### 4.6 关于「手搓」的现实评估

| 方案 | 结论 |
|---|---|
| 自己编 Chromium for OHOS | **不可能**。官方 FAQ 明确「当前 HarmonyOS 暂不支持第三方 WebView 内核」；且 `chromium_src` 编译需 Ubuntu 22.04 + >100G 磁盘 + 数小时，产出还不一定能塞进 HAP |
| 用 CEF 替代 | **否决**。① CEF 没有 Node 主进程，`main.js`/`preload.js`/`ipcMain`/`BrowserWindow` 全部跑不起来；② 官方明确「专为独立运行的 CEF 设计，**不支持与其他框架组合使用**」 |
| 用 Tauri/Wails/Neutralino | **否决**。Tauri 的 OHOS 分支自 2026-07 起**无人推进**（社区 2026-11-05 在 OpenHarmony 邮件列表公开求援，7 个 PR 无人审）；Wails 的 OHOS PR 作者明说「不打算合并」；Neutralino 完全无 OHOS 痕迹。且三者都没有 Node 主进程 |
| 「WebView + 独立 Node 进程」 | **不推荐**。华为论坛明确警告 HAP 沙箱下「后台进程、端口监听、文件系统、native 模块都有生命周期和沙箱限制」 |
| 「ArkWeb + NAPI 进程内嵌 Node」 | 技术上可行（`ohos-node-shared` 的 `libnode.so` 121MB），但等于重写整个 Electron 主进程，工作量是换运行时的 5–10 倍，且 Node 在 OHOS 仍是 **Experimental** 支持等级 |

**「手搓」这条路，所有分支都被堵死或代价极高。真正的答案是：不用手搓，官方/社区那份一直在。**

### 4.7 一个必须正视的事实：B 站官方鸿蒙原生客户端已存在

- 2023-11 与华为合作，2024 年底商用，截至 2025-03 已迭代 20+ 版本、下载超 170 万
- 华为官网「鸿蒙电脑已适配应用」清单里**明确列出哔哩哔哩**
- 已接入方舟多媒体引擎、碰一碰分享、小艺语音、实况窗、桌面服务卡片

**这个事实应该反向决定投入量级**：如果目标是「有个好用的 B 站客户端」，官方版更强；
本项目的价值只能是「与 Windows/Linux 版 UI 一致」「可侧载」「可自定义」这几项。

---


---

## 四之二、🔴 重要更正与实测数字留档（2026-12-08 16:0x 补）

> **本节存在的原因有两个**：
> ① 原稿有两条结论方向性错误，已撤回（见下）；
> ② 预编译包的关键数字原先只记录在 handoff 里，**本文件查无**，审计链不闭环。现落档于此。

### A. ❌ 撤回：原「B 站播放器不是 MSE」判定**完全反了**

原稿结论「B 站播放器不走 MSE、`core.js` 不在本地 asar」是错的。
**错因**：扫描用了 `glob.glob('*.js')`，**只扫 `render/assets/` 顶层**，漏掉子目录。

**实测（asar 权威副本）：**
| 位置 | 大小 | `new MediaSource` | `addSourceBuffer` | `SourceBuffer` | `dashjs` | `__dashjs_factory_name` |
|---|---|---|---|---|---|---|
| **`render/assets/lib/core.js`** | **10,097,755 B** | **1** | **2** | **58** | **157** | **117** |
| 其余 81 个 bundle | — | 0 | 0 | 1 | 0 | 0 |

`__dashjs_factory_name` 117 次 = **dash.js 框架标志性字符串**，不可能误判。
另有 `BwpMediaSource`×6、`__ENABLE_WASM_PLAYER__`×11、`switchPlayAt`×5 佐证这是 B 站播放器内核。
`main/app.js` 里 `PLAYER_DEFAULT_PATH = "./assets/lib/core.js"` 直接指向它。

**⇒ B 站 PC 播放器 = dash.js + MSE + `blob:` URL，这是事实。**
**⇒ 原稿据此推出的「MSE 接管不是路线 C 必答题」作废；§3.3(A) 的 MSE 死穴判断恢复有效。**
**⇒ 路线 C（ArkWeb 重写）的成本里必须计入 MSE 接管。**

**另修一个统计口径**：`render/assets` 下 JS 是 **顶层 80 / 含子目录 82**（不是 79）。

### B. ❌ 撤回：原「音频输出路径被重写」判断不成立

证据链被推翻：`[AudioStream]` 初始化检查链（含 `SetRendererCallback` 返回值检查）
**在我们现在跑的旧包里一字不差全都有**（`[AudioStream]` 前缀 9 处）。

**真·新增只有 3 条**：`OH_AudioRenderer_SetIndependentAudioSessionStrategy` /
`AudioRenderer Release failed` / `AudioFrame cannot hold resampled data`。

**另发现一个更深的误导**：`OHOSAudioOutputStream` 不是「消失」，是**改名**成 `OhosAudioOutputStream`
（旧 5 / 新 0 → 旧 0 / 新 6）。同一份代码，只改了大小写。

**音频唯一实质变化**：`PumpSamples failed, audio_renderer_ is nullptr` 旧 0 → 新 1（多加一个错误分支），
而**我们的崩溃串 `PumpSamples failed, callback_ is nullptr` 旧 2 → 新 1，没修掉**。

**⇒ 换运行时不要押注「治好音频」。价值只能写在「有维护方 / 可提 issue / 可跟版本 / 崩溃可观测」。**

### C. 预编译包实测数字留档（供审计复核）

包：`v34.8.6-20260929.1-release.zip`（348,924,781 B，HTTP 200 可匿名下载）
解包：zip 内是 `libelectron_132.tar.gz`（352,357,512 B），再解开得 `libelectron/`。

**产物位置（本机）**：`$HOME/cpf_probe/`（`$HOME=/data/storage/el2/base/haps/entry/files`）

| 项 | 值 |
|---|---|
| `libelectron.so` | **166,750,776 B** |
| `libadapter.so` | **7,669,536 B**（旧 1,586,024，近 5 倍） |
| `libffmpeg.so` | **2,181,544 B**（旧 2,181,528） |
| 内核版本 | **`Chrome/132.0.6834.161`**（与我们**逐字符相同**） |
| Electron 版本串 | `0.0.0-no-git-tag-found`（也相同） |
| `NativeContext` 接口段 | **3,619 B / 60 成员**（旧 2,776 B / 44 成员） |
| 壳工程文件数 | **134**（旧 126） |
| 壳文件集差异 | **新独有 13 / 我们独有 5 / 共有相同 53 / 共有不同 68** |
| 目标 SDK | `ohos-sdk-linux-6.1.1.125` |
| `compatibleSdkVersion` | `6.0.0(20)`（与我们相同） |

**接口 diff（`NativeContext` 44 → 60）：**
- ✅ `runBrowser` / `BrowserDestroyed` / `registerLifecycle` **签名完全相同**
- 🔴 **删除 1 个**：`runOtherProcessType` → 被 `runArkProcess(entryParams, fdsFrom, fdsTo)` 取代
- ➕ 新增 17 个，全是**可选回调**（折叠屏、继承恢复、托盘退出、JIT 开关等）

**⇒ 必须改的只有 1 个文件**：`web_engine/src/main/ets/process/WebChildProcess.ets`
（新包给了现成写法，12 行）

**resfile 对比（同源、非同一次构建）：**
| 文件 | 结果 |
|---|---|
| `icudtl.dat` / `chrome_100_percent.pak` / `chrome_200_percent.pak` | ✅ **逐字节相同** |
| `v8_context_snapshot.bin` / `resources.pak` / `snapshot_blob.bin` | ❌ 不同 |

**⇒ 必须整套换 resfile，不能混用。**

### D. 壳工程到底在不在 —— 统一口径

| 对象 | 有壳？ |
|---|---|
| **源码仓** `CPF-Electron/Electron@v34.0.2-openharmony` | **❌ 没有**（`ohos_hap/` 404） |
| **预编译 zip** `v34.8.6-20260929.1-release.zip` | **✅ 有，完整一套**（`libelectron/ohos_hap/`） |

壳由 `patches/electron.patch` **生成**，不是不存在：
`override_files.sh` 原文注释「会创建 `src/ohos/app/ohos_hap` 工程结构」。

**⇒ 我们拿到的预编译包含壳，可直接做三方合并。**

### E. 🆕 官方实战知识（值得进 PLAYBOOK）

`prepare_hap_resources.sh` 官方原文注释：

> ```
> # resources/resfile/resources/app 是被 electron 加载的应用目录。漏了它，
> # electron 起来无 app 可加载 → JS 侧 app.exit(1) → appspawn 判为
> # "Unexpected call: exit(1)" 直接 SIGABRT，表现为装到设备上启动即退出。
> ```

**⇒ 这是「装上去启动即退出」的官方解释**，直接对应我们在 `logs/` 里见过的
`Unexpected call: exit(1)`。**「启动即退出」首查项。**

## 五、四条路线与成本判断（按推荐度排序）

### 🥇 路线 A：换成官方/社区维护的 Electron 34 鸿蒙化运行时 —— **首选**

**一句话：不重写任何东西，只把「自己编的那份 so」换成「社区维护的那份 so」，Chromium 版本还不跳。**

| 项 | 内容 |
|---|---|
| 取什么 | `Electron_CPF` 的 `v34.0.2-openharmony` 分支预编译发行版 |
| 换什么 | `electron/libs/arm64-v8a/*`（`libelectron.so` + `libadapter.so` + `libffmpeg.so` + `libc++_shared.so`）+ `web_engine/src/main/resources/resfile/`（`icudtl.dat`、`snapshot_blob.bin`、`*.pak`、`locales/`） |
| 不动什么 | **`app.asar`（我们全部 7 个补丁文件）、业务逻辑、40 个 IPC 通道、前端** |
| 内核变化 | 132.0.6834.**161** → 132.0.6834.**159/.210** —— **同主版本同 patch 线** |
| 许可 | MIT |
| 成本 | 中（一次性） |

**为什么这是首选**：
1. **Chromium 不跳版本**。这是最关键的——不需要重测前端、不需要担心 B 站播放器、不需要重做 MSE 验证。
2. **不是「换框架」，是「换构建」**。我们的 ArkTS 壳（`WebAbility` 1097 行 / `AppWindowAdapter` 1401 行）
   **理论上可以整体保留**，只要 `libadapter.so` 的 `NativeContext` 44 个成员（43 方法 + 1 字段）接口没变。
3. **补丁全部保留**。guard v13–v16、warm-show、fs-exit、media-bridge 一行都不用改。

**⚠️ 最大不确定性（必须先验证，不能假设）**：
> **`NativeContext` 的 44 个成员签名在 v34.0.2 里有没有变？**
> 如果变了，壳工程要跟着改——但改的是「适配签名」，不是重写业务。这个必须先 diff 两边的
> `index.d.ts` / `NativeContext` 定义，**半小时能出结论**。
> 第二重不确定：**音频 `PumpSamples` 崩溃是否随之消失**。已知官方在 `114_trunk` 修过同类问题
> （`chromium_src` PR #2484），132 分支有没有等价修复查不到确证，**只能实测**。

**验证成本极低**：下载 367MB 包 → 解出 `libs` 和 `resfile` → 替换 → 编译 → 装上跑一集视频。
**半天内能出「行 / 不行」的结论。**

### 🥈 路线 B：升到 Electron 40（Chromium 144）—— 长期解

| 项 | 内容 |
|---|---|
| 取什么 | `CPF-Electron/Electron` `v40.0.1-release`（367.6MB，实测可匿名下） |
| 内核变化 | 132 → **144**，跨 12 个大版本 |
| 收益 | 唯一有明确版本承诺的（2027 年路线图：Q1 46/M160、Q2 48/M168、Q3 49/M172、Q4 51/M180） |
| 风险 | B 站播放器 / 注入脚本要完整回归；官方称 37/40「刚出可能不稳」，稳定线仍是 34 |

**建议**：先把 A 落地跑稳，再考虑 B。**不要一上来就跳 144。**

### 🥉 路线 C：ArkWeb 重写 —— 只在 A/B 都失败时才考虑

| Phase | 内容 | 工作量 |
|---|---|---|
| 0 | ArkWeb（M132）直接播 B 站流验证 + 弹幕叠层验证 | 1–2 天，决定是否成立 |
| 1 | `onInterceptRequest`+fd 挂载 asar 到虚拟域名；`javaScriptOnDocumentStart` 重建 preload；NDK JSBridge 承接 40 通道 | 中 |
| 2 | 原生补齐：托盘、无边框窗口、下载器、崩溃恢复 | 中 |
| 3 | 退役全部 Electron 补丁 | 小（删代码） |

**收益**：内核随 OTA、崩溃可观测、音频不再走 `libohaudio` 黑盒、补丁归零。
**代价**：主进程 Node 逻辑全部重写成 ArkTS/NDK，工作量是路线 A 的 **5–10 倍**，且失去跟
`bilibili-linux` 同步升级的能力。

**一个已查清的关键点（消除 C 的最大疑问）**：
B 站 PC 播放器**不是 MSE**。我把 `render/assets` 全部 79 个 bundle 扫了一遍，
`new MediaSource` / `addSourceBuffer` **出现 0 次**（`MediaSource.isTypeSupported` 只用于能力探测）。
真正的播放器是主进程通过 IPC `system/getPlayerInfo` 返回 `playerSrc`，前端**动态插入 `<script>`**
从 B 站服务端拉 `core.js`。所以「MSE 接管」这个文档空洞**不是路线 C 的必答题**。

### ❌ 路线 D：手搓运行时 —— 全线否决

| 想法 | 否决理由 |
|---|---|
| 自己编 Chromium for OHOS | 官方 FAQ：「当前 HarmonyOS **暂不支持第三方 WebView 内核**」。且编译需 Ubuntu 22.04 + >100G 磁盘 |
| 用 CEF 替代 | ① CEF 无 Node，`main.js`/`ipcMain`/`BrowserWindow` 全跑不了；② 官方明确「**不支持与其他框架组合使用**」 |
| 用 Tauri/Wails/Neutralino | Tauri OHOS 分支自 2026-07 **无人推进**（社区 2026-11 在邮件列表公开求援）；Wails PR 作者明说「不打算合并」；Neutralino 无 OHOS 痕迹。且都无 Node 主进程 |
| WebView + 独立 Node 进程 | 华为论坛警告 HAP 沙箱下「后台进程、端口监听、native 模块都有生命周期限制」 |
| ArkWeb + NAPI 内嵌 Node | 技术可行，但等于重写整个主进程（= 路线 C 的成本），且 Node 在 OHOS 仍是 **Experimental** 等级 |

---

## 六、建议的下一步（等主人拍板）

### 第 1 步：先做接口 diff（**30 分钟，零风险，决定一切**）

下载 `v34.0.2-openharmony` 包，只解出 `libadapter` 的 `index.d.ts` / `NativeContext` 定义，
和我们的 `web_engine/src/main/ets/interface/CommonInterface.ts` 逐方法对比。

- **签名一致 → 路线 A 基本稳了**，直接做第 2 步
- **签名有变 → 评估差异面**，改壳是「改适配」不是「重写」，仍可控

### 第 2 步：真机验证（半天）

替换 `libs` + `resfile` → 编译 → 装上 → 跑一集视频 → 观察：
1. 能否正常启动（验证 `NativeContext` 接口兼容）
2. 视频能否播放 + **音频 `PumpSamples` 崩溃是否消失**（本轮核心目标）
3. 我们的补丁（guard v16 / fs-exit / warm-show）是否仍然生效

### 第 3 步：验收后清理

- 若音频崩溃消失 → **可以开始批量退役补丁**（guard v16 的位置恢复、media-bridge 的绕行等）
- 更新 `docs/STATUS.md`、`docs/UPSTREAM.md`、`NOTICE.md` 里的 libelectron 来源说明

---

## 七、本轮不做的事

- 不改任何生产代码（本轮是评估）
- 不动 asar（基线仍为 `a3365fcb` / 67/67）
- 不承诺验证结果 —— `NativeContext` 兼容性和音频修复都需要实测，**不在这份文档里假装已经知道答案**

---

*记录人：bug 线（dsv4-flash）｜2026-12-08*
