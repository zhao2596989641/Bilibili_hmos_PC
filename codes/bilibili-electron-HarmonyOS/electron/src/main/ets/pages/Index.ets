// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { WebWindow } from 'web_engine';
import { KeyCode } from '@kit.InputKit';
import CustomChildProcess from '../process/CustomChildProcess';
import LogUtil from 'web_engine/src/main/ets/utils/LogUtil';
import JsBindingUtils from 'web_engine/src/main/ets/utils/JsBindingUtils';
import { ContextType } from 'web_engine/src/main/ets/common/Constants';
import { uiObserver } from '@kit.ArkUI';
import ConfigurationConstant from '@ohos.app.ability.ConfigurationConstant';
import common from '@ohos.app.ability.common';
 
const TAG: string = 'Index';

// feat(ctrlw-v2): 移植层"窗口收到关闭请求"事件码，与 web_engine 的
// WebAbility.WINDOW_CLOSE 保持一致（标题栏关闭按钮走的就是这条通道）。
const WINDOW_CLOSE_EVENT: number = 1000;
 
interface IStyleData {
  backgroundColor: string,
  opacity: number
};

interface IUpdateStyle {
  registerUpdateStyleFunction: Function,
  removeUpdateStyleFunction: Function
};

CustomChildProcess.toString();
let storage = LocalStorage.getShared();
@Entry(storage)
@Component
struct Index {
  @LocalStorageLink('updateStyle') updateStyle: IUpdateStyle = {
    registerUpdateStyleFunction: (id: string, initStyle: IStyleData, func: (style: IStyleData) => void) => {},
    removeUpdateStyleFunction: (id: string) => {}
  };
  @LocalStorageLink('xcomponentId') xcomponentId: string = '';

  private initStyle: IStyleData = {
    backgroundColor: 'ffffffff',
    opacity: 1
  };

  @State private backgroundColor_: string = `#${this.initStyle.backgroundColor}`;
  @State private opacity_: number = this.initStyle.opacity;

  @LocalStorageProp('statusBarHeight') statusBarHeight: number = 0;
  @State density: number = 0;
  @StorageProp('appColorMode') @Watch('onAppColorModeChange') appColorMode: number = -1;
  // fix(splash-v6): 网页开屏就绪信号(MediaSessionAdapter 收到 preload 上报后写入 AppStorage)。
  @StorageProp('splashReady') @Watch('onSplashReady') splashReady: boolean = false;
  // fix(splash-v6): 开屏 logo 覆盖层——覆盖 Index(纯色) 与 XComponent 表面空白期,
  // 与系统 startWindow 同图同底色无缝衔接; 网页 splash 就绪后渐隐移除(或 8s 超时兜底)。
  @State private splashLayerVisible: boolean = true;
  @State private splashLayerOpacity: number = 1;
  // fix(win-show-early v3): 是否画 logo。二次窗口只保留"跟随系统颜色"的底色层（不画 logo）。
  @State private splashLogoVisible: boolean = true;
  // logo 层背景: 独立于 updateStyle(网页控制), 仅由系统主题驱动, 与 startWindow 零色差。
  @State private splashLayerBg: string = '#ff17181a';
  private splashFallbackTimer: number = -1;
  // perf(p3): 400ms 交接渐隐的句柄——原来直接 setTimeout 不保存，
  // 窗口在 400ms 内销毁时定时器仍会跑一次 hideSplashLayer（访问已销毁的 UI 状态）。
  // 现在保存句柄、重复触发不叠加、销毁时清理。
  private splashHandoffTimer: number = -1;
  // fix(win-show-early v3): 二次窗口"网页首帧就绪"轮询计时器
  private splashReadyPollTimer: number = -1;
  // feat(ctrlw-v2): 关窗状态——防重入 / 兜底计时器 / 窗口已销毁标志。
  private ctrlwPending: boolean = false;
  private ctrlwFallbackTimer: number = -1;
  private windowGone: boolean = false;

