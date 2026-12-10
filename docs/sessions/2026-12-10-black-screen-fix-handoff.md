# 交接：换 so 后「打开黑屏」—— 第 7 个卡点已定位并修复，待真机验证

> **交接人**：bug 线对话（本对话）｜**时间**：2026-12-10 19:5x
> **上一手**：[2026-12-10-so-migration-handoff.md](2026-12-10-so-migration-handoff.md)（主对话，修了 6 个卡点）
> **当前状态**：**黑屏根因已定位并修复，编译通过，新包已出，等真机验证**
> **一句话**：不是渲染层坏了，是**壳少注册了两个 JS 函数**，导致 libadapter 拿不到 `NodeContent`，surface 建不出来。

---

## 〇、结论先行

| 项 | 值 |
|---|---|
| 症状 | 窗口出来了，不崩了，但**全黑**（页面其实加载完了） |
| 根因 | `AppWindow.Bind` / `AppWindow.UnBind` 两个 JS 绑定**根本没注册** |
| 修复 | 2 个文件，+50 / -3 行 |
| asar | **`5b54c758`**（未变，本次只改壳，没动 asar） |
| HAP | **326,929,196B** / 2026-12-10 19:56 |
| 桌面包 | `bilibili-HMOS-新so-v34.8.6-同层渲染修复-20261210.hap`（md5 `99e2735f`） |
| 验证 | `verify_hap.py` ✅ / `verify_patches.py` **67/67** ✅ / HAP 内 bak 数 = 0 |

---

## 一、怎么定位的（证据链，不是猜）

### 1.1 先排除「没加载」

黑屏第一反应是「页面没起来」。日志直接否掉了这个假设：

```
19:49:53.986  probe event: event=csshide  href=...#/page/home/recommends&title=哔哩哔哩
19:49:55.448  probe event: event=splash   href=...#/page/home/recommends&title=哔哩哔哩
19:49:55.449  splashReady broadcast to AppStorage
19:49:56.020  (WindowController) › Search page ready!
```

**页面路由到了、标题有了、splash 走完了、连 `Search page ready!` 都打了。**
后续 87 秒里 `/assets/*.js|css` 一直在刷 —— Vue 应用完整跑起来了。

⇒ **JS 层没问题，问题在「画到屏幕上」这一段。**

### 1.2 再确认「窗口和 surface 对象都建了」

```
19:49:49.862  (WindowFactory) › Main window created!
19:49:54.909  (WindowFactory) › Player window created!
19:49:55.178  (WindowFactory) › Player window created!
19:49:49.822  ohos_window_manager.cc(94)] Get surface id: 7430293424171
19:49:54.891  ohos_window_manager.cc(94)] Get surface id: 7430293424172
19:49:55.152  ohos_window_manager.cc(94)] Get surface id: 7430293424175
```

⇒ 窗口、surface **ID 都分配了**。不是「没建 surface」，是 **surface 没被填内容**。

### 1.3 关键对比：新旧包的 XComponent 路径根本不同

| 标记 | 旧 so（16:25，能显示） | 新 so（19:49，黑屏） |
|---|---|---|
| `NodeHandleImpl` | 0 | **1**（`Initialize success, support node handle feature`） |
| `AddWindow` | 0 | **9** |
| `GetWidgetId` | 0 | **9** |
| `XComponentManager::Initialize idStr: browserN:xcomponent` | **5**（正常初始化） | **0** |
| 页面 | `pages/Index`（普通 XComponent） | `pages/NodeHandleWindow`（ContentSlot） |

**旧 so 走的是 `XComponent({id, type: SURFACE})` 老路**，日志里有 `XComponentManager::Initialize idStr: browser1:xcomponent`。
**新 so 走同层渲染（NodeHandle）**，页面变成 `ContentSlot(this.nodeContent)`，
`XComponentManager::Initialize napi_unwrap fail` 是这条新路下的正常噪音，不是病因。

### 1.4 找到真正的断点

