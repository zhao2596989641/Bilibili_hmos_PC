// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import CheckEmptyUtils from '../utils/CheckEmptyUtils';
import Inject from '../common/InjectModule';
import LogUtil from '../utils/LogUtil';
import window from '@ohos.window';
import Want from '@ohos.app.ability.Want';
import { AbilityManager } from '../common/AbilityManager';
import { AppLifecycleAdapter } from '../adapter/AppLifecycleAdapter';
import { MediaSessionAdapter } from '../adapter/MediaSessionAdapter';
// feat(share): 碰一碰/隔空传送分享适配器
import { ContinuationShareAdapter } from '../adapter/ContinuationShareAdapter';
import { BrowserCloseResponse, CaptionButtonRect, WindowBound, WindowLimits, IWebAppInfo } from '../interface/CommonInterface';
import { BusinessError, deviceInfo, settings } from '@kit.BasicServicesKit';
import { ContextAdapter } from '../adapter/ContextAdapter';
import { CommandType, ConfigData, WebStatus } from '../common/Constants';
import { Configuration } from '@ohos.app.ability.Configuration';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { DeviceInfoAdapter } from '../adapter/DeviceInfoAdapter';
import { DisplayAdapter } from  '../adapter/DisplayAdapter';
import { NativeThemeAdapter } from '../adapter/NativeThemeAdapter';
import { PermissionManagerAdapter } from '../adapter/PermissionManagerAdapter';
import { WindowStyle, IStyleData, IUpdateStyle } from '../common/WindowStyle';
import { WebBaseAbility } from './WebBaseAbility';
import lazy { GlobalThisHelper } from '../utils/GlobalThisHelper';
import { promptAction } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { kvManager, KVStoreInterface } from '../utils/KVStore';
import { picker } from '@kit.CoreFileKit';


const TAG: string = 'WebAbility';

export class WebAbility extends WebBaseAbility {
  private static WINDOW_CLOSE: number = 1000;
  private static SLEEP_INTERVAL_MS = 10;
  private static MAXIMUM_NUM_OF_SLEEP_CYCLES = 250;
  // fix(close-scope v1.1): 取消系统终止后的超时兜底句柄（见 onPrepareToTerminateAsync）
  private closeScopeWatchdog: number = -1;
  // fix(close-scope v1.1): 兜底等待时长——足够 Electron 处理 window/willClose 并隐藏窗口
  private static CLOSE_SCOPE_WATCHDOG_MS: number = 5000;
  private abilityManager: AbilityManager | undefined = undefined;
  private displayAdapter : DisplayAdapter | undefined = undefined;
  private nativeThemeAdapter: NativeThemeAdapter | undefined = undefined;
  private contextAdapter: ContextAdapter | undefined = undefined;
  private appLifecycleAdapter: AppLifecycleAdapter | undefined = undefined;
  // perf(n26): windowSizeChange 节流状态(见 onWindowStageCreate 内的注册处)。
  // perf(n26-fix): pending 只存 size(不再存算好的 WindowBound)——见 emitWindowSize 的注释。
  private windowSizeThrottleTimer: number = -1;
  private windowSizeThrottlePending: window.Size | undefined = undefined;
  // fix(boot-min v1): 启动期主窗"异常最小化"守卫。
  // 现象（19:10 冷启动 08.896s）：播放窗（browser3）预创建抢焦点后，主窗收到
  // WINDOW_HIDDEN/MINIMIZE，紧接 App deactivated —— 屏幕上一瞬间什么都没了，
  // 随后又自己回来。开屏还没就绪（网页 splashReady 未置位）时出现的最小化一律按异常处理。
  private bootGuardUntil: number = 0;
  private bootGuardRestores: number = 0;
  private static BOOT_GUARD_MS: number = 15000;
  private static BOOT_GUARD_MAX_RESTORE: number = 2;

  // feat(decor-theme v1): 系统三键(┴ □ ×)颜色跟随「应用内主题」而非系统色。
  // -1 = 尚未应用过；只在与上次不同时调 setDecorButtonStyle，避免每秒重复下发。
  private decorDark: number = -1;
  // fix(decor-mini v2): 系统三键区宽度(vp)——由 windowTitleButtonRectChange 事件更新。
  //   同一窗口：小窗=100 / 正常=140（实测），拿它判「按钮区是否被系统压缩」。
  private titleBtnWidthVp: number = 0;

  // feat(mini-ctrl v1): 上一拍是否处于小窗（用于"刚进小窗先亮出来"的复位）。
  private lastMiniWin: boolean = false;
  // fix(decor-mini v4): 三键当前下发过的"最大化/最小化关闭"组合（'1/0' 之类），变化才调系统接口。
  // 初值按「三键都在」算：建窗时系统本来就是三键，避免第一拍多做一次无意义的系统调用。
  private decorBtnState: string = '1/1';
  // 本窗口见过的最大宽度(px)：小窗一定是"从大窗缩下来的"，用它排除
  // "天生就只有两个按钮"的窗口（直播/工具窗）被误判成小窗。
  private maxWinWidthPx: number = 0;
  private decorTimer: number = -1;

  // fix(cppcrash-1): 切后台时内核处理 display change 事件会 SIGTRAP 崩溃(faultlog 实证),
  // 因此前台/后台切换时挂起与恢复 display 事件上报。
  onForeground(): void {
    try {
      this.displayAdapter?.resumeEvents();
    } catch (err) {
      LogUtil.error(TAG, 'resume display events failed: ' + JSON.stringify(err));
    }
  }

  onBackground(): void {
    try {
      this.displayAdapter?.suspendEvents();
    } catch (err) {
      LogUtil.error(TAG, 'suspend display events failed: ' + JSON.stringify(err));
    }
  }

  onConfigurationUpdate(config: Configuration) {
    if (config.colorMode !== undefined) {
      this.nativeThemeAdapter?.setSystemNativeTheme(config.colorMode);
      // fix(bug-b5): 广播给组件层(Index 页面背景跟随深浅色)
      AppStorage.setOrCreate('appColorMode', config.colorMode);
    }
    if (config.fontSizeScale !== undefined) {
      this.displayAdapter?.onSystemFontSizeChange(config.fontSizeScale);
    } else {
      this.displayAdapter?.onSystemFontSizeChange(1.0);
    }
  }

  private async getWebappInfo() : Promise<IWebAppInfo | undefined> {
    const appIdPrefix: string = "--app-id=";
    let key = this.appId.startsWith(appIdPrefix) ? this.appId.substring(appIdPrefix.length) : this.appId;
    const kvStore: KVStoreInterface | undefined = await kvManager.getKVStore('webapp');
    const webappInfo: string | undefined = await kvStore?.getData(key);
    if (!webappInfo) {
      return Promise.resolve(undefined);
    }
    return Promise.resolve(JSON.parse(webappInfo));
  }