  aboutToAppear() {
    // registerUpdateStyleFunction
    this.updateStyle.registerUpdateStyleFunction(this.xcomponentId, this.initStyle, (style: IStyleData) => {
      this.backgroundColor_ = `#${style.backgroundColor}`;
      this.opacity_ = style.opacity;
    });

    uiObserver.on('densityUpdate', this.getUIContext(), (info: uiObserver.DensityInfo) => {
      this.density = info.density;
    });

    // fix(bug-b5): 开屏背景写死白色导致深色模式下 startWindow(黑)→Index(白)刺眼跳变。
    // 此处按系统深浅色初始化页面背景,并监听运行中的深浅色切换实时更新
    // (ApplicationContext.on('environment');uiObserver 无 colorModeChange 事件);
    // 运行中窗口背景仍由网页经 updateStyle 链接管(B 站前端自行设置)。
    this.applyColorModeBackground();

    // fix(splash-v6): 8s 兜底——即使"网页就绪"信号缺失也移除 logo 层, 避免卡死。
    this.splashFallbackTimer = setTimeout(() => {
      this.hideSplashLayer();
    }, 8000);

    // fix(splash-v7): 二次开的窗口（直播窗/弹窗等）创建时 AppStorage 里 splashReady 早已置位，
    // 而 @StorageProp+@Watch 只在"值变化"时回调、**不为初始值触发**——logo 层只能等 8s 兜底，
    // 实测表现为"直播窗先有声、画面停在 B 站 logo 八秒左右才进入"(2026-11-03 主人报告)。
    // fix(win-show-early v3): 二次窗口**不画 logo**（主人明确不要），但**保留底色层**——
    //   XComponent 的网页表面在首帧之前是白的，撤掉整层就会白闪(2026-11-04 实测)。
    //   底色跟随系统深浅色(splashLayerBg)，等主进程"网页 ready-to-show"信号再把整层渐隐。
    if (AppStorage.get<boolean>('splashReady') === true) {
      this.splashLogoVisible = false;
      this.watchSecondaryPageReady();
    }
  }

  // fix(win-show-early v3): 二次窗口的首帧就绪信号。
  // 客户端只在网页 ready-to-show 时才调 BrowserWindow.show()，而 AppWindowAdapter.showWindow()
  // 会在入口把 `pageReady_<窗口名>` 写入 AppStorage（窗口已被我们提前显示，这次调用只做标记）。
  // 这里轮询它，拿到即撤掉底色层：既是"精确交接"，又不会因为网络慢而提前露出白底。
  // 30 次 ×100ms = 3s 上限，超时兜底撤层；另有 8s 兜底计时器。
  private watchSecondaryPageReady(): void {
    const key: string = 'pageReady_' + (this.xcomponentId ? String(this.xcomponentId) : '');
    let ready: boolean = false;
    try {
      ready = AppStorage.get<boolean>(key) === true;
    } catch (e0) {}
    if (ready) {
      this.hideSplashLayer();
      return;
    }
    let tries: number = 0;
    this.splashReadyPollTimer = setInterval(() => {
      tries++;
      let ok: boolean = false;
      try {
        ok = AppStorage.get<boolean>(key) === true;
      } catch (e1) {}
      if (ok || tries >= 30) {
        if (this.splashReadyPollTimer !== -1) {
          clearInterval(this.splashReadyPollTimer);
          this.splashReadyPollTimer = -1;
        }
        this.hideSplashLayer();
      }
    }, 100);
  }

  // fix(bug-b5): 深浅色切换由 WebAbility.onConfigurationUpdate 写入 AppStorage,
  // 此处 @StorageProp+@Watch 接收并更新页面背景(避免 component 层自行订阅系统事件)。
  onAppColorModeChange(): void {
    this.applyColorModeBackground();
  }

  private applyColorModeBackground(): void {
    try {
      // 优先级: 系统实时配置(启动即正确) > AppStorage 广播(运行时切换)
      let colorMode: number = this.appColorMode;
      if (colorMode === -1) {
        const uiabilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        const sysMode = uiabilityContext.config?.colorMode;
        if (sysMode !== undefined) {
          colorMode = sysMode as number;
        }
      }
      const isDark = colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      // 与 dark 资源目录的 start_window_background(#17181a)严格一致,startWindow→Index 零色差
      this.backgroundColor_ = isDark ? '#ff17181a' : '#ffffffff';
      // fix(splash-v6): logo 覆盖层背景与 startWindow 严格同色(不受 updateStyle 影响)
      this.splashLayerBg = isDark ? '#ff17181a' : '#ffffffff';
      // fix(splash-v3): 诊断日志——观测主题判定实际取值(排查"resize 后白屏"来源)
      LogUtil.info(TAG, 'applyColorModeBackground: colorMode=' + colorMode + ', isDark=' + isDark);
    } catch (err) {
      this.backgroundColor_ = '#ffffffff';
      LogUtil.error(TAG, 'applyColorModeBackground failed: ' + JSON.stringify(err));
    }
  }