`NodeHandleWindow` 的 `aboutToAppear()` 里做了：
```typescript
this.nodeHandleManager.addNodeContent(this.xComponentId, this.nodeContent);  // ← 存进去了
this.nativeContext.OnAbilityStartedCB(this.xComponentId);
```

**存进去了，但谁来取？** 全仓 grep `getNodeContent`：

```
（无任何调用点）
```

再查上游 CPF v34.8.6 里谁取：

```typescript
// 上游 web_engine/src/main/ets/adapter/AppWindowAdapter.ets:888
bind(id: string, callback: (nodeContent: NodeContent | undefined) => void) {
  let nodeContent = this.nodeHandleManager.getNodeContent(id);
  ...
  callback(nodeContent);
}
```

而上游的绑定层：
```typescript
// 上游 jsbindings/AppWindowAdapterBind.ets
JsBindingUtils.bindFunction("AppWindow.Bind", bind);
JsBindingUtils.bindFunction("AppWindow.UnBind", unbind);
```

**我们的 `AppWindowAdapterBind.ets` 里这两行 —— 不存在。**
我们的 `AppWindowAdapter` 里 `bind` / `unbind` 方法 —— 也不存在。

### 1.5 因果链闭合

```
NodeHandleWindow 存 NodeContent 进 NodeHandleManager
        ↓
libadapter（C++）需要 NodeContent 来挂 NodeHandleXComponentImpl 的 surface
        ↓
它通过 JS 函数 AppWindow.Bind 来取
        ↓
我们的壳没注册这个函数 → 调用落空（连日志都没有，因为函数都不存在）
        ↓
NodeContent 拿不到 → surface 挂不上内容
        ↓
窗口在、页面 JS 全跑完、surface id 也分配了，但一帧都不画  ← 黑屏
```

**为什么日志里没有 `bind node handle ... failed` 警告？**
因为那个 warn 在**我们没搬过来的方法里**。函数都没注册，libadapter 调不到，自然不会打日志。
这正是最容易误判的地方 —— **「日志里没有报错」≠「没出错」**。

---

## 二、改了什么（2 个文件，+50 / -3）

### 2.1 `web_engine/src/main/ets/adapter/AppWindowAdapter.ets`

```diff
-import { display, window } from '@kit.ArkUI';
+import { display, NodeContent, window } from '@kit.ArkUI';
+import { NodeHandleManager } from '../common/NodeHandleManager';
```

```diff
   private deviceInfoAdapter: DeviceInfoAdapter;
   private themeAdapter: NativeThemeAdapter;
+  private nodeHandleManager: NodeHandleManager;
```

```diff
     @inject(DeviceInfoAdapter) deviceInfoAdapter: DeviceInfoAdapter,
-    @inject(NativeThemeAdapter) themeAdapter: NativeThemeAdapter
+    @inject(NativeThemeAdapter) themeAdapter: NativeThemeAdapter,
+    @inject(NodeHandleManager) nodeHandleManager: NodeHandleManager
   ) {
     ...
     this.themeAdapter = themeAdapter;
+    this.nodeHandleManager = nodeHandleManager;
```

文件末尾新增两个方法（与上游逐字对齐，只多一行 info 日志）：

```typescript
bind(id: string, callback: (nodeContent: NodeContent | undefined) => void) {
  let nodeContent = this.nodeHandleManager.getNodeContent(id);
  if (!nodeContent) {
    LogUtil.warn(TAG, 'bind node handle with node content failed, not find node content for id' + id);
    callback(undefined);
    return;
  }
  LogUtil.info(TAG, 'bind node handle ok for id' + id);   // ← 我们加的，方便真机确认这条链路通了
  callback(nodeContent);
}

@LogMethod
unbind(id: string, callback: (nodeContent: NodeContent | undefined) => void) {
  let nodeContent = this.nodeHandleManager.getNodeContent(id);
  if (!nodeContent) {
    LogUtil.warn(TAG, 'unbind node handle with node content failed, not find node content for id' + id);
    callback(undefined);
    return;
  }
  callback(nodeContent);
}
```

### 2.2 `web_engine/src/main/ets/jsbindings/AppWindowAdapterBind.ets`