  private async updateWebAppIcon() {
    // fix(n18): 整体 try/catch。原 getWebappInfo 的 await(getKVStore/getData/JSON.parse)
    // 不在 try 内,KV 数据损坏时 rejection 成为 onCreate 中 fire-and-forget 的未处理异常。
    try {
      const webAppInfo = await this.getWebappInfo();
      const icon = webAppInfo?.icon;
      const label = webAppInfo?.label;
      const openAsWindow = webAppInfo?.openAsWindow;

      if (icon && label && openAsWindow) {
        const imageSource = image.createImageSource(icon);
        if (!imageSource) {
          LogUtil.error(TAG, 'imageSource invaild');
          return;
        }

        const pixelMap: image.PixelMap = await imageSource.createPixelMap();
        await this.context.setAbilityInstanceInfo(label, pixelMap);
      }
    } catch (err) {
      LogUtil.error(TAG, `updateWebAppIcon failed, code is ${(err as BusinessError).code}, message is ${(err as BusinessError).message}`);
    }
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam) {
    super.onCreate(want, launchParam);
    kvManager.init(this.context);
    this.updateWebAppIcon();

    this.abilityManager = Inject.get(AbilityManager);
    this.displayAdapter = Inject.get(DisplayAdapter);
    this.nativeThemeAdapter = Inject.get(NativeThemeAdapter);
    this.contextAdapter = Inject.get(ContextAdapter);

    Inject.get(PermissionManagerAdapter).initPermissions();

    // 在 OnCreate 中创建一个 Picker，使用 DOWNLOAD 模式保存文件，这样系统会自动创建下载目录下以包名命名，显示为应用名的目录。
    // 同步修改的还有 app.asar，其中对 app.js 中硬编码的默认缓存目录进行了修改，可以实现无需手动授权即可正常缓存视频
    // 但有一个小缺点，就算把下载目录选在其他位置并删除默认目录，每次打开软件时仍然会创建默认目录。笔者能力有限，混淆+加密后的js真不是人改的。不过本人认为问题不大，毕竟很多鸿蒙应用从现象上也是这样的（逃
    // 后续版本更新/更换包名时也需对 asar 中 app.js 进行修改，可通过查找 defaultDownloadPath 快速定位相关代码，前面一处的 ["app"]["getPath"]("videos") 的 videos 改为 downloads，后面将该变量与另一加密代码调用 join 处的加密代码直接改为明文 "com.bilibili.ohos_electron" 即可。
    // 修改前示例：try {eG = di["app"]["getPath"]("videos");} catch (k) {try {eG = di["app"]["getPath"](g["PsdKk"]);} catch (l) {eG = ep;}}(eH = (0, dj["join"])(eG, kf(639, "k(V$")),
    // 修改后示例：try {eG = di["app"]["getPath"]("downloads");} catch (k) {try {eG = di["app"]["getPath"](g["PsdKk"]);} catch (l) {eG = ep;}}(eH = (0, dj["join"])(eG, "com.bilibili.ohos_electron"),
    const documentViewPicker = new picker.DocumentViewPicker();
    const documentSaveOptions = new picker.DocumentSaveOptions();
    // 配置保存的模式为DOWNLOAD，若配置了DOWNLOAD模式，此时配置的其他documentSaveOptions参数将不会生效。
    documentSaveOptions.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
    documentViewPicker.save(documentSaveOptions);

    this.deviceInfoAdapter = Inject.get(DeviceInfoAdapter);
    this.appLifecycleAdapter = Inject.get(AppLifecycleAdapter);
    if (this.appLifecycleAdapter?.getWebStatus() === WebStatus.kDestroy) {
      LogUtil.warn(TAG, 'app already exit and close this window widget_id:' + this.xcomponentId);
      this.closeWindow();
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage) {
    super.onWindowStageCreate(windowStage);

    // fix(avsession): 转译层入口——本地媒体桥 server 随首个 ability 启动(start 内幂等)。
    try {
      Inject.get(MediaSessionAdapter).start(this.context);
    } catch (err) {
      LogUtil.error(TAG, 'MediaSessionAdapter start failed: ' + JSON.stringify(err));
    }

    // feat(share): 碰一碰/隔空传送分享入口——随首个 ability 启动(start 内幂等;
    // 监听主窗 knockShare/gesturesShare, 分享当前视频链接给手机端直达 B 站)。
    // (依赖 @kit.ShareKit; 若构建环境无此 Kit, 注释本块即可回退, 其余功能不受影响)
    try {
      Inject.get(ContinuationShareAdapter).start(this.context, windowStage);
    } catch (err) {
      LogUtil.error(TAG, 'ContinuationShareAdapter start failed: ' + JSON.stringify(err));
    }

    if (this.checkSingleInstance()) {
      LogUtil.warn(TAG, 'repeat launch from desktop, need terminate');
      return;
    }

    this.abilityManager?.addProxy(this);

    // fix(boot-min v1): 主窗启动守卫计时起点（仅 PC 主窗；平板/播放窗/弹窗不参与）
    if (this.xcomponentId === ConfigData.DEFAULT_WINDOW_ID && deviceInfo.deviceType === '2in1') {
      this.bootGuardUntil = Date.now() + WebAbility.BOOT_GUARD_MS;
      this.bootGuardRestores = 0;
    }

    windowStage.getMainWindow((err, data) => {
      if (err.code) {
        LogUtil.error(TAG, 'Failed to obtain the main window: ' + JSON.stringify(err));
        return;
      }
      try {
        data.on('windowStatusChange', (status) => {
          this.nativeContext.OnWindowStatusChange(this.xcomponentId, status);

          // fix(boot-min v1): 启动期主窗被"异常最小化"时拉回前台（见字段注释）。
          if (status === window.WindowStatusType.MINIMIZE) {
            this.restoreBootMinimize();
          }

          if (status === window.WindowStatusType.MINIMIZE || this.deviceModeChangeEvent === undefined) {
            return;
          }
          LogUtil.info(TAG, 'Send device mode change event, xcomponentId: ' +
                            this.xcomponentId + ', deviceModeChangeEvent: ' +
                            this.deviceModeChangeEvent + ', status: ' + status);
          this.nativeContext.OnDeviceModeChange(this.xcomponentId, this.deviceModeChangeEvent, status);
          this.setDeviceModeChangeEvent(undefined);
        })
      } catch (exception) {
        LogUtil.error(TAG,'Failed to listener for window status changes: ' + JSON.stringify(exception));
      }

      try {
        // perf(n26): 拖动/缩放窗口时 windowSizeChange 每帧多次触发,每次都做
        // getWindowProperties() IPC + 同步 native 调用,弱处理器上造成卡顿。
        // leading+trailing 节流(16ms): 首帧立即同步,中间帧合并,尾帧精确送达。
        // perf(n26-fix): getWindowProperties() 本身是同步 IPC,原来放在节流**之前**——
        //   等于节流只省了 native 调用,属性读取仍每帧一次(拖动 120Hz 时最贵的一项)。
        //   现在只在"真正要发出去的那一帧"读:leading 一次 + trailing 一次,
        //   中间帧只记 size(纯数值,零 IPC)。
        data.on('windowSizeChange', (size) => {
          if (this.windowSizeThrottleTimer === -1) {
            this.emitWindowSize(data, size);
            this.windowSizeThrottleTimer = setTimeout(() => {
              this.windowSizeThrottleTimer = -1;
              if (this.windowSizeThrottlePending !== undefined) {
                const pending = this.windowSizeThrottlePending;
                this.windowSizeThrottlePending = undefined;
                this.emitWindowSize(data, pending);
              }
            }, 16);
          } else {
            this.windowSizeThrottlePending = size;
          }
        });
      } catch (exception) {
        LogUtil.error(TAG,'Failed to listener for window size changes: ' + JSON.stringify(exception));
      }

      try {
        data.on("windowRectChange", (option) => {
          const prop = data.getWindowProperties();
          const rect = option.rect;
          let navBarHeight = 0; // 新增：定义导航栏高度

          let statusBarHeight = 0;
          if (this.deviceInfoAdapter?.isNormalWindowMode()) {
            statusBarHeight = data.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height;
            //The current system has a timing issue where the drawableRect lags in updating during mode switching.
            //Here, when switching to normal mode, the drawableRect is set to 0 
            //to temporarily maintain normal performance until the issue is resolved.
            prop.drawableRect.height = prop.drawableRect.height + prop.drawableRect.top;
            prop.drawableRect.top = 0;
            navBarHeight = data.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).bottomRect.height; // 新增：获取底部导航栏高度

          }
          let windowBound: window.Rect = {
            // fix(bug-b): left 漏加了窗口自身 x 坐标(rect.left),导致 Electron 侧始终认为
            // 窗口在 x≈0 处,app 记忆的位置错误,启动/新建窗口时贴屏幕左边缘。
            // 参考同文件 windowEvent(WINDOW_SHOWN) 处理器的正确写法:
            // prop.windowRect.left + prop.drawableRect.left(此处 rect 即回调携带的窗口矩形)
            left: rect.left + prop.drawableRect.left,
            top: rect.top + prop.drawableRect.top + statusBarHeight,
            width: rect.width - prop.drawableRect.left - prop.drawableRect.left,
            height: rect.height - prop.drawableRect.left - prop.drawableRect.top - statusBarHeight - navBarHeight,
          };
          this.nativeContext.OnWindowRectChange(this.xcomponentId,
            windowBound,
            option.reason.valueOf());
        });
      } catch (exception) {
        LogUtil.error(TAG,'Failed to listener for window rect changes: ' + JSON.stringify(exception));
      }

      try {
        data.on('windowEvent', (type) => {
          if (type == window.WindowEventType.WINDOW_SHOWN) {
            const prop = data.getWindowProperties();
            let windowBound: WindowBound = {
              left: prop.windowRect.left + prop.drawableRect.left,
              top: prop.windowRect.top + prop.drawableRect.top,
              width: prop.windowRect.width - prop.drawableRect.left - prop.drawableRect.left,
              height: prop.windowRect.height - prop.drawableRect.left - prop.drawableRect.top,
            };
            this.nativeContext.OnWindowRectChange(this.xcomponentId, windowBound, 0);
          }
          // fix(bug-b3): 播放窗口首次创建即被主窗口遮挡(WINDOW_OCCLUDED)时,系统的
          // WINDOW_SHOWN 不触发、布局完成后的 windowSizeChange 也不到来,导致
          // native surface 卡在初始 0×0——画面黑屏,但音频正常(视频已在播)。
          // 在每个窗口生命周期事件时机补报一次当前尺寸,保证 surface 尺寸最终一致。
          try {
            const propNow = data.getWindowProperties();
            let sizeBound: WindowBound = {
              left: propNow.windowRect.left + propNow.drawableRect.left,
              top: propNow.windowRect.top + propNow.drawableRect.top,
              width: propNow.windowRect.width - propNow.drawableRect.left - propNow.drawableRect.left,
              height: propNow.windowRect.height - propNow.drawableRect.left - propNow.drawableRect.top,
            };
            this.nativeContext.OnWindowSizeChange(this.xcomponentId, sizeBound);
          } catch (e) {
            LogUtil.warn(TAG, 'report size on windowEvent failed: ' + JSON.stringify(e));
          }
          this.nativeContext.OnWindowEvent(this.xcomponentId, type.valueOf());
        });
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to register callback: ' + JSON.stringify(exception));
      }

      try {
        data.on("windowVisibilityChange", (visible) => {
          this.nativeContext.OnWindowVisibilityChange(this.xcomponentId, visible);
        });
      } catch (exception) {
       LogUtil.error(TAG, 'Failed to register callback: ' + JSON.stringify(exception));
      }

      try {
        data.on('keyboardHeightChange', (height) => {
          this.nativeContext.OnKeyboardHeightChange(this.xcomponentId, height);
        });
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to listener for keyboard height changes: ' + JSON.stringify(exception));
      }

      try {
        data.on('displayIdChange', (displayId) => {
          this.nativeContext.OnWindowDisplayIdChange(this.xcomponentId, displayId);
        });
      } catch (exception) {
        LogUtil.error(TAG, `register displayIdChange listener fail, xcomponentId:${this.xcomponentId},
                      exception: ${JSON.stringify(exception)}`);
      }

      // fix(bug-b2): 窗口位置从未变化时,鸿蒙不会触发 windowSizeChange/windowRectChange/
      // WINDOW_SHOWN 中的任何一次上报,native 缓存保持初始值 x=0。electron web 加载完成后
      // 按 getBounds 读到 0,随即 setBounds(0,y) 把窗口挪到左边缘——表现为
      // 「开屏在中间,加载一会儿就贴左」;播放页则按同一份错误记忆直接创建在左侧。
      // 此处在监听注册完成后立即主动上报一次当前真实位置,保证 native 缓存
      // 在 electron 首次读取前就持有正确值。
      try {
        const initProp = data.getWindowProperties();
        let initBound: WindowBound = {
          left: initProp.windowRect.left + initProp.drawableRect.left,
          top: initProp.windowRect.top + initProp.drawableRect.top,
          width: initProp.windowRect.width - initProp.drawableRect.left - initProp.drawableRect.left,
          height: initProp.windowRect.height - initProp.drawableRect.left - initProp.drawableRect.top,
        };
        this.nativeContext.OnWindowSizeChange(this.xcomponentId, initBound);
        this.nativeContext.OnWindowRectChange(this.xcomponentId, initBound, 0);
        LogUtil.info(TAG, 'report initial window bound: ' + JSON.stringify(initBound));
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to report initial window bound: ' + JSON.stringify(exception));
      }
    });

    try {
        windowStage.on("windowStageEvent", (event) => {
          if (event === window.WindowStageEventType.ACTIVE) {
            if (!GlobalThisHelper.isWebappWindow(this.xcomponentId)) {
              GlobalThisHelper.pushActiveBrowserId(this.xcomponentId);
            }
          }
        });
    } catch (exception) {
        LogUtil.error(TAG, 'Failed to register windowStageEvent callback: ' + JSON.stringify(exception));
    }

    this.getWebappInfo()
    .then((info) => {
      if (info?.openAsWindow) {
        GlobalThisHelper.addWindowTypeRec(this.xcomponentId, this.appId);
      }
    })
    // fix(n17): 原无 catch,KV 数据损坏时 JSON.parse rejection 成为未处理异常。
    .catch((err: BusinessError) => {
      LogUtil.error(TAG, 'getWebappInfo failed: ' + JSON.stringify(err));
    });

    // 说明（share-window 结案，2026-10-18 实测）：曾尝试在这里给 startUri 追加 `__arkwid=<windowId>`，
    // 但 this.startUri 只在 want['uri'] 存在时才赋值，实际窗口 URL 由 libelectron 内部决定
    // → 日志里 awid 恒为 -1，**注入从未生效**。
    // 窗口↔页面的映射改走**几何匹配**：preload 上报 window.screenX/screenY（物理像素），
    // ArkTS 用 windowRect 比对（见 ShareMetaService.findByRect）。
    // fix(appclone-portfile v1, 2026-11-27): preload 在 renderer 里拿不到 ArkTS 的 appIndex，
    // 且 ArkTS 的 filesDir 与 Electron 的 userData 不是同一目录（bridge_port.txt 写在
    // filesDir，而 preload 的 S2 先读 userData）→ 分身端口发现可能整级失效、回退 23333 串台。
    // 这里把 bridge_port.txt 的绝对路径通过启动参数交给主进程；主进程写入
    // process.env.BILI_BRIDGE_PORT_FILE，并注册同步 IPC `bili/bridgePortInfo`；
    // preload 的 S2 先问 IPC（src=ipc），拿不到再退 env/文件（见 snippet PORT_INFO）。
    let relaunchArgs: string[] = this.electronRelaunchArgs.slice();
    try {
      const bridgePortFile: string = this.context.filesDir + '/bridge_port.txt';
      const portArg: string = '--bili-bridge-port-file=' + bridgePortFile;
      if (relaunchArgs.indexOf(portArg) < 0) {
        relaunchArgs.push(portArg);
      }
      LogUtil.info(TAG, 'bridge port file arg: ' + bridgePortFile);
    } catch (ePort) {
      LogUtil.warn(TAG, 'build bridge port arg failed: ' + JSON.stringify(ePort));
    }
    const para: Record<string, Object | string[] | IUpdateStyle> = {
      'xcomponentId': this.xcomponentId,
      'startUri': this.startUri,
      'electronRelaunchArgs': relaunchArgs,
      'updateStyle': {
        'registerUpdateStyleFunction': WindowStyle.registerUpdateStyleFunction,
        'removeUpdateStyleFunction': WindowStyle.removeUpdateStyleFunction
      },
      'window': windowStage.getMainWindowSync(),
      'useDarkMode': this.needDarkMode(),
      'appId': this.appId,
    };
    let storage: LocalStorage = new LocalStorage(para);
    windowStage.loadContent(this.getContentPath(), storage, (err, data) => {
      if (err.code) {
        LogUtil.error(TAG, 'Failed to load the content: ' + JSON.stringify(err));
        return;
      }

      let window: window.Window = windowStage.getMainWindowSync();
      // hide title bar
      // fix(pad-crash-0): 该接口声明会抛 801(Capability not supported)。任何抛在 loadContent
      // 回调里的异常都会变成未捕获 JS Error → 系统按 JS_ERROR 直接杀进程（见 pad-crash-2）。
      try {
        window.setWindowDecorVisible(!this.hideTitleBar);
      } catch (eDecor) {
        LogUtil.warn(TAG, 'setWindowDecorVisible failed: ' + JSON.stringify(eDecor));
      }

      // fix(boot-smooth v1): 原先这里会把上次窗口尺寸(记忆值)恢复给主窗，导致开屏出现
      // "系统默认尺寸 → 记忆尺寸" 的第一次跳变（没有过渡动画，观感割裂）。
      // 现在改为：启动期保持系统给的初始矩形，直到客户端 maximize（带系统动画）一次到位。
      // 记忆读写逻辑一并删除（主人明确要求去掉"恢复上次手动调节大小"）。

      // fix(pad-crash-1): 设备模式监听原先只在 onPadWindowStageCreate() 里注册，而那个分支
      // 要 isSystemModePc !== 'true' 才会进。实测平板「平板模式」下 isSystemModePc 仍为 true
      // → 分支被跳过 → deviceMode 一直停在 DeviceInfoAdapter 的默认值 kPcMode
      // → isNormalWindowMode() 误报 false → 后面把平板当成「自由窗口」去调 PC 专属接口 → 801 崩溃。
      // 这里只做「无副作用的模式同步」（不重算避让区、不回调 native），且仅平板执行；
      // PC 侧保持原有路径不变（PC 上自由窗口能力齐全，默认值本来就是对的）。
      if (deviceInfo.deviceType === 'tablet') {
        this.deviceInfoAdapter?.syncDeviceMode(getContext(this));
      }

      let isPCStatus = settings.getValueSync(this.context, 'isSystemModePc', '', settings.domainName.USER_PROPERTY);
      if (deviceInfo.deviceType === 'tablet' && isPCStatus !== 'true') {
        this.onPadWindowStageCreate(window, storage);
      }

      // feat(decor-theme v1): 三键颜色改由「应用内主题」决定（原实现只在 useDarkMode 时设
      // DARK、且只在建窗时一次 → 系统深色 + 主窗浅色时按钮永远是白的，浅色背景上看不见）。
      // 数据来源：preload 通过媒体桥上报 → MediaSessionAdapter 写 AppStorage。
      // AppStorage 没有 UIAbility 可用的变更回调，故用 1s 轮询（纯内存读，开销可忽略）。
      const decorWinId: string = this.xcomponentId ? String(this.xcomponentId) : ConfigData.DEFAULT_WINDOW_ID;
      // fix(decor-theme v2): 整段必须包 try —— 三键着色只是锦上添花，
      // 绝不能中断后面的 setWindowTitleButtonVisible / setDecorHeight。
      // 实测 8af93117（22:30 日志）：winbtn-b / winbtn-c / decorHeight 三条 info 整体消失，
      // 只有 captionRect 还在 → 说明这段抛了异常、把 loadContent 回调腰斩了。
      try {
        this.applyDecorButtonColor(window, decorWinId);
        if (this.decorTimer >= 0) {
          clearInterval(this.decorTimer);
        }
        // feat(mini-ctrl v2): 播放类窗口（含小窗）改 200ms —— 小窗三键要跟着播放控件一起
        //   出现/消失，1s 轮询肉眼可见地"慢半拍"（实测 show 晚了 933ms）。主窗没有这需求，仍 1s。
        const decorInterval: number = (decorWinId === ConfigData.DEFAULT_WINDOW_ID) ? 1000 : 200;
        this.decorTimer = setInterval(() => {
          try {
            this.applyDecorButtonColor(window, decorWinId);
          } catch (eTick) {
          }
        }, decorInterval);
      } catch (eDecorTimer) {
        LogUtil.warn(TAG, 'decor timer start failed: ' + JSON.stringify(eDecorTimer));
      }
      this.maximizable = this.maximizable && !this.hideTitleBar;
      this.minimizable = this.minimizable && !this.hideTitleBar;
      this.closable = this.closable && !this.hideTitleBar;
      // feat(winbtn-b): 系统三键可见性按窗口区分（实验）
      //   · 主窗：保持隐藏——B 站页面自己画了标题栏，再叠系统按钮会重复且挤占内容区；
      //   · 播放窗（非主窗）：尝试显示——解决"网页全屏后标题栏消失、鼠标无处关闭"的问题。
      // 前提说明：上面 setWindowDecorVisible(!hideTitleBar) 在 PC 上把系统标题栏整体隐藏了，
      // "按钮能否脱离标题栏独立显示"属于实测项：不生效时不会报错，只是没变化。
      // 若实测出现"网页按钮 + 系统按钮"双份，改回 false,false,false 即可。
      const winIdForBtn: string = this.xcomponentId ? String(this.xcomponentId) : ConfigData.DEFAULT_WINDOW_ID;
      // feat(winbtn-d): 2026-10-17 主人要求「主界面也改用系统按钮」——从"仅非主窗"放开为全部窗口。
      // 网页自绘的 ─□× 由 preload 的 feat(winbtn-hide-v3) 用 visibility:hidden 让出占位；
      // 主窗顶部栏另有「小窗模式(S)」按钮，不能被误伤（选择器锁容器 app_header--right-btns）。
      const showNativeButtons: boolean = true;
      try {
        window.setWindowTitleButtonVisible(showNativeButtons, showNativeButtons, showNativeButtons);
        LogUtil.info(TAG, 'winbtn-b: native buttons visible=' + showNativeButtons + ', win=' + winIdForBtn);
      } catch (eBtn) {
        LogUtil.warn(TAG, 'winbtn-b: setWindowTitleButtonVisible failed: ' + JSON.stringify(eBtn));
      }
      // feat(winbtn-c): 系统三键位置偏上——用"标题栏/三键区域高度"把它压下来。
      // 官方说明：该接口对"有标题栏或有三个按钮区域"的窗口生效（2in1 上无标题栏同样算），
      // 取值 [37,112]vp；按钮在区域内垂直居中，所以抬高区域 = 按钮整体下移。
      if (showNativeButtons) {
        try {
          // feat(winbtn-e): 系统三键在 decorHeight 区域内**垂直居中**，所以该值应当等于
          // 各窗口网页顶部栏的高度，否则按钮会明显偏上/偏下：
          //   · 主窗 .app_header--wrapper  height:75px  → 75（实测偏上 13.5vp 后修正）
          //   · 播放窗 .app_player--header height:48px  → 48（主人已认可）
          const targetH: number = (winIdForBtn === ConfigData.DEFAULT_WINDOW_ID) ? 75 : 48;
          const hBefore: number = window.getWindowDecorHeight();
          window.setWindowDecorHeight(targetH);
          LogUtil.info(TAG, 'winbtn-c: decorHeight ' + hBefore + ' -> ' + targetH +
            ' (win=' + winIdForBtn + ')');
        } catch (eH) {
          LogUtil.warn(TAG, 'winbtn-c: decorHeight adjust failed: ' + JSON.stringify(eH));
        }
      }
      // fix(pad-crash-2): 下面 4 个接口在 SDK 里都声明了 801(Capability not supported)，
      // 且只有「自由窗口 / 2in1」才具备对应能力。平板「平板模式」下调用 setWindowTitleMoveEnabled
      // 会抛 801；原来整段没有 try/catch，异常冒泡到 loadContent 回调外 → 未捕获 JS Error
      // → 系统按 JS_ERROR 杀进程（2026-10-18 平板启动即退出的直接原因）。
      // 现在逐个兜住：能力缺失只降级，绝不阻断窗口创建。
      try {
        window.setResizeByDragEnabled(this.resizable);
      } catch (eResize) {
        LogUtil.warn(TAG, 'setResizeByDragEnabled failed: ' + JSON.stringify(eResize));
      }
      if (this.deviceInfoAdapter?.isNormalWindowMode() === false) {
        try {
          window.setWindowTitleMoveEnabled(!this.hideTitleBar);
        } catch (eMove) {
          LogUtil.warn(TAG, 'setWindowTitleMoveEnabled failed: ' + JSON.stringify(eMove));
        }
        try {
          windowStage.setWindowModal(this.isModal).catch((err: BusinessError) => {
            LogUtil.warn(TAG, 'setWindowModal rejected: ' + JSON.stringify(err));
          });
        } catch (eModal) {
          LogUtil.warn(TAG, 'setWindowModal failed: ' + JSON.stringify(eModal));
        }
        if (this.isPanel) {
          try {
            window.setTitleAndDockHoverShown(false, false).catch((err: BusinessError) => {
              LogUtil.warn(TAG, 'setTitleAndDockHoverShown rejected: ' + JSON.stringify(err));
            });
          } catch (eHover) {
            LogUtil.warn(TAG, 'setTitleAndDockHoverShown failed: ' + JSON.stringify(eHover));
          }
        }
      } else {
        LogUtil.info(TAG, 'tablet free multi-window model is disabled');
      }

      // feat(pad-immersive): 平板隐藏底部导航条（小白条）。
      // 说明：上游 updateAvoidAreaStatus() 里本来就有这句，但它只在 onPadWindowStageCreate()
      // 中被调用；而该分支在「isSystemModePc=true」的平板上会被跳过，于是小白条一直留在窗口里。
      // 这里在窗口创建时直接补一次（只改系统栏可见性，不动布局）；顶部状态栏是否隐藏见下方说明。
      if (deviceInfo.deviceType === 'tablet') {
        try {
          window.setSpecificSystemBarEnabled('navigationIndicator', false).catch((err: BusinessError) => {
            LogUtil.warn(TAG, 'hide navigationIndicator failed: ' + JSON.stringify(err));
          });
        } catch (eNav) {
          LogUtil.warn(TAG, 'hide navigationIndicator threw: ' + JSON.stringify(eNav));
        }
        // 顶部状态栏（窗口内的时钟/电量条）。想恢复系统栏显示时，删掉这一个 try 块即可
        // （注意：窗口非全屏时系统可能忽略该请求，属正常降级，不会报错）。
        try {
          window.setSpecificSystemBarEnabled('status', false).catch((err: BusinessError) => {
            LogUtil.warn(TAG, 'hide status bar failed: ' + JSON.stringify(err));
          });
        } catch (eStatusBar) {
          LogUtil.warn(TAG, 'hide status bar threw: ' + JSON.stringify(eStatusBar));
        }
      }

      // window title button rect change callback must registered after loadContent/setUIContent
      try {
        window.on("windowTitleButtonRectChange", (titleButtonRect) => {
          // feat(winbtn-c2): 记录系统三键的真实矩形（单位 vp，与网页 CSS px 同尺度）。
          // 用途：网页侧右侧留白（preload 里的 .app_video--dragbar-right::after）目前是估算 96px，
          // 下次可按 width/right 精确校准；也用于核对「窗口化=3 键 / 小窗=2 键」的实际差异。
          this.titleBtnWidthVp = titleButtonRect.width;
          LogUtil.info(TAG, 'captionRect: right=' + titleButtonRect.right + ' top=' + titleButtonRect.top +
            ' width=' + titleButtonRect.width + ' height=' + titleButtonRect.height +
            ' win=' + this.xcomponentId);
          let rect: CaptionButtonRect = {
            right: vp2px(titleButtonRect.right),
            top: vp2px(titleButtonRect.top),
            width: vp2px(titleButtonRect.width),
            height: vp2px(titleButtonRect.height)
          };
          this.nativeContext.OnCaptionButtonRectChange(this.xcomponentId, rect);
        });
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to register window title button change callback: ' + JSON.stringify(exception));
      }

      if (deviceInfo.sdkApiVersion >= 15) {
        // fix(pad-crash-4): getWindowProperties() 声明会抛 1300002(窗口状态异常)，
        // 与 801 一样会直接杀死进程；窗口事件过滤器属于增强功能，失败不应影响启动。
        try {
          this.nativeContext.RegisterWindowEventFilter(window.getWindowProperties().id);
        } catch (eFilter) {
          LogUtil.warn(TAG, 'RegisterWindowEventFilter failed: ' + JSON.stringify(eFilter));
        }
      }

      // fix(m1): displayIdChange 已在 onWindowStageCreate 的 getMainWindow 回调中
      // 对同一个主窗口注册过(此处 window 同为主窗口),重复注册导致事件双倍投递,删除。

      try {
        if (this.xcomponentId === ConfigData.DEFAULT_WINDOW_ID) {
          let windowLimits = this.getWindow()?.getWindowLimits();
          let uiContext = window.getUIContext();
          let limits: WindowLimits = {
            maxHeight: Math.ceil(uiContext.px2vp(windowLimits?.maxHeight ?? 0)),
            maxWidth: Math.ceil(uiContext.px2vp(windowLimits?.maxWidth ?? 0)),
            minHeight: Math.ceil(uiContext.px2vp(windowLimits?.minHeight ?? 0)),
            minWidth: Math.ceil(uiContext.px2vp(windowLimits?.minWidth ?? 0))
          }
          this.nativeContext.SetSystemWindowLimits(limits);
        }
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to get window limits or get ui context:' + JSON.stringify(exception));
      }
    });

    try {
      windowStage.on('windowStageClose', () => {
        this.nativeContext.OnWindowEvent(this.xcomponentId, WebAbility.WINDOW_CLOSE);
        return true;
      });
    } catch (exception) {
      console.error(`Failed to enable the listener for window stage close event. Cause code: ${exception.code}, message: ${exception.message}`);
    }
  }