  // fix(splash-v6): 收到"网页开屏就绪"信号后, 延迟 400ms(让网页 splash 完成首绘)再渐隐 logo 层,
  // 形成"startWindow → Index logo → 网页 splash"的连续 logo 交接。
  onSplashReady(): void {
    if (!this.splashReady) {
      return;
    }
    // perf(p3): 句柄化 + 去重——@Watch 可能多次触发，原来每次都新开一个 400ms 定时器，
    // 后到的几个纯属重复渐隐（且窗口销毁后仍会回调）。
    if (this.splashHandoffTimer !== -1) {
      return;
    }
    // fix(splash-v8, 2026-11-06): 交接延迟 400 → 150ms。
    //   原来留 400ms 是怕网页 splash 没首绘完就撤层会白闪；实测首帧信号来自 preload 的
    //   "网页 splash 已就绪"上报，150ms 足够一次合成，主人反馈开屏仍偏长，这里收紧。
    this.splashHandoffTimer = setTimeout(() => {
      this.splashHandoffTimer = -1;
      this.hideSplashLayer();
    }, 150);
  }

  private hideSplashLayer(): void {
    if (!this.splashLayerVisible) {
      return;
    }
    try {
      animateTo({
        duration: 300,
        curve: Curve.EaseOut,
        onFinish: () => {
          this.splashLayerVisible = false;
        }
      }, () => {
        this.splashLayerOpacity = 0;
      });
    } catch (e) {
      this.splashLayerVisible = false;
    }
  }

  aboutToDisappear() {
    // feat(ctrlw-v2): 窗口已销毁 → 关窗兜底计时器立即作废（避免对已销毁 Ability 再次终止）
    this.windowGone = true;
    if (this.ctrlwFallbackTimer !== -1) {
      clearTimeout(this.ctrlwFallbackTimer);
      this.ctrlwFallbackTimer = -1;
    }

    // removeUpdateStyleFunction
    this.updateStyle.removeUpdateStyleFunction(this.xcomponentId);

    uiObserver.off('densityUpdate', this.getUIContext());

    // fix(splash-v6): 清理兜底计时器
    if (this.splashFallbackTimer !== -1) {
      clearTimeout(this.splashFallbackTimer);
      this.splashFallbackTimer = -1;
    }
    // perf(p3): 清理 400ms 交接渐隐计时器
    if (this.splashHandoffTimer !== -1) {
      clearTimeout(this.splashHandoffTimer);
      this.splashHandoffTimer = -1;
    }
    // fix(win-show-early v3): 清理"二次窗口首帧就绪"轮询计时器
    if (this.splashReadyPollTimer !== -1) {
      clearInterval(this.splashReadyPollTimer);
      this.splashReadyPollTimer = -1;
    }
  }

  // feat(ctrlw): 是否为"非主窗"（播放窗等独立窗口）。主窗 xcomponentId 固定为 browser1。
  private isSecondaryWindow(): boolean {
    const id: string = this.xcomponentId ? String(this.xcomponentId) : '';
    return id.length > 0 && id !== 'browser1';
  }

  // feat(ctrlw): 判断 Ctrl（PC 习惯）是否按住；getModifierKeyState 在个别输入设备上可能不可用，
  // 用 metaKey 兜底（其值 1 = 按下）。
  private hasCommandModifier(event: KeyEvent): boolean {
    let ctrl: boolean = false;
    try {
      if (event.getModifierKeyState !== undefined) {
        ctrl = event.getModifierKeyState(['Ctrl']);
      }
    } catch (eMod) {
      ctrl = false;
    }
    return ctrl || event.metaKey === 1;
  }

