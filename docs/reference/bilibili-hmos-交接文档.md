# bilibili_hmos 项目交接文档（Fairy 还原自代码 diff · 2026-10-12）

> 本文档是「任务交接」的唯一可信源。上次工作在 2026-08-25~08-27 的对话中进行，
> 对话内容已丢失，以下内容全部通过 git diff 与 fix(mX) 注释标记还原。

## 一、项目架构（三层上游链）

```
msojocs/bilibili-linux            （上游 · 活跃 · Linux 版 B 站客户端）
  ├─ 1.19.0-3 (2026-09-28) = B站官方 v1.19.0.5062   ← resources/bilibili-linux（最新克隆）
  └─ 1.18.0-1 (2026-08-02)                           ← old/bilibili-linux-master（旧版快照）
        ↓ 移植
5-Super-Rookie-5/bilibili-electron-HarmonyOS   （鸿蒙移植 · 停更）
  └─ 唯一 commit 27dd60fd08226bc0cfb7b1980c9a339b9d4a4b1e
     ├─ old/bilibili-electron-HarmonyOS             = 该 commit + 主人修复（27 文件 +236/-68）
     └─ resources/bilibili-electron-HarmonyOS       = 该 commit 干净克隆（2026-10-09）
```

- 移植项目两个 module：`electron/`（壳 + libelectron.so 鸿蒙 electron 运行时 163MB LFS）、
  `web_engine/`（web 引擎 + app.asar 66MB LFS + 解包 app/ 目录）。
- app/ 结构：index.js + main/（主进程）+ render/（渲染进程）+ package.json，标准 electron 应用。
- bilibili-linux 的 asar 产出工具链：tools/ 下 `update-bilibili.sh`（拉官方新版）、
  `app-decrypt.js`（解密官方 asar）、`js-decode.js`/`bridge-decode.js`（反混淆）、
  `setup-bilibili.sh`、`extension.sh`（注入扩展）等。
- har 文件：old/bilipc.bilibili.com.har（4.5MB，2026-08-26，B 站 API 抓包，上次分析用）。

## 二、上次已修复清单（带 fix(mX) 注释，在 old/bilibili-electron-HarmonyOS 内）

| 编号 | 文件 | 问题 |
|---|---|---|
| bug-b | web_engine/.../ability/WebAbility.ets | **窗口偏左**：OnWindowRectChange 漏加 rect.left，app 记忆位置错误贴左边缘 |
| 前端 | render/assets/player.6d21313e.js | **稍后再看卡顿**：新增 renderLimit=fe(100)，P===2(稍后再看)模式下列表 slice(0,renderLimit) 截断渲染，滚动距底<600px 增量 +100（无限滚动） |
| m1 | WebAbility + SystemFloatingWindowAdapter | displayIdChange 监听重复注册（复制粘贴了两段相同代码） |
| m2 | components/WebWindow.ets | 关窗只清拖拽上下文不清 messageBox 注册 |
| m3a/3b | DialogAdapter + MessageBox | 找不到父窗口静默失败；二次弹窗防连点失效 |
| m4/m5 | NotificationAdapter | 按钮下标 0 当 falsy；授权失败通知残留队列 |
| m6 | PermissionManagerAdapter | 缺 return，callback 调两次结果矛盾 |
| m7/m7b/m8 | AppWindowAdapter | show=false 反而创建登录窗；destroy 失败引用泄漏；PixelMap 失败 promise 无人处理窗口静默创建失败 |
| m9/m9b | PrintAdapter | 打印文件路径累积重复打印；fd 泄漏 |
| m10 | IMFAdapter | off 后标志不复位 |
| m11 | SpeechAdapter | volume undefined 导致异常 |
| m13-* | BLE/Device/Display/I18n/Media 五个 Adapter | 监听重复注册，事件成倍投递 |
| m15-a~e | App/FileManager/Media/ShapeDetection | 失败分支不回调 → JS Promise 永久 pending |
| s1 | WebAbility | 两个 while(true) 无上限死循环 |
| s2 | WebAppAdapter | bundleName 硬编码 chromium 模板残留 com.huawei.ohos_chromium |
| s3 | utils/KVStore.ets | 硬编码 com.haitai.htrlbrowser（其他项目拷贝残留） |
| c8 | electron/.../QuickLoginButtonComponent.ets | error 未收窄 BusinessError 即取字段 |
| 杂项 | string.json / module.json5 ×2 | 应用名改「哔哩哔哩」；BrowserAbility 补 label；requestPermissions usedScene 由 FormAbility 改 EntryAbility |

## 三、重要环境事实