  onWindowStageDestroy() {
    // feat(decor-theme v1): 先停主题轮询。放在最前面——下面 xcomponentId 为空时会提前
    // return，清理写在后面就会被跳过，定时器会在已销毁的窗口上继续跑。
    if (this.decorTimer >= 0) {
      try {
        clearInterval(this.decorTimer);
      } catch (eDecorClear) {
      }
      this.decorTimer = -1;
    }
    if (CheckEmptyUtils.isEmpty(this.xcomponentId)) {
      LogUtil.warn(TAG, 'onWindowStageDestroy component is not instantiated');
      return;
    }
    if (deviceInfo.sdkApiVersion >= 15) {
      let originWindowId = this.abilityManager?.getOriginWindowId(this.xcomponentId);
      this.nativeContext.ClearWindowEventFilter(originWindowId);
    }
    // Main window is destroyed, release UI related resources
    this.abilityManager?.removeProxy(this.xcomponentId);
    GlobalThisHelper.delWindowTypeRec(this.xcomponentId);
    GlobalThisHelper.delActiveBrowserId(this.xcomponentId);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    const params = want?.parameters;
    let uriNotNull = want["uri"] !== undefined && want["uri"] !== '';
    if(want!== undefined && want !== null) {
      LogUtil.info(TAG, 'onNewWant begin, want: ' +
        'bundleName: ' + JSON.stringify(want.bundleName) +
        ', abilityName: ' + JSON.stringify(want.abilityName) +
        ', deviceId: ' + JSON.stringify(want.deviceId) +
        ', uri not null: ' + JSON.stringify(uriNotNull) +
        ', type: ' + JSON.stringify(want.type) +
        ', flags: ' + JSON.stringify(want.flags) +
        ', action: ' + JSON.stringify(want.action) +
        ', parameters: ' + JSON.stringify(want.parameters) +
        ', entities: ' + JSON.stringify(want.entities) +
        ', moduleName: ' + JSON.stringify(want.moduleName) +
        ', LaunchParam: ' + JSON.stringify(launchParam));
    }
    if (uriNotNull) {
      let uri = want['uri'] as string;
      this.openNewWindow(uri.replace("file://docs/", "file:///"), false);
    } else if (params !== undefined && params["appId"] !== undefined) {
      LogUtil.info(TAG, 'else if params !== undefined');
      let appId = params["appId"] as string;
      LogUtil.info(TAG, 'let appId: ' + appId);
      let xcomponentId = GlobalThisHelper.getWebappWindow(appId);
      LogUtil.info(TAG, 'get xcomponentId: ' + xcomponentId);
      if (xcomponentId !== '') {
        LogUtil.info(TAG, 'xcomponentId !== \'\'');
        return;
      } else {
        LogUtil.info(TAG, 'xcomponentId is empty');
        let windowClass = this.abilityManager?.getProxy(this.xcomponentId)?.getWindow();
        let show = windowClass?.isWindowShowing();
        LogUtil.info(TAG, `${this.xcomponentId} isWindowShowing: ${show}`);
        if (!show) {
          windowClass?.minimize()
          .catch((err: BusinessError) => {
            LogUtil.error(TAG, 'Failed to minimize the window. Cause: ' + JSON.stringify(err));
          });
        }
        this.openNewWindow(appId, true);
        LogUtil.info(TAG, 'this.openNewWindow(appId, true), appId: ' + appId);
      }
    } else if(GlobalThisHelper.getLastActiveBrowserId() === undefined) {
      LogUtil.info(TAG, 'GlobalThisHelper.getLastActiveBrowserId() begin');
      this.openNewWindow(this.startUri, false);
      LogUtil.info(TAG, 'GlobalThisHelper.getLastActiveBrowserId() end, this.startUri: ' + this.startUri);
    }
    LogUtil.info(TAG, 'end call onNewWant func');
  }