```diff
-import { window } from '@kit.ArkUI';
+import { NodeContent, window } from '@kit.ArkUI';
```

```diff
+function bind(id: string, callback: (nodeContent: NodeContent | undefined) => void) {
+  implAppWindowAdapter().bind(id, callback);
+}
+
+function unbind(id: string, callback: (nodeContent: NodeContent | undefined) => void) {
+  implAppWindowAdapter().unbind(id, callback);
+}
```

```diff
     JsBindingUtils.bindFunction("AppWindow.GetWindowId", getWindowId);
+    JsBindingUtils.bindFunction("AppWindow.Bind", bind);
+    JsBindingUtils.bindFunction("AppWindow.UnBind", unbind);
```

---

## 三、真机验证要点

### 3.1 装哪个

```
桌面 / bilibili-HMOS-新so-v34.8.6-同层渲染修复-20261210.hap
      md5 99e2735f7a9f...   326,929,196B
```

⚠️ 桌面上那个 `DI注入修复` 的旧包（326,924,657B）**已被本包取代并删除**，别装错。
回退包 `bilibili-HMOS-基线包-a3365fcb-20261208.hap` **没动**。

### 3.2 看什么（按优先级）

**① 最关键：有没有这两行日志**

```bash
grep -a 'bind node handle' logs/This*PC-*-hilog.txt
```

- 出现 `bind node handle ok for idbrowser1` → **链路通了，应该不黑屏**
- 出现 `bind node handle with node content failed, not find node content for id...` → 函数注册对了，但 `xComponentId` 对不上（见 §五.1）
- **一行都没有** → 绑定还是没生效，检查 `AppWindowAdapterBind.bind()` 是否被调用

**② 画面**

- 主窗应该显示 B 站首页（推荐流）
- 视频页应该能播

**③ 如果还是黑屏**

按顺序查（不要跳）：
1. `grep 'NodeHandleImpl Initialize'` —— 确认走的是 NodeHandle 路
2. `grep 'bind node handle'` —— 按上面三种情况分
3. 如果 `ok` 打了但依然黑 → 问题不在 Bind，转去看 compositor / GPU（`grep -E 'SwapBuffers|FrameSink|EGL|gl_'`）
4. 拿 `hilog-render.txt`（`gather-logs.sh` v4），`hilog-app.txt` 过滤掉了 renderer 子进程

---

## 四、⚠️ 还没补的绑定（下一轮，别现在动）

我扫了全部 `jsbindings/*.ets`，**上游有、我们缺**的绑定函数清单（共 22 个）：

| 文件 | 缺失 |
|---|---|
| `AppWindowAdapterBind.ets` | `SetFocusable` / `SetWindowShadow` / `SetWindowIcon` / `ShiftWindowMouseEvent` / `ShiftWindowTouchEvent` ← **Bind/UnBind 已本次补上** |
| `ElectronAppAdapterBind.ets` | `GetHostName` / `GetLoginItemSettings` / `GetPackagePublicInfo` / `SetLoginItemSettings` |
| `PopupWindowAdapterBind.ets` | `GetOriginWindowId` / `SetBackgroundColor` / `SetContentProtection` / `SetEnabled` / `SetOpacity` / `SetWindowShadow` / `StartWindowMoving` |
| `SystemFloatingWindowAdapterBind.ets` | `SetBackgroundColor` / `SetContentProtection` / `SetEnabled` / `SetOpacity` / `SetWindowShadow` |
| `NotificationAdapterBind.ets` | `SetBadgeNumber` |
| `PrintAdapterBind.ets` | `startPrint` |
| `SubWindowAdapterBind.ets` | `ReuseSubWindow` |

**为什么不一起补**：这些不影响「能不能显示」。`SetWindowShadow` 日志里已经在报
`GetJSFunction AppWindow.SetWindowShadow failed`，但那是阴影没了，不黑屏。
**先验证黑屏修好，再按实际出现的功能缺失逐个补** —— 不要为了「对齐」一次全搬，
我们这些文件里有大量自己的补丁（`AppWindowAdapter` 我们 1401 行 vs 上游 946 行）。