1. **LFS 陷阱**：libelectron.so / app.asar 在 zip 解压版（*-main 目录）里是 134B 的 LFS 指针，
   在 git clone 版里是真实文件。git status 显示 M 属正常（smudge 状态差异），不是人为修改。
2. **前端修改流程**：改 app/render/assets/*.js 后需要**重新打包 app.asar**
   （上次 asar mtime 比 player.js 晚 1 分钟，证明改后重打包了）。运行时加载的是 asar。
3. 本机 git 在 `/storage/Users/currentUser/.harmonybrew/bin/git`（2.55.0），PATH 默认没有。
4. WorkBuddy 终端 shim 会污染第三方 CLI；hmdfs 不支持 chmod/硬链接/flock。
5. 鸿蒙 skill 已装到工作区：`.workbuddy/skills/harmonyos-development`
   （覆盖 API 22-24 + API 26 Beta1；**正式版 API 26 以华为官网为准**，skill 仅作辅助）。

## 四、本次任务（2026-10-12 立项）

1. 修 bug：鸿蒙端继续排查 + 主人随时反馈。
2. 跟进更新：参照 bilibili-linux 1.19.0-3（官方 v1.19.0.5062）更新鸿蒙端前端包，
   灵活使用鸿蒙原生组件（不盲从），遵守鸿蒙设计/开发规范，兼顾原生组件性能优势。
3. 最终代码放 `codes/` 文件夹。

## 五、2026-10-12 三轮审查结果 + n 系列修复（Fairy 本轮）

**验证结论**：上次 27 文件修复全部正确（逻辑/API/引用存在性全过）；
renderLimit 修复确认已打进 asar（md5 一致）；main/app.js asar 内为已修改版
（downloads 路径 + 明文包名，磁盘 app/ 只是部分解包残留，**asar 是权威源**）；
theme css/README 的 asar-磁盘差异仅 CRLF 换行符，无害。

**本轮新增修复 n1~n27（28 个标记，全部带注释）**，修改版 = `codes/bilibili-electron-HarmonyOS`（权威副本）：
- n1/n2: BLE startAdvertising / setServicesMap 无 catch → callback 挂起
- n3~n6: 蓝牙四监听无幂等/泄漏（m13 同类加固：stateChange/discovery×2/advertising）
- n7/n8: DragParamManager 拖拽数据 undefined 覆盖 + JSON.parse(undefined) 崩溃
- n9~n11: SubWindowAdapter proxy 双空静默挂起 / minimize 无 catch / addReuseWindow 判空缺 return
- n12/12b: openPermissionConfirm 两分支 callback 永不触发（权限高频）
- n13/13b: showHuaweiQuickLogin 两分支 callback 永不触发（扫码登录高频）
- n14: WebBaseExtensionAbility createSubWindow windowProxy 空时 Promise 永不 settle
- n15: DeviceAdapter.getRawDescriptor catch 不回调（USB）
- n16: FilePickerAdapter 安装包对话框 autoCancel:true → 点外部关闭下载流程卡死（下载高频）
- n17/n18: WebAbility getWebappInfo/updateWebAppIcon 未处理 rejection（KV 数据损坏崩溃面）
- n19: needDarkMode 把 COLOR_MODE_DARK(=0) 当 falsy 误报日志
- n20~n22: closeNotification / 浮动窗 destroyWindow / terminateSelf 批量 无 catch
- n23/23b: WebAppAdapter getKVStore 不在 try 内挂起 + kvStore 空时误报成功
- n24/n25: 两处窗口 id falsy 防御
- **性能优化 n26/n27**: 主窗口 + 浮动窗的 windowSizeChange 高频事件
  leading+trailing 节流（16ms）——原来每帧多次「getWindowProperties IPC + 同步 native 调用」，
  弱处理器拖动/缩放卡顿主源；现首帧立即、中间合并、尾帧精确。

**审查方法论**（下轮复用）：三轮 = ① git diff 逐文件审查 ② 模式扫描
（判空后继续走/falsy/while(true)/硬编码/on-off 对称/then-catch，可用 Explore 子代理交叉）
③ 前端 asar 专项 + 可构建性。语法验证用 git diff -U0 逐 hunk 括号净值法
（全文件粗检会误报——字符串字面量干扰）。

**环境**：~/.ohos/config 有自动签名材料（侧载链路通）；工程 API 22 编译；
hvigor daemon 有本机记录但项目缺 hvigorw wrapper（侧载构建时需补）；
本机 git 在 ~/.harmonybrew/bin；grep 的 `\|` 不可靠必须用 -E。

**待办**：主人侧载验证 → 反馈 bug → 通过后跟进 1.19.0（Task #4）。
侧载时需在 DevEco 配置自动签名（build-profile 引用 default 签名但未定义）。