  onPrepareToTerminate(): boolean {
    this.nativeContext.OnWindowEvent(this.xcomponentId, WebAbility.WINDOW_CLOSE);
    return true;
  }

 /*-- async onPrepareToTerminateAsync(): Promise<boolean> {
    let id: number = Number(this.xcomponentId.substring(ConfigData.WINDOW_PREFIX.length));
    let response: BrowserCloseResponse = BrowserCloseResponse.kUndetermined;
    this.nativeContext.OnWindowEvent(this.xcomponentId, WebAbility.WINDOW_CLOSE);
    for (let i = 0; i < WebAbility.MAXIMUM_NUM_OF_SLEEP_CYCLES; i++) {
      await this.sleep(WebAbility.SLEEP_INTERVAL_MS);
      response = this.nativeContext.GetBrowserCloseResponse(id);
      if (response !== BrowserCloseResponse.kUndetermined) {
        break;
      }
    }
    if (response === BrowserCloseResponse.kClosingContinue || response === BrowserCloseResponse.kClosed) {
      return false;
    }
    return true;
  } --*/

  //重写方法 by @cnoim
  async onPrepareToTerminateAsync(): Promise<boolean> {
    LogUtil.info(TAG, 'WebAbility -> onPrepareToTerminateAsync, id=' + this.xcomponentId);
    this.nativeContext.OnWindowEvent(this.xcomponentId, WebAbility.WINDOW_CLOSE);
    // onPrepareToTerminateAsync在用户主动点击关闭键/扫掉后台时触发，因为关闭键的功能被b站重写了，所以只有扫掉后台会触发到这里
    // 鸿蒙6.0+扫掉后台默认会删除任务卡片，所以触发到这里时一定要让应用进程退出，否则可能会出现幽灵进程
    // 调用appLifecycleAdapter的onWebDestroy方法，模拟electron内部退出进程的行为

    // fix(close-scope v1): 关窗范围收敛——"关一个窗"不能等于"关全部窗口"。
    // 现象（2026-10-31 17:21:14 实测）：从任务栏预览窗 / 多任务界面点【播放窗】的 ×，
    //   日志顺序是 onPrepareToTerminateAsync → Destroy XComponent browser1（主窗！）
    //   → browser3 → "Start close window: mainWindow" → 整个应用退出。
    // 原因：本回调的返回值语义是 **true=取消终止 / false=继续终止**（见 SDK 注释），
    //   原实现无条件 onWebDestroy()，而它会遍历 AbilityManager 里**所有** proxy 逐个
    //   terminateSelf() —— 于是任何窗口的 × 都会把主窗一起带走。
    // 处置：只有「关的是主窗」或「已是最后一个窗口」才整进程退出；其它窗口只把
    //   WINDOW_CLOSE 交给 Electron（B站 handlePlayerWindowClose 会自己 hide 该窗），
    //   并返回 true 取消系统级终止，避免"系统先销毁窗口、Electron 还以为它在"的僵尸态。
    const isMainWindow: boolean = this.xcomponentId === ConfigData.DEFAULT_WINDOW_ID;
    const proxyCount: number = this.abilityManager?.getProxyCount() ?? 0;
    if (isMainWindow || proxyCount <= 1) {
      this.appLifecycleAdapter?.onWebDestroy();
      return false;
    }
    LogUtil.info(TAG, 'close-scope: keep other windows alive, close ' + this.xcomponentId +
      ' only (proxyCount=' + proxyCount + ')');
    // fix(close-scope v1.1, 2026-11-27): v1 只 return true 取消系统级终止，没有超时兜底——
    // 渲染进程卡死 / Electron 不再处理 window/willClose 时，窗口既关不掉也点不动。
    // 兜底：5s 后若该窗口仍存在且**仍在显示**（= 没人接住这次关闭），直接 terminateSelf。
    // 若窗口已隐藏/销毁（Electron 正常处理，播放窗是 hide 复用语义），则不动，保持原行为。
    if (this.closeScopeWatchdog === -1) {
      this.closeScopeWatchdog = setTimeout(() => {
        this.closeScopeWatchdog = -1;
        try {
          const win: window.Window | undefined = this.abilityManager?.getProxy(this.xcomponentId)?.getWindow();
          if (win === undefined) {
            LogUtil.info(TAG, 'close-scope watchdog: window already gone');
            return;
          }
          if (!win.isWindowShowing()) {
            LogUtil.info(TAG, 'close-scope watchdog: window hidden by client, keep alive');
            return;
          }
          LogUtil.warn(TAG, 'close-scope watchdog: window still showing after ' +
            WebAbility.CLOSE_SCOPE_WATCHDOG_MS + 'ms, terminateSelf');
          this.context.terminateSelf().catch((err: BusinessError) => {
            LogUtil.error(TAG, 'close-scope watchdog terminateSelf failed: ' + JSON.stringify(err));
          });
        } catch (e) {
          LogUtil.warn(TAG, 'close-scope watchdog check failed: ' + JSON.stringify(e));
        }
      }, WebAbility.CLOSE_SCOPE_WATCHDOG_MS);
    }
    return true;
  }