  // feat(ctrlw-v2): 关窗必须"请内核先关"，不能在 ArkTS 侧直接 terminateSelf()。
  // 事故复盘(2026-10-17 19:25)：直接 terminateSelf 后宿主 Ability 立刻消失，内核只来得及
  // 收到一次 window-close 通知，等 250×10ms 拿不到渲染侧回应(GetBrowserCloseResponse
  // timeout)，该窗口对象便残留在内核里成为"僵尸"——之后每次点视频都复用这个已死的
  // browser3(getProxy 122 次 not found)，播放窗再也显示不出来，只能重启应用。
  // 现改为与标题栏关闭按钮完全相同的链路：只向内核对发关闭请求，由内核走标准关闭流程
  // (close → renderer window.close() → ArkTS closeWindow → terminateSelf)，内核自己清理
  // 窗口对象，不会残留。3 秒兜底仅记日志并允许重按，绝不强制终止。
  private closeSelfWindow(): void {
    if (this.ctrlwPending) {
      return;
    }
    this.ctrlwPending = true;
    const id: string = this.xcomponentId ? String(this.xcomponentId) : '';
    try {
      JsBindingUtils.getNativeContext(ContextType.kMainProcess)
        .OnWindowEvent(id, WINDOW_CLOSE_EVENT);
      LogUtil.info(TAG, 'ctrlw: close requested via native id=' + id);
    } catch (eN) {
      LogUtil.error(TAG, 'ctrlw: request close failed: ' + JSON.stringify(eN));
    }
    this.ctrlwFallbackTimer = setTimeout(() => {
      this.ctrlwFallbackTimer = -1;
      if (this.windowGone) {
        return;
      }
      // 允许用户再按 Ctrl+W 重试（否则一次失败后按键永久失效）
      this.ctrlwPending = false;
      // 不强制 terminateSelf(): 直接终止会让内核来不及回收窗口对象，留下"僵尸窗口"
      // (2026-10-17 事故根因)；且会走 onPrepareToTerminateAsync → onWebDestroy() 全局退出。
      // 注: 实测内核关闭窗口后本页 aboutToDisappear 未必在 3s 内触发(2026-10-17 22:00 日志),
      // 故此处只做中性记录, 不代表关闭失败——用 info 级别避免误导排查。
      LogUtil.info(TAG, 'ctrlw: fallback timer elapsed (kernel close path, id=' + id + ')');
    }, 3000);
  }

  build() {
    Stack() {
      Row() {
        WebWindow()
      }.onKeyEvent((event?: KeyEvent) => {
        if (event) {
          if (event.type == KeyType.Down && event.keyCode == KeyCode.KEYCODE_ESCAPE) {
            event.stopPropagation();
          }
          // feat(ctrlw): 播放窗 Ctrl+W / Cmd+W → 关闭当前窗口（只关播放页，不退出整个应用）。
          // 架构：每个窗口 = 一个 EntryAbility 实例，因此 terminateSelf() 只销毁本窗口。
          // 主窗（browser1）不响应，避免误按把主界面关掉。
          // 顺带记一行日志：若日志里完全没有这条，说明按键被 Web 内核吞掉了（需要改走渲染层）。
          if (event.type == KeyType.Down && event.keyCode == KeyCode.KEYCODE_W) {
            const withCmd: boolean = this.hasCommandModifier(event);
            LogUtil.info(TAG, 'ctrlw: W down, cmd=' + withCmd + ', win=' + String(this.xcomponentId));
            if (withCmd && this.isSecondaryWindow()) {
              event.stopPropagation();
              this.closeSelfWindow();
            }
          }
        }
      })
      .backgroundColor(this.backgroundColor_)
      .opacity(this.opacity_)
      .width('100%')
      .height('100%')

      // fix(splash-v6): 开屏 logo 覆盖层——解决鸿蒙窗口先于网页可见导致的
      // "Index 纯色 + XComponent 表面空白(白)"无 logo 中间态(Windows 上窗口 show:false
      // 直到内容就绪, 故无此段; 见官方 mainWindow 创建逻辑)。同一张 $media:bilibili 图 +
      // 同底色 ScaleDown 呈现, 与 startWindow 渲染方式一致; 网页就绪或 8s 超时后渐隐。
      if (this.splashLayerVisible) {
        Column() {
          // fix(win-show-early v3): 二次窗口只留底色、不画 logo（splashLogoVisible=false）
          if (this.splashLogoVisible) {
            Image($r('app.media.bilibili'))
              .objectFit(ImageFit.ScaleDown)
              .width('100%')
              .height('100%')
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.splashLayerBg)
        .opacity(this.splashLayerOpacity)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .padding({
      top: this.getStatusBarHeight(),
    })
  }
  
  getStatusBarHeight(): number {
    LogUtil.info(TAG, 'Avoidance function, statusBarHeight:' + this.statusBarHeight + ',density:' + this.density);
    return this.getUIContext().px2vp(this.statusBarHeight);
  }
}
