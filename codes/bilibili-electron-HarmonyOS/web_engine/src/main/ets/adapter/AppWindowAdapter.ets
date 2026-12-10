// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { inject, injectable } from 'inversify';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import bundleManager from '@ohos.bundle.bundleManager';
import { BusinessError } from '@ohos.base';
import common from '@ohos.app.ability.common';
import { contextConstant, StartOptions } from '@kit.AbilityKit';
import { display, NodeContent, window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import Want from '@ohos.app.ability.Want';

import { AbilityManager } from '../common/AbilityManager';
import { BaseAdapter } from '../common/BaseAdapter';
import { ConfigData } from '../common/Constants';
import { ContextAdapter } from './ContextAdapter';
import { IStyleData, IUpdateStyle, WindowStyle } from '../common/WindowStyle';
import LaunchHelper from '../utils/LaunchHelper';
import LogMethod from '../common/LogDecorator';
import LogUtil from '../utils/LogUtil';
import { NewWindowParam, PointCoordinate, WindowType, WindowBound, WindowPreferences, ILoginInfo, ILogin, kAbilityMap } from "../interface/CommonInterface"
import { DeviceInfoAdapter } from '../adapter/DeviceInfoAdapter';
import { NativeThemeAdapter } from './NativeThemeAdapter';
import { NodeHandleManager } from '../common/NodeHandleManager';

const TAG: string = 'AppWindow';

@injectable()
export class AppWindowAdapter extends BaseAdapter {
  private abilityManager: AbilityManager;
  private bundleName: string = 'com.huawei.ohos_electron';
  private bundleFlags = bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION |
                        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_METADATA;
  private queryWindowNum: number = 10;  
  private ctxAdapter: ContextAdapter;
  private defaultBackgroundColor: string = '#00000000';
  private loginWindow: window.Window | null = null;
  private deviceInfoAdapter: DeviceInfoAdapter;
  private themeAdapter: NativeThemeAdapter;
  // fix(so-migrate v7, 2026-12-10): 同层渲染（NodeHandle）回传通道。
  // 新运行时 libadapter 通过 JS 函数 `AppWindow.Bind` / `AppWindow.UnBind` 向壳索取
  // NodeContent（NodeHandleXComponentImpl 需要它来建 surface）。我们没有这两个函数，
  // 于是 libadapter 拿不到 NodeContent → surface 建不出来 → 窗口有、页面 JS 全跑完、
  // 但一帧都不显示（黑屏）。日志证据：页面路由、splashReady、标题都正常，唯独无绘制。
  private nodeHandleManager: NodeHandleManager;

  // fix(boot-smooth v1): 启动期主窗几何锁（PC 2in1）。
  // 现象（19:10 冷启动实测）：主窗尺寸要变三次——
  //   03.561 系统默认 2090×1394 → 03.656 记忆尺寸 2476×1581 → 07.347 maximize 3120×1961。
  // 中间那次（67%→79%）没有系统过渡动画（只有 maximize 有），看起来像"换了个窗口"，很割裂。
  // 处理：主窗在"客户端首次 maximize 之前"丢弃所有 setBounds 请求（Electron 的
  // mainWindowState 恢复、我们自己的尺寸记忆都走这条），窗口保持系统给的初始矩形，
  // 直到 maximize 一次性放大（带系统动画）。15s 兜底解锁，避免窗口化用户被永久锁死。
  private bootGeoLocked: boolean = true;
  private bootGeoLockAt: number = Date.now();
  private bootGeoLogOnce: boolean = false;
  private static BOOT_GEO_LOCK_MS: number = 15000;

  // fix(win-show-early v1): 「先出窗口、再加载内容」。
  // 现象（2026-11-04 实测）：点直播 → openLiveRoomWindow 19.959 → loadURL 20.182 →
  //   真正 WINDOW_SHOWN 21.638，用户先干等 1.5s 才看见窗口，然后才开始加载。
  // 根因：客户端建窗时 show:false，要等页面 ready-to-show 才 show()；而 StartOptions 里
  //   我们一直传 STARTUP_HIDE，系统连“空壳窗口”都不给。
  // 处理：启动完成后、由用户动作拉起的窗口改用 STARTUP_SHOW —— 系统立刻给一个带背景色的
  //   窗口壳，Index 页随后盖上 logo 层，内容加载完再交接（不再有 1.5s 的“什么都没发生”）。
  // 排除：① 主窗（走既有启动流程）② 启动期预创建的播放窗（点视频才该出现）
  //   ③ 模态/带标题栏的窗口（登录、各类弹窗，交给客户端自己 show）。
  private adapterStartAt: number = Date.now();
  private firstNonMainSeen: boolean = false;

  // fix(fs-exit v1, 2026-11-28): 网页全屏退出救场（顽疾）。
  // 现象（主人自 2026-11 起多次反馈，2026-11-04 日志亦确认）：播放页双击退出全屏时，
  //   页面层（HTML5 Fullscreen API）确实退出，但窗口仍停在 FULL_SCREEN 整屏尺寸，不缩小。
  // 根因：B 站播放器用的是 requestFullscreen/exitFullscreen，移植层把网页全屏实现成
  //   "窗口 FULL_SCREEN"；退出时主进程/移植层没有一方调用 AppWindow.SetFullscreen(false)，
  //   原 unMaximize 也只是一发了事（无校验），窗口就永远停在全屏。
  // 处置：① unMaximize 增加"recover → 350ms 验状态 → 仍全屏再 recover"的自愈校验；
  //   ② setBounds 在 FULL_SCREEN/MAXIMIZE 下收到"明显更小"的矩形时，视为上层要还原窗口，
  //   先 recover 再落地矩形（原来这种请求被状态守卫整段跳过，也是窗口不缩小的直接原因之一）；
  //   ③ 渲染进程侧 fs-exit 补丁退出网页全屏时主动 invoke('window/setFullScreen', false)。
  private fsExitAt: Map<number, number> = new Map<number, number>();
  private static FS_EXIT_DEBOUNCE_MS: number = 1200;
  private static FS_EXIT_SHRINK_RATIO: number = 0.85;
  // fix(fs-exit v2, 2026-12-05): 350 → 700ms。
  // 实测（12-05 日志 23:00 段）：23:00:17.294 已下发 setFullScreen(false)，
  //   23:00:17.695(400ms 回读) 与 23:00:18.502(after1200) 仍读到 fs=true，
  //   系统真正的 RECOVER 事件落在 23:00:19.119 —— **距下发 1.83 秒**。
  //   原 350ms 的两轮复验在系统响应之前就跑完了，于是日志一路报"stuck"、
  //   实际上窗口稍后自己恢复了（用户观感=慢一拍、像没退成功）。
  // 处置：单轮等待拉到 700ms（覆盖系统常见的 0.6~0.9s 响应），
  //   并把复验轮次从 2 提到 3（最多 2.1s），确保能跨过 1.8s 这个实测上限。
  private static FS_EXIT_VERIFY_DELAY_MS: number = 700;
  private static FS_EXIT_MAX_ROUNDS: number = 3;

  private shouldStartupShow(param: NewWindowParam): boolean {
    if (param.show) {
      return true;
    }
    if (param.window_id === ConfigData.DEFAULT_WINDOW_ID || param.is_modal || !param.hide_title_bar) {
      return false;
    }
    const elapsed: number = Date.now() - this.adapterStartAt;
    // fix(win-show-early v4, 2026-11-27): 主窗开屏就绪（splashReady）前，绝不提前显示隐藏窗。
    // 现象（主人 11-27 实报）：冷启动会冒出一个白色小窗缩在左上角，点视频就在该窗播放，
    // 点“恢复”才正常。根因链：客户端把播放窗模式持久化（PLAYER_WINDOW_MODE=mini），冷启动会
    // **预创建** mini 播放窗并传 show:false（等用户点视频才显示）；本补丁的 15s 启发式
    // 把“启动 15s 后创建的隐藏窗”当成用户拉起，STARTUP_SHOW 直接把壳窗口亮出来
    // → 白底 + mini 尺寸/落点（页面还没加载），于是看到白色小窗。
    // 处置：开屏就绪前一律保持 STARTUP_HIDE；这里的窗口就是启动期的“第一个非主窗”
    // （预创建播放窗/深链窗），记入 firstNonMainSeen，开屏后用户拉起的窗口不再被 15s 规则误拦。
    // 同时拒绝对 0 尺寸窗口提前显示（预创建参数缺失时更安全）。
    if (AppStorage.get<boolean>('splashReady') !== true) {
      this.firstNonMainSeen = true;
      LogUtil.info(TAG, 'boot-early-show: splash not ready, keep window hidden, id=' +
        param.window_id + ' (t+' + elapsed + 'ms)');
      return false;
    }
    if (param.bounds.width <= 0 || param.bounds.height <= 0) {
      LogUtil.info(TAG, 'boot-early-show: empty bounds, keep window hidden, id=' + param.window_id +
        ' (t+' + elapsed + 'ms)');
      return false;
    }
    if (!this.firstNonMainSeen) {
      this.firstNonMainSeen = true;
      if (elapsed < 15000) {
        LogUtil.info(TAG, 'boot-early-show: keep precreated window hidden, id=' + param.window_id +
          ' (t+' + elapsed + 'ms)');
        return false;
      }
    }
    LogUtil.info(TAG, 'boot-early-show: show window early, id=' + param.window_id +
      ' (t+' + elapsed + 'ms)');
    return true;
  }

  private isMainWindowId(id: number): boolean {
    try {
      return this.abilityManager.getProxy(id)?.getWindowId() === ConfigData.DEFAULT_WINDOW_ID;
    } catch (err) {
      return false;
    }
  }

  private bootGeoLockedFor(id: number): boolean {
    if (!this.bootGeoLocked) {
      return false;
    }
    // 仅 PC(2in1)：平板走全屏/自由多窗，几何由系统管，锁住反而会留下错误尺寸。
    if (deviceInfo.deviceType !== '2in1') {
      this.bootGeoLocked = false;
      return false;
    }
    if (!this.isMainWindowId(id)) {
      return false;
    }
    if (Date.now() - this.bootGeoLockAt > AppWindowAdapter.BOOT_GEO_LOCK_MS) {
      this.bootGeoLocked = false;
      LogUtil.info(TAG, 'boot-geo: lock expired, geometry changes re-enabled');
      return false;
    }
    return true;
  }

  constructor(
    @inject(AbilityManager) abilityManager: AbilityManager,
    @inject(ContextAdapter) ctxAdapter: ContextAdapter,
    @inject(DeviceInfoAdapter) deviceInfoAdapter: DeviceInfoAdapter,
    @inject(NativeThemeAdapter) themeAdapter: NativeThemeAdapter,
    @inject(NodeHandleManager) nodeHandleManager: NodeHandleManager
  ) {
    super();
    this.abilityManager = abilityManager;
    this.ctxAdapter = ctxAdapter;
    this.deviceInfoAdapter = deviceInfoAdapter;
    this.themeAdapter = themeAdapter;
    this.nodeHandleManager = nodeHandleManager;

    try {
      let data = bundleManager.getBundleInfoForSelfSync(this.bundleFlags);
      this.bundleName = data.name;
    } catch (err) {
      let message = (err as BusinessError).message;
      LogUtil.error(TAG, `getBundleInfoForSelfSync failed.: ${message}`);
    }

    // fix(player-center v2): 提前把可用区缓存好（异步 API），播放窗创建时即可同步使用
    this.refreshAvailableArea();
  }

  private getWindow(id: number): window.Window | undefined {
    return this.abilityManager.getProxy(id)?.getWindow();
  }

  private backgroundColor(useDarkMode: boolean): string {
    if (useDarkMode || this.themeAdapter.isDarkMode()) {
      return NativeThemeAdapter.DARK_BACKGROUND_COLOR;
    }
    return NativeThemeAdapter.LIGHT_BACKGROUND_COLOR;
  }

  // fix(player-center v2): 新窗口"垂直居中"补偿（v1 因取不到系统栏高度而从未生效）。
  // v1 用 getWindowAvoidArea(TYPE_SYSTEM) 拿任务栏高度，但 PC(2in1) 模式下该接口恒返回 0
  // （实测 20:48 那次日志里没有 center-up，窗口仍停在整屏居中的 412），于是改用
  // display.getAvailableArea()——DisplayAdapter 实测它稳定给出 3120×1961。
  // B 站客户端按 display.bounds（整屏 3120×2080）算 (屏高-窗高)/2，比可用区中心低 59px；
  // 再叠加一个 1% 窗高的"视觉中心"微抬（人眼对大窗口的中心感知略偏上）。
  // 只对「确实摆在整屏正中」的窗口生效：用户拖过/记忆过位置的一律不干预。
  private availTop: number = -1;
  private availHeight: number = -1;

  // fix(mini-v1): 无边框窗口登记表（window_id → 该窗口 hideTitleBar=true）。
  // 现象（21:07 实测）：B 站小窗把播放窗设成 600×360，落地却变成 1150×698。
  // 原因在 setBounds：它对 hasFrame=true 的窗口补 drawableRect 边距
  // （实测 left=275 / top=63），而播放窗是无边框的，补完刚好 600+275×2=1150、
  // 360+63+275=698。这里记住"创建时声明无边框"的窗口，setBounds 一律不补边。
  private framelessWindows: Set<string> = new Set<string>();

  private isFramelessWindow(id: number): boolean {
    try {
      const name: string | undefined = this.abilityManager.getProxy(id)?.getWindowId();
      return name !== undefined && this.framelessWindows.has(name);
    } catch (err) {
      return false;
    }
  }

  private windowNameOf(id: number): string | undefined {
    try {
      return this.abilityManager.getProxy(id)?.getWindowId();
    } catch (err) {
      return undefined;
    }
  }

  // fix(live-center v1): 大窗口"默认打开居中"——把播放页那套落点公式照搬到直播窗等窗口。
  // 背景：播放窗/直播窗的默认位置都由客户端 WinStateKeeper 的 cC 算（**整屏居中**，
  //   比可用区中心低约半个任务栏），而且 createWindow 的 StartOptions 会被随后的 setBounds
  //   覆盖（实测 want=324 / 实际=400），所以"默认打开居中"必须做在 setBounds 上。
  // v2（2026-11-03）：放宽为"创建后 5 秒内**每次** setBounds 都校正"——实测客户端会连发
  //   两次 setBounds（第二次把第一次的 316 又打回历史位置 304，11-03 日志 browser4），
  //   只做第一次会被回退。5 秒后恢复保守规则，不与用户拖动/缩放打架。
  //   窗口面积 ≥ 屏幕 15%（排除小窗/宠物窗/小弹窗）。日志关键字 `live-center:`。
  // fix(live-center v3): 每次校正都要 moveWindowToAsync（一次同步 IPC + 系统动画），
  //   v2 的"5 秒内每次 setBounds 都校正"在 1~2px 抖动上也会重发（11-03 日志 3~4 次）。
  //   死区 4px：偏差不足 4px 视为已在目标位置，不动；每窗最多校正 N 次（再多说明客户端
  //   在跟我们拉锯，继续硬抢只会闪屏，宁可停在偏移几像素的位置并留 warn）。
  // fix(live-center v3.1): MAX 2 → 4。依据 2026-11-04 10:31 日志（browser3 同窗 4 次真实校正，
  //   Δ78/19/17/80，全部超过 4px 死区；第 4 次是窗口被拉回 412 后重校到 332）。
  //   MAX=2 会让第 3、4 次被跳过 → 窗口停在 412（目标 332，偏低 80px）。
  //   4 = 实测最坏情况；再多就属于客户端与我们互相拉扯，那时宁可留 warn。
  private windowCreatedAt: Map<string, number> = new Map<string, number>();
  private liveCenterFixes: Map<string, number> = new Map<string, number>();
  private static DEFAULT_PLACE_MS: number = 5000;
  private static LIVE_CENTER_DEAD_BAND: number = 4;
  private static LIVE_CENTER_MAX_FIX: number = 4;

  // perf(p3): 窗口级缓存的淘汰——过了"默认落点"窗口期就没人再用这两张表，
  // 顺手删掉，避免长会话里按窗口名累积（窗口名 browserN 会一直增长）。
  private dropWindowCaches(name: string): void {
    this.windowCreatedAt.delete(name);
    this.liveCenterFixes.delete(name);
  }

  private shouldForceDefaultCenter(name: string | undefined, width: number, height: number): boolean {
    if (name === undefined) {
      return false;
    }
    const created: number | undefined = this.windowCreatedAt.get(name);
    if (created === undefined) {
      return false;
    }
    if (Date.now() - created > AppWindowAdapter.DEFAULT_PLACE_MS) {
      this.dropWindowCaches(name);
      return false;
    }
    if (this.availHeight <= 0 || height <= 0 || width <= 0) {
      return false;
    }
    try {
      const d = display.getPrimaryDisplaySync();
      if (width * height < d.width * d.height * 0.15) {
        return false;
      }
    } catch (err) {
      return false;
    }
    return true;
  }

  private refreshAvailableArea(): void {
    try {
      display.getPrimaryDisplaySync().getAvailableArea().then((area: display.Rect) => {
        this.availTop = area.top;
        this.availHeight = area.height;
      }).catch(() => {});
    } catch (err) {
    }
  }

  // "按可用区居中 + 视觉微抬"的目标 top（不判断是否居中，只算值）。
  // 播放页/直播窗的默认落点共用这一套公式。
  // 下限锁死 availTop：窗口高于可用区时（全屏/最大化）公式会算出负数 top，
  // 虽被系统拒绝(1300010)但会留下错误调用与告警（2026-11-05 日志实测 0 -> -79）。
  private defaultCenteredTop(height: number): number {
    const opticalLift: number = Math.min(20, Math.round(height * 0.015));
    const top: number = Math.round(this.availTop + (this.availHeight - height) / 2 - opticalLift);
    return top < this.availTop ? this.availTop : top;
  }

  // 返回值 = 该窗口应使用的 top。**必须用返回值，不能依赖就地修改**：
  // `param.bounds` 是 napi 侧的桥接对象，每次属性访问可能返回新副本，
  // 改它不会影响调用方后续读到的值（v2 首版就栽在这里：center-up 算出 339，
  // 实际 StartOptions.windowTop 仍是 410）。
  // v3: 入参改成 (top, height)：setBounds（真正决定落点）与 createWindow 共用同一套判断。
  private adjustWindowTop(top: number, height: number): number {
    try {
      if (height <= 0) {
        return top;
      }
      if (this.availHeight <= 0) {
        // 缓存未就绪（应用刚启动）：本次不动，下一次再补
        this.refreshAvailableArea();
        return top;
      }
      // 窗口高度 ≥ 可用区 → 已经是全屏/最大化，没有"垂直居中"的余地，
      // 再算只会得到负 top（2026-11-05 日志：全屏播放窗 0 -> -79，move 被系统拒 1300010）。
      if (height >= this.availHeight) {
        return top;
      }
      // 整屏高：优先 display.height；异常(≤可用区)时用"客户端整屏居中"反推 2*top+height
      const displayH: number = display.getPrimaryDisplaySync().height;
      let screenH: number = 0;
      if (displayH > this.availHeight && displayH <= this.availHeight * 1.3) {
        screenH = displayH;
      } else {
        const implied: number = top * 2 + height;
        if (implied >= this.availHeight && implied <= this.availHeight * 1.3) {
          screenH = implied;
        }
      }
      if (screenH <= 0) {
        return top;
      }
      const centerY: number = top + height / 2;
      if (Math.abs(centerY - screenH / 2) > 24) {
        return top;
      }
      const newTop: number = this.defaultCenteredTop(height);
      if (newTop === top) {
        return top;
      }
      LogUtil.info(TAG, 'center-up: ' + top + ' -> ' + newTop +
        ' (screenH=' + screenH + ', availTop=' + this.availTop + ', availH=' + this.availHeight +
        ', winH=' + height + ')');
      return newTop;
    } catch (err) {
      LogUtil.warn(TAG, 'center-up failed: ' + JSON.stringify(err));
      return top;
    }
  }

  @LogMethod
  createWindow(param: NewWindowParam) {
    let abilityName: string = kAbilityMap.get(param.ability_type) ?? 'EntryAbility';
    // fix(mini-v1): 记住无边框窗口，setBounds 不再给它补装饰边距
    if (param.hide_title_bar) {
      this.framelessWindows.add(param.window_id);
    }
    // fix(live-center v1): 记录创建时刻——用于判定"这次 setBounds 是不是刚开窗的默认落点"
    // fix(live-center v3): 同名窗口重建时把校正计数清零（旧窗口的计数不能带到新窗口上）
    this.windowCreatedAt.set(param.window_id, Date.now());
    this.liveCenterFixes.delete(param.window_id);
    const want: Want = {
      bundleName: this.bundleName,
      abilityName: abilityName,
      parameters: {
        'xcomponentId': param.window_id,
        'windowType': WindowType.MAIN_WINDOW,
        instanceKey: param.window_id,
        'hideTitleBar': param.hide_title_bar,
        'useDarkMode': param.use_dark_mode,
        'minimizable': param.minimizable,
        'maximizable': param.maximizable,
        'closable': param.closable,
        'alwaysOntop': param.always_on_top,
        'resizable': param.resizable,
        'isModal': param.is_modal,
        'isPanel': param.is_panel,
        'webappWindow': param.app_id
      }
    };

    let windowClass = this.ctxAdapter.getActiveProxy().getWindow();
    const windowProp = windowClass?.getWindowProperties();

    // fix(player-center v2): 播放窗/弹窗落点比视觉中心低半个任务栏 → 启动前上移补偿。
    // 注意：bounds 只取一次（桥接对象每次访问都可能是新副本），后续全部用这个局部变量。
    // v3: 这里只是"首帧"的保险——播放窗是隐藏创建的，最终落点由后面的 setBounds 决定。
    const bounds: WindowBound = param.bounds;
    // fix(win-show-early v1): 每窗只判定一次（该函数带"首个非主窗"标记副作用），两条 Launch 路径共用。
    const startupShow: boolean = this.shouldStartupShow(param);
    const adjustedTop: number = this.adjustWindowTop(bounds.top, bounds.height);
    let leftBorder: number = param.hide_title_bar ? 0 : windowProp?.drawableRect.left || 0;
    let topBorder: number = param.hide_title_bar ? 0 : windowProp?.drawableRect.top || 0;
    let imagePixelMap: image.PixelMap;
    let color = new ArrayBuffer(0);

    image.createPixelMap(color, {
      size: {
        height: bounds.height + leftBorder + topBorder,
        width: bounds.width + leftBorder + leftBorder,
      }
    }).then((data) => {
      imagePixelMap = data;
      let options: StartOptions = {
        processMode: contextConstant.ProcessMode.ATTACH_TO_STATUS_BAR_ITEM,
        startupVisibility: startupShow ? contextConstant.StartupVisibility.STARTUP_SHOW : contextConstant.StartupVisibility.STARTUP_HIDE,
        windowLeft: bounds.left - leftBorder,
        windowTop: adjustedTop - topBorder,
        windowWidth: bounds.width + leftBorder + leftBorder,
        windowHeight: bounds.height + leftBorder + topBorder,
        startWindowIcon: imagePixelMap,
        startWindowBackgroundColor: this.backgroundColor(param.use_dark_mode)
      }
      if (param.is_panel) {
        options.windowMode = AbilityConstant.WindowMode.WINDOW_MODE_FULLSCREEN;
      }
      if (param.display_id != -1) {
        options.displayId = param.display_id;
      }
      LaunchHelper.LaunchWithOptions(this.ctxAdapter.getActiveContext(), want, options);
    }).catch((err: BusinessError) => {
      // fix(m8): 原代码 PixelMap 创建失败(如 bounds 为 0)时 promise rejection 无人处理,
      // 整个 LaunchWithOptions 不执行,新窗口静默创建失败。降级为不带启动图直接拉起窗口。
      LogUtil.error(TAG, 'createPixelMap failed, launch window without startup icon. Cause: ' + JSON.stringify(err));
      let options: StartOptions = {
        processMode: contextConstant.ProcessMode.ATTACH_TO_STATUS_BAR_ITEM,
        startupVisibility: startupShow ? contextConstant.StartupVisibility.STARTUP_SHOW : contextConstant.StartupVisibility.STARTUP_HIDE,
        windowLeft: param.bounds.left - leftBorder,
        windowTop: param.bounds.top - topBorder,
        windowWidth: param.bounds.width + leftBorder + leftBorder,
        windowHeight: param.bounds.height + leftBorder + topBorder,
        startWindowBackgroundColor: this.backgroundColor(param.use_dark_mode)
      }
      if (param.is_panel) {
        options.windowMode = AbilityConstant.WindowMode.WINDOW_MODE_FULLSCREEN;
      }
      if (param.display_id != -1) {
        options.displayId = param.display_id;
      }
      LaunchHelper.LaunchWithOptions(this.ctxAdapter.getActiveContext(), want, options);
    })
  }

  @LogMethod
  closeWindow(id: number) {
    // perf(p3): 窗口销毁时淘汰本窗口的窗口级缓存（创建时刻 / 校正计数 / 无边框登记）
    const closedName: string | undefined = this.windowNameOf(id);
    if (closedName !== undefined) {
      this.dropWindowCaches(closedName);
      this.framelessWindows.delete(closedName);
      // fix(window-cache-cap v1, 2026-11-27): 这两张表原先不在 closeWindow 清理——
      // ① lastShowAt 按窗口 id 累积（show 时写、只有 hide 才删）；② pageReady_* 写进
      // AppStorage 后永不删除。窗口销毁时一并清掉，避免长会话/多窗口累积。
      this.lastShowAt.delete(id);
      try {
        AppStorage.delete('pageReady_' + closedName);
      } catch (eReady) {
      }
    }
    let context = this.abilityManager.getProxy(id)?.getWindowContext() as common.UIAbilityContext;
    context?.terminateSelf()
      .catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to close window. Cause: ' + JSON.stringify(err));
      });
  }

  @LogMethod
  setMaximizable(id: number, maximizable: boolean) {
    let proxy = this.abilityManager.getProxy(id);
    let preferences: WindowPreferences | undefined = proxy?.getWindowPreferences();
    if (preferences) {
      preferences.maximizable = maximizable;
      proxy?.setWindowPreferences(preferences);
      if (!preferences.hideTitleBar)
        proxy?.getWindow()?.setWindowTitleButtonVisible(preferences.maximizable, preferences.minimizable, preferences.closable);
    }
    let windowStage = proxy?.getWindowStage();
    if (!maximizable) {
      windowStage?.setSupportedWindowModes([bundleManager.SupportWindowMode.FLOATING]);
    } else {
      windowStage?.setSupportedWindowModes([bundleManager.SupportWindowMode.FLOATING, bundleManager.SupportWindowMode.SPLIT, bundleManager.SupportWindowMode.FULL_SCREEN]);
    }
  }

  @LogMethod
  setMinimizable(id: number, minimizable: boolean) {
    let proxy = this.abilityManager.getProxy(id);
    let preferences: WindowPreferences | undefined = proxy?.getWindowPreferences();
    if (preferences) {
      preferences.minimizable = minimizable;
      proxy?.setWindowPreferences(preferences);
      if (!preferences.hideTitleBar)
        proxy?.getWindow()?.setWindowTitleButtonVisible(preferences.maximizable, preferences.minimizable, preferences.closable);
    }
  }

  @LogMethod
  setClosable(id: number, closable: boolean) {
    let proxy = this.abilityManager.getProxy(id);
    let preferences: WindowPreferences | undefined = proxy?.getWindowPreferences();
    if (preferences) {
      preferences.closable = closable;
      proxy?.setWindowPreferences(preferences);
      if (!preferences.hideTitleBar)
        proxy?.getWindow()?.setWindowTitleButtonVisible(preferences.maximizable, preferences.minimizable, preferences.closable);
    }
  }

  @LogMethod
  setWindowButtonVisibility(id: number, visible: boolean) {
    let proxy = this.abilityManager.getProxy(id);
    let preferences: WindowPreferences | undefined = proxy?.getWindowPreferences();
    if (preferences) {
      preferences.maximizable = visible;
      preferences.minimizable = visible;
      preferences.closable = visible;
      proxy?.setWindowPreferences(preferences);
      proxy?.getWindow()?.setWindowTitleButtonVisible(preferences.maximizable, preferences.minimizable, preferences.closable);
    }
  }

  @LogMethod
  getWindowButtonVisibility(id: number): boolean {
    let proxy = this.abilityManager.getProxy(id);
    let preferences: WindowPreferences | undefined = proxy?.getWindowPreferences();
    if (preferences) {
      return preferences.maximizable || preferences.minimizable || preferences.closable;
    }
    return false;
  }

  @LogMethod
  setAlwaysOnTop(id: number, onTop: boolean) {
    // fix(boot-focus v2, 2026-11-06): 开屏抢前台的真凶就在这里。
    //   客户端建主窗时带 `alwaysOnTop: true`（上游模板默认值），鸿蒙的 setWindowTopmost
    //   是"提到所有应用之上"。日志两轮独立复现，都是「置顶成功 → 14~29ms 后 WINDOW_VISIBLE」：
    //     21:14:57.784 topmost → 21:14:57.813 WINDOW_VISIBLE
    //     21:15:50.335 topmost → 21:15:50.349 WINDOW_VISIBLE
    //   用户开屏时切到别的应用，就会被这一下拽回来。
    //   处置：启动期（几何锁未释放 = 主窗还没最大化/没超时）忽略"置顶为真"的请求。
    //   启动结束后客户端自己的 applyMainWindowState 会按"是否钉住"重新下发，功能不受影响。
    if (onTop && deviceInfo.deviceType === '2in1' && this.bootGeoLocked &&
      (Date.now() - this.bootGeoLockAt <= AppWindowAdapter.BOOT_GEO_LOCK_MS)) {
      LogUtil.info(TAG, `setAlwaysOnTop(true) ignored during boot, id=${id}`);
      return;
    }
    let windowClass = this.getWindow(id);
    let promise = windowClass?.setWindowTopmost(onTop);
    promise?.then(() => {
      LogUtil.info(TAG, `Succeeded in setting the window to be topmost.`);
    }).catch((err: BusinessError) => {
      LogUtil.error(TAG, `Failed to set the window to be topmost. Cause code: ${err.code}, message: ${err.message}`);
    });
  }

  // fix(flash-v1): 同窗口 show 请求合并表（id → 上次 show 的时间戳）。
  // 鸿蒙移植层把 showAbility 实现成"隐藏→显示"的完整过渡（实测每次约 40ms：
  // Hide(MINIMIZE) → OnNewWant → Show），对已可见窗口再调一次就是肉眼可见的闪窗。
  private lastShowAt: Map<number, number> = new Map<number, number>();

  @LogMethod
  showWindow(id: number) {
    // fix(win-show-early v3): 客户端只在网页 ready-to-show 时才调 show()。
    // 窗口若已被我们提前显示（STARTUP_SHOW），这次调用会走到下面的"already showing"跳过分支——
    // 正好把它当作"页面首帧就绪"信号：写 AppStorage，Index 侧轮询到就撤掉遮挡白底的底色层。
    try {
      const readyName: string | undefined = this.windowNameOf(id);
      if (readyName !== undefined && readyName !== '') {
        AppStorage.setOrCreate('pageReady_' + readyName, true);
      }
    } catch (eReady) {}
    // fix(flash-v1): Electron 的 BrowserWindow.show() 对"已可见"窗口是幂等的（不改变画面），
    // 但移植层把 showAbility 实现成"隐藏→显示"的完整过渡，于是重复调用 = 闪窗。
    // 开屏时实测被调用 3 次（50.479/50.481 连发 + 建播放窗后再来一次），
    // 对应 3 次 Hide(MINIMIZE)→Show，用户看到"闪三下 / 跳三下"。
    // 两道过滤：① 已可见 → 与 Electron 语义对齐，直接跳过（窗口在后台/最小化时
    // isWindowShowing() 为假，仍会正常前移）；② 800ms 内的重复请求 → 合并（兜住
    // "窗口尚未可见时连发"的开屏场景）。
    let proxy = this.abilityManager.getProxy(id);
    try {
      let win: window.Window | undefined = proxy?.getWindow();
      if (win && win.isWindowShowing()) {
        let focused: boolean = false;
        try {
          focused = win.isFocused();
        } catch (eFocus) {}
        LogUtil.info(TAG, `showWindow skipped (already showing, focused=${focused}), id=${id}`);
        return;
      }
    } catch (eState) {
      // 状态查询失败（窗口未就绪/已销毁）→ 按原逻辑继续，避免把窗口卡死
      LogUtil.warn(TAG, `showWindow state check failed: ${JSON.stringify(eState)}`);
    }
    let now: number = Date.now();
    let last: number = this.lastShowAt.get(id) ?? 0;
    if (now - last < 800) {
      LogUtil.info(TAG, `showWindow skipped (duplicate within 800ms), id=${id}`);
      return;
    }
    this.lastShowAt.set(id, now);

    let context = proxy?.getWindowContext() as common.UIAbilityContext;
    context?.showAbility().then(() => {
      LogUtil.info(TAG, `showAbility success`);
      // fix(player-center v3): 显示完成后兜底校正一次——播放窗的落点可能来自 StartOptions
      // （会被客户端覆盖）或 setBounds，这条不关心来源，只看最终矩形是否"整屏居中"。
      this.centerFixAfterShow(id);
    }).catch((err: BusinessError) => {
      LogUtil.error(TAG, `showAbility fail, err: ${JSON.stringify(err)}`);
    });
  }

  // fix(player-center v3): 显示后兜底校正：窗口"按整屏居中"时抬到可用区中心 + 视觉微抬（仅 PC 2in1）。
  private centerFixAfterShow(id: number): void {
    if (deviceInfo.deviceType !== '2in1' || this.isMainWindowId(id)) {
      return;
    }
    try {
      const win = this.getWindow(id);
      if (!win) {
        return;
      }
      // 全屏/最大化窗口不参与"默认居中"：这类窗口的 top 由系统决定，任何移动都非法。
      const status = win.getWindowStatus();
      if (status === window.WindowStatusType.FULL_SCREEN ||
        status === window.WindowStatusType.MAXIMIZE) {
        return;
      }
      const rect = win.getWindowProperties().windowRect;
      const newTop: number = this.adjustWindowTop(rect.top, rect.height);
      if (newTop === rect.top) {
        return;
      }
      LogUtil.info(TAG, 'center-up(show): id=' + id + ' ' + rect.top + ' -> ' + newTop);
      win.moveWindowToAsync(rect.left, newTop).catch((err: BusinessError) => {
        LogUtil.warn(TAG, 'center-up(show) move failed: ' + JSON.stringify(err));
      });
    } catch (err) {
      LogUtil.warn(TAG, 'center-up(show) failed: ' + JSON.stringify(err));
    }
  }

  @LogMethod
  hideWindow(id: number) {
    // fix(flash-v1): 主动隐藏后必须清掉合并表，否则紧接着的 show 会被 800ms 去重误拦，
    // 导致窗口"藏起来就再也出不来"。
    this.lastShowAt.delete(id);
    let context = this.abilityManager.getProxy(id)?.getWindowContext() as common.UIAbilityContext;
    context?.hideAbility().then(() => {
      LogUtil.info(TAG, `hideAbility success`);
    }).catch((err: BusinessError) => {
      LogUtil.error(TAG, `hideAbility fail, err: ${JSON.stringify(err)}`);
    });
  }

  @LogMethod
  activateWindow(id: number) {
    this.showWindow(id);
  }

  @LogMethod
  setFullScreen(fullScreen: boolean, id: number) {
    if (fullScreen) {
      // fix(boot-smooth v1): 全屏同 maximize，属于"启动期结束"信号，同步解锁几何锁。
      this.bootGeoLocked = false;
      let windowClass = this.getWindow(id);
      if (!windowClass) {
        LogUtil.error(TAG, 'Failed to obtain the main window.');
        return;
      }

      if (this.deviceInfoAdapter.isNormalWindowMode()) {
        this.abilityManager.getProxy(id)?.updateAvoidAreaStatus(true);
      }

      windowClass.maximize(window.MaximizePresentation.ENTER_IMMERSIVE)
      .catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to maximize the window. Cause:' + JSON.stringify(err));
      });
    } else {
      this.unMaximize(id);
    }
  }

  @LogMethod
  setSimpleFullScreen(fullScreen: boolean, id: number) {
    if (fullScreen) {
      // fix(boot-smooth v1): 同 setFullScreen，解锁启动期几何锁。
      this.bootGeoLocked = false;
      let windowClass = this.getWindow(id);
      if (!windowClass) {
        LogUtil.error(TAG, 'Failed to obtain the main window.');
        return;
      }

      windowClass.maximize(window.MaximizePresentation.ENTER_IMMERSIVE_DISABLE_TITLE_AND_DOCK_HOVER)
        .then(() => {
          LogUtil.info(TAG, 'Succeeded in maximizing the window.');
        }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to maximize the window. Cause:' + JSON.stringify(err));
      });
    } else {
      this.unMaximize(id);
    }
  }

  @LogMethod
  restore(id: number) {
    let windowClass = this.getWindow(id);
    if (!windowClass) {
      LogUtil.error(TAG, 'Failed to obtain the main window.');
      return;
    }

    windowClass.restore().then(() => {
      console.info('Succeeded in restoring the window.');
    }).catch((err: BusinessError) => {
      console.error(`Failed to restore the window. Cause code: ${err.code}, 
      message: ${err.message}`);
    })
  }

  @LogMethod
  setBounds(id: number,
            hasFrame: boolean,
            bounds: WindowBound) {
    let windowClass = this.getWindow(id);
    if (!windowClass) {
      LogUtil.error(TAG, 'Failed to obtain the main window.');
      return;
    }
    // fix(fs-exit v1): 闭包里不能再依赖联合类型收窄，先固化成非可空引用。
    const wc: window.Window = windowClass;

    // fix(boot-smooth v1): 启动期忽略主窗的尺寸/位置变更——让"小窗"和"中窗"是同一个
    // 矩形，中间不再出现一次没有过渡动画的跳变（详见字段处的注释）。
    if (this.bootGeoLockedFor(id)) {
      // 兜底：若系统给的初始矩形本身异常（0 尺寸/未就绪），不能锁——否则窗口会一直
      // 停在不可见状态，宁可让 Electron 的 bounds 生效。
      let curOk: boolean = false;
      try {
        const cur = windowClass.getWindowProperties();
        curOk = cur.windowRect.width > 0 && cur.windowRect.height > 0;
      } catch (eCur) {
        LogUtil.warn(TAG, 'boot-geo: read window props failed: ' + JSON.stringify(eCur));
      }
      if (curOk) {
        if (!this.bootGeoLogOnce) {
          this.bootGeoLogOnce = true;
          LogUtil.info(TAG, 'boot-geo: setBounds skipped during boot, keep initial rect: ' +
            JSON.stringify(bounds));
        }
        return;
      }
      this.bootGeoLocked = false;
      LogUtil.warn(TAG, 'boot-geo: initial rect invalid, lock released');
    }

    const windowProp = windowClass?.getWindowProperties();

    // xComponent bounds need to add a border
    // fix(mini-v1): 无边框窗口（播放窗等）不补边——否则 600×360 的小窗会被撑成 1150×698
    const useFrame: boolean = hasFrame && !this.isFramelessWindow(id);
    let leftBorder: number = useFrame ? windowProp?.drawableRect.left || 0 : 0;
    let topBorder: number = useFrame ? windowProp?.drawableRect.top || 0 : 0;
    // fix(player-center v3): 落点补偿必须做在 setBounds 上。
    // 播放窗是"隐藏创建"的：createWindow 里的 StartOptions（本次实测 324）会被客户端
    // 随后的 setBounds 覆盖回它自己按整屏算的居中位置（want=324 / 实际仍是 400）。
    // 顺便把几何全部落到局部变量，不再依赖桥接对象的就地修改语义。
    let left: number = bounds.left - leftBorder;
    let top: number = bounds.top - topBorder;
    let width: number = bounds.width + leftBorder + leftBorder;
    let height: number = bounds.height + topBorder + leftBorder;
    if (!this.isMainWindowId(id)) {
      const winName: string | undefined = this.windowNameOf(id);
      if (winName !== undefined && this.shouldForceDefaultCenter(winName, width, height)) {
        // fix(live-center v1): 刚开窗的默认落点 → 强制按可用区居中（同播放页公式）。
        // 直播窗/播放窗的默认位置由客户端 cC 算成"整屏居中"（偏低约半个任务栏），
        // 而且它会用 WinStateKeeper 里的历史位置覆盖 StartOptions，所以这里校正。
        // fix(live-center v3/v3.1): 4px 死区 + 每窗最多 4 次（详见字段注释）。
        const forcedTop: number = this.defaultCenteredTop(height);
        const fixes: number = this.liveCenterFixes.get(winName) ?? 0;
        if (Math.abs(forcedTop - top) < AppWindowAdapter.LIVE_CENTER_DEAD_BAND) {
          // 已在目标位置附近（<4px）：不值得再发一次 move（客户端连发时常见）
        } else if (fixes >= AppWindowAdapter.LIVE_CENTER_MAX_FIX) {
          // 已经校正过 4 次还被拉回：说明客户端在跟我们对拉，停手并留痕
          LogUtil.warn(TAG, 'live-center-skip: ' + winName + ' fixed ' + fixes +
            'x already, keep ' + top + ' (target ' + forcedTop + ')');
        } else {
          this.liveCenterFixes.set(winName, fixes + 1);
          LogUtil.info(TAG, 'live-center: ' + winName + ' ' + top + ' -> ' + forcedTop +
            ' #' + (fixes + 1) + ' (winH=' + height + ', availH=' + this.availHeight + ')');
          top = forcedTop;
        }
      } else {
        const liftedTop: number = this.adjustWindowTop(top, height);
        if (liftedTop !== top) {
          LogUtil.info(TAG, 'center-up(setBounds): id=' + id + ' ' + top + ' -> ' + liftedTop);
          top = liftedTop;
        }
      }
    }
     let curStatus: window.WindowStatusType | undefined = undefined;
     try {
      curStatus = windowClass.getWindowStatus();
     } catch (eStatusRead) {
      LogUtil.warn(TAG, 'setBounds: read window status failed: ' + JSON.stringify(eStatusRead));
     }
     if (curStatus === window.WindowStatusType.MAXIMIZE || curStatus === window.WindowStatusType.FULL_SCREEN) {
      // fix(fs-exit v1, 2026-11-28): 全屏/最大化状态下收到"明显更小"的矩形 → 判定上层要还原窗口。
      // 原实现整段跳过（move/resize 在全屏态会被系统拒），结果"网页已退出全屏、窗口不缩"。
      // 判据：请求宽或高 ≤ 当前窗口的 85%（也排除 0 尺寸的无效请求），且 1.2s 内只做一次。
      const curW: number = windowProp?.windowRect.width ?? 0;
      const curH: number = windowProp?.windowRect.height ?? 0;
      const isShrink: boolean = curW > 0 && curH > 0 &&
        width > 0 && height > 0 &&
        (width <= curW * AppWindowAdapter.FS_EXIT_SHRINK_RATIO ||
         height <= curH * AppWindowAdapter.FS_EXIT_SHRINK_RATIO);
      if (isShrink && this.fsExitOnce(id)) {
        LogUtil.info(TAG, 'fs-exit-by-bounds: id=' + id + ' status=' + curStatus +
          ' req=' + width + 'x' + height + ' cur=' + curW + 'x' + curH + ' → recover + 落地矩形');
        this.unMaximize(id);
        setTimeout(() => {
          let st2: window.WindowStatusType | undefined = undefined;
          try {
            st2 = windowClass?.getWindowStatus();
          } catch (eSt2) {
          }
          if (st2 === window.WindowStatusType.MAXIMIZE || st2 === window.WindowStatusType.FULL_SCREEN) {
            LogUtil.warn(TAG, 'fs-exit-by-bounds: still=' + st2 + ' after recover, retry once');
            this.unMaximize(id);
            setTimeout(() => {
              this.pushWindowBounds(wc, left, top, width, height);
            }, AppWindowAdapter.FS_EXIT_VERIFY_DELAY_MS);
            return;
          }
          this.pushWindowBounds(wc, left, top, width, height);
        }, AppWindowAdapter.FS_EXIT_VERIFY_DELAY_MS);
        return;
      }
      LogUtil.info(TAG, 'setBounds skipped (status=' + curStatus + ', shrink=' + isShrink +
        '), id=' + id + ' req=' + width + 'x' + height + ' cur=' + curW + 'x' + curH);
      return;
     }
     this.pushWindowBounds(wc, left, top, width, height);
  }

  @LogMethod
  setEnabled(enable: boolean, id: number) {
    let windowClass = this.getWindow(id);
    if (!windowClass) {
      LogUtil.error(TAG, 'Failed to obtain the main window.');
      return;
    }
    windowClass.setWindowTouchable(enable)
      .catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to set the window to be touchable. Cause:' + JSON.stringify(err));
      });
  }

  @LogMethod
  setWindowLimits(minWidth: number,
                  minHeight: number,
                  maxWidth: number,
                  maxHeight: number,
                  id: number) {
    let windowClass = this.getWindow(id);
    if (!windowClass) {
      LogUtil.error(TAG, 'Failed to obtain the main window.');
      return;
    }

    const windowProp = windowClass.getWindowProperties();
    let xComBorder: number = windowProp?.drawableRect.left || 0;
    let xComTop: number = windowProp?.drawableRect.top || 0;

    try {
      let windowLimits: window.WindowLimits = {
        minWidth: minWidth === 0 ? minWidth : minWidth + xComBorder + xComBorder,
        minHeight: minHeight === 0 ? minHeight : minHeight + xComTop + xComBorder,
        maxWidth: maxWidth === 0 ? maxWidth : maxWidth + xComBorder + xComBorder,
        maxHeight: maxHeight === 0 ? maxHeight : maxHeight + xComTop + xComBorder,
      };

      windowClass.setWindowLimits(windowLimits)
        .catch((err: BusinessError) => {
          LogUtil.error(TAG, 'Failed to change the window limits. Cause: ' + JSON.stringify(err));
        });
    } catch (exception) {
      LogUtil.error(TAG, 'change the window limits exception. Cause:' + JSON.stringify(exception));
    }
  }

  @LogMethod
  maximize(id: number) {
    // fix(boot-smooth v1): 客户端开始最大化 = 启动期几何锁的任务完成，立即解锁，
    // 之后（用户拖拽/还原窗口）的 setBounds 恢复正常生效。
    this.bootGeoLocked = false;
    let windowClass = this.getWindow(id);
    if (!windowClass) {
      LogUtil.error(TAG, 'Failed to obtain the main window.');
      return;
    }

    if (windowClass.getWindowStatus() === window.WindowStatusType.MAXIMIZE) {
      return;
    }

    try {
      windowClass.maximize(window.MaximizePresentation.EXIT_IMMERSIVE).then(() => {
        LogUtil.info(TAG, 'Succeeded in maximizing the window.');
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to maximize the window. Cause:' + JSON.stringify(err));
      });

      if (!this.deviceInfoAdapter.isPcMode()) {
        this.abilityManager.getProxy(id)?.updateAvoidAreaStatus(false);
      }
    } catch (exception) {
      LogUtil.error(TAG, 'maximize the window exception. Cause:' + JSON.stringify(exception));
    }
  }

  @LogMethod
  unMaximize(id: number) {
    // fix(fs-exit v3, 2026-12-05): 入口无条件留痕。
    // 12-05 23:47 现场：主进程 23:47:18.054 已执行 window/setFullScreen(false)（app.js 侧有日志），
    //   但 ArkTS 侧**一条 fs-exit 相关日志都没有**，而系统 23:47:20.316 确实转成了 FLOATING(4)、
    //   窗口回到 2068x1259 —— 说明还原动作发生了，但**不经由本函数**（或本函数提前 return）。
    //   原有 4 条日志（Succeeded/Failed/exception/checkFsExit）覆盖不到"进了函数但没走到 recover"
    //   与"根本没进函数"这两种情形。这里加一行入口日志 + getWindow 失败原因的明确标记，
    //   下一次现场就能一眼分辨是哪种。
    LogUtil.info(TAG, 'fs-exit-enter: id=' + id);
    let windowClass = this.getWindow(id);
    if (!windowClass) {
      LogUtil.error(TAG, 'Failed to obtain the main window. [fs-exit-enter: getWindow returned null, id=' +
        id + ']');
      return;
    }

    // fix(fs-exit v1, 2026-11-28): 见字段处注释。原实现只调 recover() 就结束，
    // 系统拒绝（1300001/1300002）或恢复后又被拉回全屏时没有任何兜底与痕迹。
    let before: window.WindowStatusType | undefined = undefined;
    try {
      before = windowClass.getWindowStatus();
    } catch (eB) {
      LogUtil.warn(TAG, 'fs-exit: read status failed: ' + JSON.stringify(eB));
    }
    try {
      windowClass.recover().then(() => {
        LogUtil.info(TAG, 'Succeeded in setting the system bar to be invisible.');
        this.checkFsExit(windowClass, id, before, 1);
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to recover the window. Cause: ' + JSON.stringify(err));
        this.checkFsExit(windowClass, id, before, 1);
      });
    } catch (exception) {
      LogUtil.error(TAG, 'recover the window exception. Cause:' + JSON.stringify(exception));
    }
  }

  // fix(fs-exit v1): recover 之后复核窗口状态。仍停在全屏/最大化说明还原没生效
  // （系统拒绝、或被客户端 WinStateKeeper 又拉回），再补一次 recover 并留痕。
  private checkFsExit(windowClass: window.Window | undefined,
                      id: number,
                      before: window.WindowStatusType | undefined,
                      round: number): void {
    setTimeout(() => {
      let st: window.WindowStatusType | undefined = undefined;
      try {
        st = windowClass?.getWindowStatus();
      } catch (eC) {
        LogUtil.warn(TAG, 'fs-exit-check: read status failed: ' + JSON.stringify(eC));
        return;
      }
      const stuck: boolean = st === window.WindowStatusType.FULL_SCREEN ||
        st === window.WindowStatusType.MAXIMIZE;
      if (!stuck) {
        LogUtil.info(TAG, 'fs-exit-ok: id=' + id + ' before=' + before + ' after=' + st + ' round=' + round);
        return;
      }
      if (round >= AppWindowAdapter.FS_EXIT_MAX_ROUNDS) {
        LogUtil.error(TAG, 'fs-exit-stuck: id=' + id + ' before=' + before + ' after=' + st +
          ' (recover ' + AppWindowAdapter.FS_EXIT_MAX_ROUNDS + ' 轮后仍全屏/最大化，需现场日志)');
        return;
      }
      LogUtil.warn(TAG, 'fs-exit-retry: id=' + id + ' still=' + st + ' round=' + round);
      try {
        windowClass?.recover().catch((err: BusinessError) => {
          LogUtil.error(TAG, 'fs-exit-retry failed: ' + JSON.stringify(err));
        });
      } catch (eR) {
        LogUtil.error(TAG, 'fs-exit-retry exception: ' + JSON.stringify(eR));
      }
      this.checkFsExit(windowClass, id, before, round + 1);
    }, AppWindowAdapter.FS_EXIT_VERIFY_DELAY_MS);
  }

  // fix(fs-exit v1): 把"退出全屏"当成一次可以重复下发的自愈动作做去抖，
  // 避免客户端连发 setBounds 时把 recover 打成风暴（1300001 刷屏）。
  private fsExitOnce(id: number): boolean {
    const now: number = Date.now();
    const last: number = this.fsExitAt.get(id) ?? 0;
    if (now - last < AppWindowAdapter.FS_EXIT_DEBOUNCE_MS) {
      return false;
    }
    this.fsExitAt.set(id, now);
    return true;
  }

  // fix(fs-exit v1): 真正下发 move+resize（原 setBounds 尾部的内联逻辑，抽出来给"还原后落地"复用）。
  private pushWindowBounds(windowClass: window.Window, left: number, top: number,
                           width: number, height: number): void {
    try {
      windowClass.moveWindowToAsync(left, top)
        .then(() => {
          windowClass?.resizeAsync(width, height)
            .catch((err: BusinessError) => {
              LogUtil.error(TAG,
                'Failed to change the window size. Cause:' + JSON.stringify(err) + ' window status:' +
                windowClass?.getWindowStatus());
            });
        }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to move the window. Cause:' + JSON.stringify(err) + ' window status:' +
        windowClass?.getWindowStatus());
      });
    } catch (exception) {
      LogUtil.error(TAG, 'move the window exception. Cause:' + JSON.stringify(exception));
    }
  }

  @LogMethod
  minimize(id: number) {
    let windowClass = this.getWindow(id);
    if (!windowClass) {
      LogUtil.error(TAG, 'Failed to obtain the main window.');
      return;
    }
    windowClass.minimize()
      .catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to minimize the window. Cause: ' + JSON.stringify(err));
      });
  }

  @LogMethod
  setTitle(id: number, title: string) {
    let proxy = this.abilityManager.getProxy(id);
    proxy?.setWindowTitle(title);
  }

  @LogMethod
  setAspectRatio(id: number, aspectRatio: number) {
    let windowClass = this.getWindow(id);
    // fix(aspect-fullscreen): 全屏/最大化时**不要**调 setAspectRatio。
    // 2026-11-06 实测（日志 This PC-1793936906）：播放窗全屏打开（11:48:07.36 FULL_SCREEN）后，
    // 客户端调 window/setPlayerVideoSize（07.97）→ 走到这里 → **4 秒后窗口自己从 FULL_SCREEN
    // 掉成 FLOATING(4)，尺寸 2121×1312**（11:48:11.16/.20）。
    // 原因：全屏窗口的宽高比由屏幕决定，"全屏 + 自定义比例"这个组合系统不接受，
    // 只能把窗口还原成浮动来满足比例 —— 这就是主人反馈的「全屏播放窗莫名其妙变小窗」。
    // 全屏时视频本来靠黑边适配，窗口比例没有意义，直接跳过即可。
    // 查不到状态（抛异常）时按原逻辑走，不做额外风险。
    try {
      const st: window.WindowStatusType | undefined = windowClass?.getWindowStatus();
      if (st === window.WindowStatusType.FULL_SCREEN || st === window.WindowStatusType.MAXIMIZE) {
        LogUtil.info(TAG, 'setAspectRatio skipped (status=' + st + ', ratio=' + aspectRatio + ')');
        return;
      }
    } catch (eStatus) {
      LogUtil.warn(TAG, 'getWindowStatus failed, fallback: ' + JSON.stringify(eStatus));
    }
    try {
      let promise = aspectRatio > 0 ? windowClass?.setAspectRatio(aspectRatio) : windowClass?.resetAspectRatio();
      promise?.then(() => {
        LogUtil.info(TAG, 'Succeeded in setting aspect ratio of window.');
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to set the aspect ratio of window. Cause:' + JSON.stringify(err));
      });
    } catch (exception) {
      LogUtil.error(TAG, 'Failed to set the aspect ratio of window. Cause: ' + JSON.stringify(exception));
    }
  }

  @LogMethod
  setUseNativeFrame(id: number, useNativeFrame: boolean) {
    let windowClass = this.getWindow(id);
    try {
      windowClass?.setWindowDecorVisible(useNativeFrame);
      if (!this.deviceInfoAdapter.isNormalWindowMode()) {
        windowClass?.setWindowTitleMoveEnabled(useNativeFrame);
      } else {
        LogUtil.info(TAG, 'tablet free multi-window model is disabled');
      }
    } catch (exception) {
      LogUtil.error(TAG, `Failed to set the visibility of window decor. Cause code: ${exception.code}, message: ${exception.message}`);
    }
  }

  @LogMethod
  setBackgroundColor(id: number, argbColor: number) {
    let windowClass = this.getWindow(id);
    let data = WindowStyle.getStyleData(id);
    if (data !== undefined) {
      data.backgroundColor = `${WindowStyle.decimalColorToHex(argbColor)}`;
      WindowStyle.getUpdateStyleFunc(id)?.(data);
      windowClass?.setWindowBackgroundColor(`#${WindowStyle.decimalColorToHex(argbColor)}`);
      WindowStyle.updateStyleData(id, data);
    }
  }

  @LogMethod
  setOpacity(id: number, opacity: number) {
    let windowClass = this.getWindow(id);
    let data = WindowStyle.getStyleData(id);
    if (data !== undefined) {
      data.opacity = opacity;
      WindowStyle.getUpdateStyleFunc(id)?.(data);
      let lastColor = data.backgroundColor;
      windowClass?.setWindowBackgroundColor(`#${WindowStyle.decimalOpacityToHex(opacity)}${lastColor.slice(2)}`);
      WindowStyle.updateStyleData(id, data);
    }
  }

  @LogMethod
  setContentProtection(id: number, enable: boolean) {
    let windowClass = this.getWindow(id);
    try {
      windowClass?.setWindowPrivacyMode(enable, (err: BusinessError) => {
        const errCode: number = err.code;
        if (errCode) {
          LogUtil.error(TAG, `Failed to set the window to privacy mode. Cause code: ${err.code}, message: ${err.message}`);
          return;
        }
        LogUtil.info(TAG, 'Succeeded in setting the window to privacy mode.');
      });
    } catch (exception) {
      LogUtil.error(TAG, `Failed to set the window to privacy mode. Cause code: ${exception.code}, message: ${exception.message}`);
    }
  }

  @LogMethod
  setMovable(id: number, movable: boolean) {
    let windowClass = this.getWindow(id);
    try {
      windowClass?.setWindowTitleMoveEnabled(movable);
    } catch (exception) {
      LogUtil.error(TAG, `Failed to set the window Movable. Cause code: ${exception.code}, message: ${exception.message}`);
    }
  }

  @LogMethod
  setResizable(id: number, resizable: boolean) {
    let windowClass = this.getWindow(id);
    try {
      windowClass?.setResizeByDragEnabled(resizable).then(() => {}).catch((err: BusinessError) => {
        LogUtil.error(TAG, `Failed to set the window resizable. Cause ${JSON.stringify(err)}`);
      });
    } catch (exception) {
      LogUtil.error(TAG, `Failed to set the window resizable. Cause code: ${exception.code}, message: ${exception.message}`);
    }
  }

  @LogMethod
  startWindowMoving(id: number) {
    let window = this.getWindow(id);
    window?.startMoving().then(() => {
    }).catch((err: BusinessError) => {
      LogUtil.error(TAG, `startWindowMoving fail, error info: ${JSON.stringify(err)}`);
    });
  }

  @LogMethod
  startWindowMovingWithOffset(id: number, offsetX: number, offsetY: number) {
    let window = this.getWindow(id);
    if (deviceInfo.sdkApiVersion >= 15) {
      window?.startMoving(offsetX, offsetY).then(() => {
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, `startWindowMovingWithOffset fail, error info: ${JSON.stringify(err)}`);
      });
    } else {
      LogUtil.error(TAG, 'startWindowMovingWithOffset fail, sdkApiVersion is less than 15');
    }
  }

  @LogMethod
  getWindowsByCoordinate(coordinate: PointCoordinate,
                         callback: (windowIds: Array<string>) => void) {
    let windowIds = new Array<string>();
    try {
      let displayId: number = display.getDefaultDisplaySync().id;
      window.getWindowsByCoordinate(displayId, this.queryWindowNum,
                                    coordinate.x, coordinate.y).then((windows) => {
        for (let win of windows) {
          let originWindowId: number = win.getWindowProperties().id
          let windowId = this.abilityManager.getWindowIdByOriginWindow(originWindowId);
          if (windowId) {
            windowIds.push(windowId);
          }
        }
        callback(windowIds);
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'window.getWindowsByCoordinate fail, code:' + JSON.stringify(err.code) +
          ',message:' + JSON.stringify(err.message));
        callback(windowIds);
      });
    } catch (err) {
      LogUtil.error(TAG, 'getWindowsByCoordinate fail, error:' + JSON.stringify(err));
      callback(windowIds);
    }
	}

  @LogMethod
  setWindowModal(modal: boolean, id: number) {
    if (this.deviceInfoAdapter.isNormalWindowMode()) {
      LogUtil.info(TAG, 'tablet free multi-window model is disabled');
      return;
    }
    let windowStage = this.abilityManager.getProxy(id)?.getWindowStage();
    // fix(pad-crash-3): setWindowModal 声明会抛 801（平板/普通窗口模式不支持），
    // 且是异步接口——同步抛与 Promise reject 两条路都必须兜住，否则会走
    // 「未捕获 JS Error → 进程被杀」同一条死路。
    try {
      windowStage?.setWindowModal(modal).catch((err: BusinessError) => {
        LogUtil.warn(TAG, 'setWindowModal rejected: ' + JSON.stringify(err));
      });
    } catch (exception) {
      LogUtil.warn(TAG, `setWindowModal failed. Cause code: ${exception.code}, message: ${exception.message}`);
    }
  }

  @LogMethod
  getWindowStatus(id: number): window.WindowStatusType {
    let windowClass = this.getWindow(id);
    let type = windowClass?.getWindowStatus();
    if (type !== undefined) {
      return type;
    }
    return window.WindowStatusType.UNDEFINED;
  }

  @LogMethod
  getOriginWindowIds(windowIds: Array<number>): Array<number> {
    let originWindowIds = new Array<number>();
    try {
      for (let i = 0; i < windowIds.length; i++) {
        let originWindowId = this.abilityManager.getProxy(windowIds[i])?.getOriginWindowId();
        // fix(n24): 原三元把合法的窗口 id 0 当 falsy 写成 -1(实际 id 从 1 起,防御性修正)。
        originWindowIds.push(originWindowId !== undefined ? originWindowId : -1);
      }
    } catch (err) {
      let message = (err as BusinessError).message;
      LogUtil.error(TAG, `getOriginWindowIds failed.: ${message}`);
    }
    return originWindowIds;
  }

  @LogMethod
  shiftWindowEvent(sourceId: number, targetId: number,
    callback: (result: boolean) => void): void {
    if (deviceInfo.sdkApiVersion >= 15) {
      try {
        let sourceOriginWindowId = this.abilityManager.getProxy(sourceId)?.getOriginWindowId();
        let targetOriginWindowId = this.abilityManager.getProxy(targetId)?.getOriginWindowId();
        window.shiftAppWindowPointerEvent(sourceOriginWindowId, targetOriginWindowId).then(() => {
          LogUtil.info(TAG, 'shiftWindowEvent success.');
          callback(true);
        }).catch((err: BusinessError) => {
          LogUtil.error(TAG, 'Failed to shiftWindowEvent. Cause: ' + JSON.stringify(err));
          callback(false);
        })
      } catch (err) {
        let message = (err as BusinessError).message;
        LogUtil.error(TAG, `shiftWindowEvent failed.: ${message}`);
        callback(false);
      }
    } else {
      LogUtil.error(TAG, 'shiftWindowEvent fail, sdkApiVersion is less than 15');
      callback(false);
    }
  }

  @LogMethod
  showHuaweiQuickLogin(
      id: number,
      show: boolean,
      bounds: WindowBound,
      callback: (loginInfo: ILoginInfo) => void) {
    const loginFailInfo: ILoginInfo = {
      status: false,
      authCode: '',
      unionId: '',
      openId: '',
      idToken: '',
      anonymousPhone: ''
    };

    // fix(m7): 原逻辑 !show && loginWindow 时销毁并 return,但 show===false 且
    // loginWindow 为 null 时会继续往下走创建逻辑——要求隐藏登录窗时反而创建一个。
    if (!show) {
      if (this.loginWindow) {
        this.loginWindow.destroyWindow((err: BusinessError) => {
          let errCode: number = err.code;
          if (errCode) {
            // fix(m7b): destroy 失败时原代码不置 null,loginWindow 引用泄漏,
            // 之后所有 show 请求都会得到 callback(loginFailInfo)。
            LogUtil.error(TAG, 'Failed to destroy the window. Cause: ' + JSON.stringify(err));
            this.loginWindow = null;
            return;
          }
          LogUtil.info(TAG, 'Succeeded in destroying the window.');

          this.loginWindow = null;
        });
      }
      return;
    };

    if (this.loginWindow) {
      callback(loginFailInfo);
      return;
    }

    let activeContext = this.ctxAdapter.getActiveContext() as common.UIAbilityContext;
    if (!activeContext) {
      LogUtil.error(TAG, 'Failed to get active context');
      // fix(n13): 原直接 return,callback 永不触发,JS 侧扫码登录 Promise 永久挂起。
      callback(loginFailInfo);
      return;
    }
    let config: window.Configuration = {
      name: 'login',
      windowType: window.WindowType.TYPE_DIALOG,
      ctx: activeContext
    };
    window.createWindow(config, (err: BusinessError, data) => {
      if (err.code) {
        LogUtil.error(TAG, 'Failed to create window. Cause: ' + JSON.stringify(err));
        // fix(n13b): 原直接 return,窗口创建失败时 callback 永不触发挂起。
        callback(loginFailInfo);
        return;
      }
      let windowClass: window.Window = data;
      if (!this.loginWindow) {
        this.loginWindow = windowClass;
      }
      windowClass.moveWindowTo(bounds.left, bounds.top, (err: BusinessError) => {
        let errCode: number = err.code;
        if (errCode) {
          LogUtil.error(TAG, `Failed to move the window. Cause:${JSON.stringify(err)}`);
          return;
        }
        LogUtil.info(TAG, `succeeded in moving the window.`);
      });
      windowClass.resize(bounds.width, bounds.height, (err: BusinessError) => {
        let errCode: number = err.code;
        if (errCode) {
          LogUtil.error(TAG, `Failed to change the window size. Cause:${JSON.stringify(err)}`);
          return;
        }
        LogUtil.info(TAG, `succeeded in changing the window size.`);
      });
      windowClass.showWindow((err: BusinessError) => {
        const errCode: number = err.code;
        if (errCode) {
          LogUtil.error(TAG, `Failed to show the window. Cause: ${JSON.stringify(err)}`);
          return;
        }
        LogUtil.info(TAG, 'Succeeded in showing the window.');
      });
      const para: Record<string, ILogin> = {
        'login': {
          'loginCallbackFunc': callback
        }
      };
      let storage: LocalStorage = new LocalStorage(para);
      windowClass.loadContent("pages/Login", storage, (err, data) => {
        let errCode: number = err.code;
        if (errCode) {
          LogUtil.error(TAG, 'Failed to load the content. Cause:' + JSON.stringify(err));
          return;
        }
        windowClass.setWindowBackgroundColor('#00000000'); // argb
      });
    });
  }

  @LogMethod
  getWindowId(id: number): number {
    let windowClass = this.getWindow(id);
    let windowId = windowClass?.getWindowProperties().id;
    if (windowId === undefined) {
      LogUtil.error(TAG, 'getWindowId failed, return -1.');
      return -1;
    }
    return windowId;
  }

  // fix(so-migrate v7, 2026-12-10): 同层渲染 NodeContent 回传（见 nodeHandleManager 字段注释）。
  // 与上游 CPF v34.8.6 一致：找不到就 warn + 回调 undefined，不抛异常。
  bind(id: string, callback: (nodeContent: NodeContent | undefined) => void) {
    let nodeContent = this.nodeHandleManager.getNodeContent(id);
    if (!nodeContent) {
      LogUtil.warn(TAG, 'bind node handle with node content failed, not find node content for id' + id);
      callback(undefined);
      return;
    }
    LogUtil.info(TAG, 'bind node handle ok for id' + id);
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
};