  sleep(delay: number) {
    return new Promise<void>((resolve) => setTimeout(resolve, delay));
  }

  async onDestroy(): Promise<void> {
    // fix(close-scope v1.1): 销毁时清掉兜底定时器，避免窗口已销毁后再次 terminateSelf
    if (this.closeScopeWatchdog !== -1) {
      clearTimeout(this.closeScopeWatchdog);
      this.closeScopeWatchdog = -1;
    }
    // fix(s1): 原代码两个 while(true) 无轮询上限,native 侧异常无应答时死循环,
    // ability 永不销毁(幽灵进程)。恢复 MAXIMUM_NUM_OF_SLEEP_CYCLES 上限保护
    // (该常量原本就存在但未被使用)。xcomponentId 为空时 Number(...) 得 NaN,
    // GetBrowserCloseResponse(NaN) 永不匹配,直接跳过第一个等待。
    let id: number = Number(this.xcomponentId.substring(ConfigData.WINDOW_PREFIX.length));
    if (this.xcomponentId.length > ConfigData.WINDOW_PREFIX.length && !Number.isNaN(id)) {
      for (let i = 0; i < WebAbility.MAXIMUM_NUM_OF_SLEEP_CYCLES; i++) {
        await this.sleep(WebAbility.SLEEP_INTERVAL_MS);
        let response = this.nativeContext.GetBrowserCloseResponse(id);
        if (this.appLifecycleAdapter?.getWebStatus() === WebStatus.kDestroy ||
          response === BrowserCloseResponse.kClosed || response === BrowserCloseResponse.kClosedAnyway) {
          break;
        }
        if (i === WebAbility.MAXIMUM_NUM_OF_SLEEP_CYCLES - 1) {
          LogUtil.error(TAG, `GetBrowserCloseResponse timeout after ${WebAbility.MAXIMUM_NUM_OF_SLEEP_CYCLES} cycles, widget_id: ${this.xcomponentId}`);
        }
      }
    }
    if (this.abilityManager?.getProxyCount() === 0) {
      for (let i = 0; i < WebAbility.MAXIMUM_NUM_OF_SLEEP_CYCLES; i++) {
        await this.sleep(WebAbility.SLEEP_INTERVAL_MS);
        let destroyed = this.nativeContext.BrowserDestroyed();
        if (this.appLifecycleAdapter?.getWebStatus() === WebStatus.kDestroy || destroyed) {
          break;
        }
        if (i === WebAbility.MAXIMUM_NUM_OF_SLEEP_CYCLES - 1) {
          LogUtil.error(TAG, `BrowserDestroyed timeout after ${WebAbility.MAXIMUM_NUM_OF_SLEEP_CYCLES} cycles`);
        }
      }
    }
    return;
  }