---

## 五、悬而未决 / 需要盯的

### 5.1 `xComponentId` 与 `addNodeContent` 的 id 是否一致

`WebNodeHandleWindow.aboutToAppear()` 里：
```typescript
this.nodeHandleManager.addNodeContent(this.xComponentId, this.nodeContent);
```
`xComponentId` 来自 `@LocalStorageLink('xcomponentId')`。
日志里看到的 id 是 `browser1` / `browser3` / `browser4`（来自 `onCreate` 的
`ConfigData.WINDOW_PREFIX + widgetId`）。

libadapter 调 `AppWindow.Bind` 时传的 id 是否也是 `browser1` 这种格式 —— **需要真机日志确认**。
如果不一致，会出现 `not find node content for id...`，那就是字符串格式对不上，好修。

### 5.2 `NodeContent` 的生命周期

`aboutToDisappear()` 里 `removeNodeContent`。如果窗口切换时 NodeContent 被提前删了，
`bind` 会拿不到。日志里 19:49:54.949 有
`RSNodeMap::UnregisterNode: node id ... not found`，可能是相关噪音，先观察。

### 5.3 音频 bug 仍然没治

换 so **治不了** `PumpSamples failed, callback_ is nullptr`（字节级实测两包都有）。
**别把这次换 so 当成音频修复。** 本轮的收益是：黑屏修复 + 有了可维护的运行时。

### 5.4 上游还有 8 个 ets 没搬

见上一份交接 §3.1。判据不变：**先看真机还缺什么，再补什么**，不要盲目对齐。

---

## 六、构建 / 验证 / 回滚

```bash
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
unset NODE_OPTIONS

# 构建前必做：把 .bak 移出 resfile（否则会被打进 HAP）
find codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile -name '*.bak*' \
  -exec mv {} tools/backups/ \;

cd codes/bilibili-electron-HarmonyOS
node /storage/Users/currentUser/.deveco/bin/devecocli build --product default --build-mode debug

cd ../..
python3 tools/verify_hap.py      --expect-md5 5b54c758
python3 tools/verify_patches.py  --expect-md5 5b54c758
unzip -l codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap | grep -c bak   # 必须 0
```

**回滚**（本次改动极小，回滚就是 revert 两个文件）：

```bash
git checkout HEAD -- \
  codes/bilibili-electron-HarmonyOS/web_engine/src/main/ets/adapter/AppWindowAdapter.ets \
  codes/bilibili-electron-HarmonyOS/web_engine/src/main/ets/jsbindings/AppWindowAdapterBind.ets
```

或者装桌面回退包 `bilibili-HMOS-基线包-a3365fcb-20261208.hap`（旧 so，能显示但视频页有问题）。

---

## 七、给核验方的检查清单

- [ ] `git diff` 只有 2 个文件、+50/-3 行，没有误改我们自己的补丁
- [ ] `AppWindowAdapter.bind()` 与上游 `v34.8.6` 逐字一致（只多一行 info 日志）
- [ ] `AppWindow.Bind` / `AppWindow.UnBind` 的字符串**大小写正确**（`UnBind` 是驼峰 B）
- [ ] `NodeHandleManager` 已在 `CommonModule` 注册（上一手 卡点 6 做的，本次依赖它）
- [ ] HAP 里 `bak` 数 = 0，体积 ≈ 327MB
- [ ] 真机：`grep 'bind node handle'` 有输出，且画面不黑

---

## 八、一句话给主人

> 黑屏不是渲染坏了，是壳少注册了两个函数（`AppWindow.Bind`/`UnBind`），
> 导致 C++ 侧拿不到 `NodeContent`，surface 建了但没内容。
> 已补，编译过，67/67 检查全过，新包在桌面，**装上去看有没有 `bind node handle ok` 这行日志**。

---

*交接人：bug 线对话｜2026-12-10 19:5x｜第 7 个卡点已修，第 8 个可能还在路上*