  private checkSingleInstance(): boolean {
    if (!CheckEmptyUtils.isEmpty(this.xcomponentId)) {
      return false;
    }
    this.openNewWindow(this.startUri, false);
    this.closeWindow();
    return true;
  }

  private openNewWindow(open_url: string, is_webapp: boolean) {
    this.nativeContext.ExecuteCommand(CommandType.kNewWindow, { url: open_url, is_webapp: is_webapp });
  }

  private onPadWindowStageCreate(windowClass: window.Window, storage: LocalStorage) {
    // During window initialization, it is not in full-screen state, so the input is false.
    // Here set the status bar avoidance and hides the navigation bar.
    this.updateAvoidAreaStatus(false);

    let avoidArea = windowClass.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
    let statusBarHeight = avoidArea.topRect.height;
    storage.setOrCreate('statusBarHeight', statusBarHeight);
 
    const context: Context = getContext(this);
    this.deviceInfoAdapter?.registerDeviceModeChange(context);
 
    windowClass.on('avoidAreaChange', (data) => {
      if (data.type !== window.AvoidAreaType.TYPE_SYSTEM) {
        return;
      }
 
      let statusBarHeight = data.area.topRect.height;
      storage.setOrCreate('statusBarHeight', statusBarHeight);
      LogUtil.info(TAG, 'Avoidarea changes,statusBarHeight:' + statusBarHeight);
 
      if(!this.deviceInfoAdapter?.isNormalWindowMode()) {
        return;
      }
 
      let prop = windowClass.getWindowProperties();
      //The current system has a timing issue where the drawableRect lags in updating during mode switching.
      //Here, when switching to normal mode, the drawableRect is set to 0 
      //to temporarily maintain normal performance until the issue is resolved.
      prop.drawableRect.height = prop.drawableRect.height + prop.drawableRect.top;
      prop.drawableRect.top = 0;

      let windowBound: window.Rect = {
        left: prop.windowRect.left + prop.drawableRect.left,
        top: prop.windowRect.top + prop.drawableRect.top + statusBarHeight,
        width: prop.drawableRect.width,
        height: prop.drawableRect.height - statusBarHeight,
      };
      this.nativeContext.OnWindowRectChange(this.xcomponentId, windowBound, 0);
    });
  }

  // fix(boot-min v1): 启动期主窗"异常最小化"兜底（见字段注释）。
  // 触发条件收敛得很窄：① 只在主窗；② 只在启动后 15s 内；③ 只在网页开屏就绪之前
  // （splashReady 为 false）—— 开屏完成后用户主动最小化不会被抢回来；最多拉回 2 次。
  private restoreBootMinimize(): void {
    if (this.xcomponentId !== ConfigData.DEFAULT_WINDOW_ID) {
      return;
    }
    if (this.bootGuardUntil === 0 || Date.now() > this.bootGuardUntil) {
      return;
    }
    if (this.bootGuardRestores >= WebAbility.BOOT_GUARD_MAX_RESTORE) {
      return;
    }
    if (AppStorage.get<boolean>('splashReady') === true) {
      return;
    }
    this.bootGuardRestores++;
    setTimeout(() => {
      try {
        const win = this.getWindow();
        if (win && win.isWindowShowing()) {
          return;
        }
        LogUtil.info(TAG, 'boot-guard: main window minimized during boot, restoring #' +
          this.bootGuardRestores);
        this.context.showAbility().catch((err: BusinessError) => {
          LogUtil.warn(TAG, 'boot-guard: showAbility failed: ' + JSON.stringify(err));
        });
      } catch (err) {
        LogUtil.warn(TAG, 'boot-guard: restore failed: ' + JSON.stringify(err));
      }
    }, 180);
  }

  // perf(n26-fix): 发一次 windowSizeChange 给 native 层——**只有这里读 getWindowProperties()**。
  // 原来这个读取在节流判断之前，每帧（120Hz 拖动时可达每秒上百次）都要走一次同步 IPC；
  // 而 drawableRect 在普通拖动过程中并不会变，读到的绝大多数是废数据。
  // 现在只在 leading 帧与 trailing 帧各读一次，几何语义与改前完全一致。
  private emitWindowSize(win: window.Window, size: window.Size): void {
    try {
      const prop = win.getWindowProperties();
      const windowBound: WindowBound = {
        left: prop.windowRect.left + prop.drawableRect.left,
        top: prop.windowRect.top + prop.drawableRect.top,
        width: size.width - prop.drawableRect.left - prop.drawableRect.left,
        height: size.height - prop.drawableRect.left - prop.drawableRect.top,
      };
      this.nativeContext.OnWindowSizeChange(this.xcomponentId, windowBound);
    } catch (err) {
      LogUtil.warn(TAG, 'windowSizeChange emit failed: ' + JSON.stringify(err));
    }
  }

  private needDarkMode(): boolean {
    let context = this.getWindowContext() as common.UIAbilityContext;
    let currentColorMode: ConfigurationConstant.ColorMode | undefined = context.config.colorMode;
    // fix(n19): 原 !currentColorMode 会把合法的 COLOR_MODE_DARK(枚举值 0)当 falsy,
    // 深色模式下每次都误报日志。改为显式判空。
    if (currentColorMode === undefined) {
      LogUtil.warn(TAG, 'Can not get current color mode from window: ' + this.xcomponentId);
    }
    return this.useDarkMode || currentColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  // feat(decor-theme v1): 应用三键颜色。
  // 取值优先级：AppStorage 里网页上报的值 > 系统深浅色(needDarkMode)。
  // 只在值变化时调用系统接口——定时器每秒都会进来一次。
  private applyDecorButtonColor(win: window.Window, winId: string): void {
    // fix(decor-theme v2): 整体兜住——系统接口不支持/取不到 context 时只降级，绝不冒泡。
    try {
      this.applyDecorButtonColorInner(win, winId);
    } catch (eAll) {
      LogUtil.warn(TAG, 'decor apply failed: ' + JSON.stringify(eAll));
    }
  }

  private applyDecorButtonColorInner(win: window.Window, winId: string): void {
    const isPadButtonSupported: boolean = deviceInfo.deviceType === 'tablet' && deviceInfo.sdkApiVersion >= 18;
    if (deviceInfo.deviceType !== '2in1' && !isPadButtonSupported) {
      return;
    }
    let dark: number = -1;
    try {
      const key: string = (winId === ConfigData.DEFAULT_WINDOW_ID) ?
        'biliDecorMainDark' : 'biliDecorPlayerDark';
      const v: number | undefined = AppStorage.get<number>(key);
      if (v === 0 || v === 1) {
        dark = v;
      }
    } catch (eGet) {
    }
    if (dark < 0) {
      // 网页还没上报（启动早期 / 媒体桥没起来）→ 退回系统色，至少不会全白
      try {
        dark = this.needDarkMode() ? 1 : 0;
      } catch (eNd) {
        dark = 0;
      }
    }
    // feat(decor-mini v1, 2026-11-06): 播放窗**小窗**时三键必须跟窗内其它按钮一样是白色。
    //   小窗是无边框迷你窗（深色标题条），若三键跟随主题（浅色主题 → 深色图标）几乎看不见。
    // fix(decor-mini v2): 判据从「窗口宽度」改为「系统三键区宽度」（日志实测小窗=100 / 正常=140）。
    // fix(decor-mini v3, 2026-11-06): v2 会**自激振荡** —— 把按钮隐藏后系统把 captionRect
    //   报成 `width=0`，下一拍就被判成"不是小窗" → 又把按钮显示回来 → 宽度回到 100 → 再隐藏，
    //   日志实测 1s 一轮的 hide/show 循环（21:11:28 hide → 29 show → 34 hide → 35 show …），
    //   肉眼就是"消失两秒又冒出来"。改成锁存：
    //   ① 只有 width>0（按钮可见、读数可信）时才更新判断；
    //   ② 退出小窗用窗口宽度识别：记下进小窗那一刻的宽度，之后明显变大(>1.4 倍)即算退出。
    //      1.4 与缩放/DPI 无关（实测小窗 1159px : 正常 2068px ≈ 1.78）。
    let winW: number = 0;
    try {
      winW = win.getWindowProperties().windowRect.width;
    } catch (eWR) {
    }
    // fix(decor-mini v4, 2026-11-06): 小窗判据改由**页面直接上报**（`.app_player.screen_mini`），
    //   不再从 captionRect 反推 —— v2/v3 都是在猜"这个窗口像不像小窗"，而页面自己最清楚。
    //   尺寸护栏保留：只有确实从更大尺寸缩下来才算（小窗 600vp，主窗/直播窗都远大于它），
    //   这样全局标志 mini=1 不会误伤同时存在的其它播放类窗口。
    let pageMini: number = -1;
    if (winId !== ConfigData.DEFAULT_WINDOW_ID) {
      try {
        const mv: number | undefined = AppStorage.get<number>('biliMiniMode');
        if (mv === 0 || mv === 1) {
          pageMini = mv;
        }
      } catch (ePm) {
      }
      if (winW > this.maxWinWidthPx) {
        this.maxWinWidthPx = winW;
      }
    }
    const shrunk: boolean = this.maxWinWidthPx <= 0 || winW < this.maxWinWidthPx * 0.8;
    const isMiniWin: boolean = (winId !== ConfigData.DEFAULT_WINDOW_ID) && pageMini === 1 && shrunk;
    if (isMiniWin) {
      dark = 1;
    }
    // feat(mini-ctrl v1/v2): 小窗时系统三键跟随播放控件显隐。
    //   页面侧观察 `.app_player--active/--deactive` → probe event=ctrlvis&v=0|1
    //   → AppStorage(biliMiniCtrl) → 这里下发。只对「两键」小窗生效。
    //   刚进小窗先强制显示一次，避免上一轮遗留的 0 让按钮一进来就是隐藏的。
    if (isMiniWin && !this.lastMiniWin) {
      try {
        AppStorage.setOrCreate('biliMiniCtrl', 1);
      } catch (eRst) {
      }
    }
    this.lastMiniWin = isMiniWin;
    let wantRest: boolean = true;
    if (isMiniWin) {
      try {
        const cv: number | undefined = AppStorage.get<number>('biliMiniCtrl');
        if (cv === 0) {
          wantRest = false;
        }
      } catch (eCv) {
      }
    }
    // fix(decor-mini v5, 2026-11-06): 三键是「最大化/最小化/关闭」三元组，必须整体比对。
    //   v3 只比"最小化/关闭 是否可见" —— 退出小窗时这个值仍是 true，于是不调系统接口，
    //   最大化按钮永远回不来（实测：小窗 → 正常播放窗后仍是两键，日志里再没出现 width=140）。
    const wantMax: boolean = !isMiniWin;
    const stateKey: string = (wantMax ? '1' : '0') + '/' + (wantRest ? '1' : '0');
    if (stateKey !== this.decorBtnState) {
      try {
        win.setWindowTitleButtonVisible(wantMax, wantRest, wantRest);
        this.decorBtnState = stateKey;
        LogUtil.info(TAG, 'decor btns ' + stateKey + ' (max/rest, win=' + winId +
          ', mini=' + isMiniWin + ')');
      } catch (eBtnVis) {
        LogUtil.warn(TAG, 'mini ctrl setWindowTitleButtonVisible failed: ' + JSON.stringify(eBtnVis));
      }
    }
    if (dark === this.decorDark) {
      return;
    }
    try {
      const buttonStyle: window.DecorButtonStyle = {
        colorMode: (dark === 1) ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
          ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
      };
      win.setDecorButtonStyle(buttonStyle);
      this.decorDark = dark;
      LogUtil.info(TAG, 'decor button -> ' + (dark === 1 ? 'dark' : 'light') + ' (win=' + winId + ')');
    } catch (exception) {
      LogUtil.warn(TAG, 'setDecorButtonStyle failed: ' + JSON.stringify(exception));
    }
  }
};
