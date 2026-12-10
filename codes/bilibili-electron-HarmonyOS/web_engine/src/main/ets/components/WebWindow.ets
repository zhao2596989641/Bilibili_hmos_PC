// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { NativeContext, WindowBound } from '../interface/CommonInterface';
import { AbilityManager } from '../common/AbilityManager';
import lazy { DragDropAdapter } from '../adapter/DragDropAdapter';
import LogUtil from '../utils/LogUtil';
import { ConfigData, ContextType, PanAction } from '../common/Constants';
import Inject from '../common/InjectModule';
import JsBindingUtils from '../utils/JsBindingUtils';
import { MultiInputAdapter } from '../adapter/MultiInputAdapter';
import { DragParamManager } from '../common/DragParamManager';
import { window } from '@kit.ArkUI';

import { CmdArgsHelper } from '../utils/CmdArgsHelper';
import { CommandType } from '../common/Constants';
import { IMessageBoxParams } from '../adapter/DialogAdapter';
import { MessageBox } from '../components/MessageBox';
import { typeNode as TypedNode, NodeController, FrameNode } from '@ohos.arkui.node';

import { DeviceInfoAdapter } from '../adapter/DeviceInfoAdapter';
import { NativeThemeAdapter } from '../adapter/NativeThemeAdapter'

const TAG: string = 'WindowXComponentController';

interface ComponentConfig {
  moduleName: string,
  xComponentId: string,
  uri: string,
  nativeContext: NativeContext,
  window?: window.Window,
  electronRelaunchArgs: string[],
  // fix(splash-v5): XComponent 空白期(表面首帧前)底色——原先 Color.Transparent
  // 使该窗口期透出合成器默认白, 是"resize 后黑→白闪"的最后来源之一。
  darkTheme?: boolean
}

class WindowXComponentController extends XComponentController {
  onSurfaceCreated(surfaceId: string): void {
    LogUtil.info(TAG, `onSurfaceCreated surfaceId: ${surfaceId}`);
  }
  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    LogUtil.info(TAG, `onSurfaceChanged surfaceId: ${surfaceId}, rect: ${JSON.stringify(rect)}`);
  }
  onSurfaceDestroyed(surfaceId: string): void {
    LogUtil.info(TAG, `onSurfaceDestroyed surfaceId: ${surfaceId}`);
  }
}

class WindowNodeController extends NodeController {
  private xComponentController: XComponentController = new WindowXComponentController();
  private xComponent: TypedNode.XComponent | undefined = undefined;
  private config: ComponentConfig;
  private deviceInfoAdapter: DeviceInfoAdapter | undefined = undefined;

  constructor(config: ComponentConfig) {
    super();
    this.config = config;
    this.deviceInfoAdapter = Inject.get(DeviceInfoAdapter);
  }

  makeNode(uiContext: UIContext): FrameNode | null {
    let node = new FrameNode(uiContext);
    this.xComponent = TypedNode.createNode(uiContext, "XComponent", {
      type: XComponentType.SURFACE,
      controller: this.xComponentController
    })
    this.xComponent.initialize({ id: this.config.moduleName, type: XComponentType.SURFACE, controller: this.xComponentController, libraryname: "adapter"});
    let xcAttr: XComponentAttribute = this.xComponent.attribute
      .defaultFocus(true)
      .focusable(true)
      .focusOnTouch(true)
      // fix(splash-v5): 空白期底色与主题一致(原 Color.Transparent → 透出白)
      .backgroundColor(this.config.darkTheme ? '#FF17181A' : '#FFFFFFFF')
      .renderFit(RenderFit.TOP_LEFT);
    // 说明（2026-10-17 HDR 结案）：本工程内**不再有任何 HDR 相关代码**。
    // 结论：Chromium 的合成输出是 8bit SDR，真 HDR 需要内核输出 10bit PQ/HLG，架构上无解；
    // 详见 .workbuddy/memory/topics/HDR-结案报告-2026-10-17.md（勿再尝试，已判死）。
    xcAttr
      .onLoad(() => {
        this.setDefaultBounds();
        let vec_args = this.buildArgs();
        this.config.nativeContext.runBrowser(vec_args);
        if (this.config.uri)
          this.config.nativeContext.ExecuteCommand(CommandType.kNewWindow, { url: this.config.uri, is_sync: true });
      })
    node.appendChild(this.xComponent);
    return node;
  }

  private setDefaultBounds() {
    if (this.config.xComponentId !== ConfigData.DEFAULT_WINDOW_ID)
      return;
    let prop = this.config.window?.getWindowProperties();
    if (prop) {
      let windowRect: WindowBound = {
        left: prop.windowRect.left,
        top: prop.windowRect.top,
        width: prop.windowRect.width,
        height: prop.windowRect.height
      }

      let statusBarHeight = 0;
      if (this.deviceInfoAdapter?.isNormalWindowMode() && this.config.window) {
        statusBarHeight = this.config.window.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height;
      }
      let drawableRect: WindowBound = {
        left: prop.drawableRect.left,
        top: prop.drawableRect.top + statusBarHeight,
        width: prop.drawableRect.width,
        height: prop.drawableRect.height - statusBarHeight
      }

      let displayId = prop.displayId ?? ConfigData.INVALID_DISPLAY_ID;
      this.config.nativeContext.OnWindowInitSize(windowRect, drawableRect, displayId);
    }

    let state = this.config.window?.getWindowStatus();
    if (state) {
      this.config.nativeContext.OnWindowInitState(state);
    }
  }

  // fix(so-migrate v2, 2026-12-10): 换 CPF v34.8.6 后，libadapter 的 RunBrowser 会把
  // vec_args 交给 CommandLine::Split -> BuildArgcArgv，**argv[0] 必须是程序名**，
  // 否则 --bundle-installation-dir 被当成程序名，后续所有 switch 解析错位 =>
  // PathService::Get(DIR_ASSETS) 失败 => icu_util.cc(228) Invalid file descriptor => SIGTRAP。
  // 因此改用新包的 CmdArgsHelper.buildArgs："electron" + 默认开关 + resDir + uri。
  private buildArgs(): string[] {
    let vec_args = CmdArgsHelper.buildArgs(this.config.uri || '', this.config.electronRelaunchArgs);
    CmdArgsHelper.preProcessArgs(vec_args);
    return vec_args;
  }
}

@Component
export struct WebWindow {
  private static TAG: string = 'WebWindow';
  @LocalStorageLink('xcomponentId') xComponentId: string = '';
  @LocalStorageLink('startUri') startUri: string = '';
  @LocalStorageLink('appId') appId: string = '';
  @LocalStorageLink('window') window: window.Window | undefined = undefined;
  @LocalStorageLink('electronRelaunchArgs') electronRelaunchArgs: string[] = [];
  @LocalStorageLink('statusBarHeight') statusBarHeight: number = 0;
  @LocalStorageLink('useDarkMode') useDarkMode: boolean = false;
  private XCOMPONENT_NAME: string = 'xcomponent';
  private MODULE_NAME: string = this.xComponentId + ':' + this.XCOMPONENT_NAME;
  private dragDropAdapter: DragDropAdapter = Inject.get(DragDropAdapter);
  private multiInputAdapter: MultiInputAdapter = Inject.get(MultiInputAdapter);
  private abilityManager = Inject.get(AbilityManager);
  private dragParamManager = Inject.get(DragParamManager);
  private nativeContext: NativeContext = JsBindingUtils.getNativeContext(ContextType.kMainProcess);
  @State private bgColor: Color | string =
    this.useDarkMode ? NativeThemeAdapter.DARK_BACKGROUND_COLOR : NativeThemeAdapter.LIGHT_BACKGROUND_COLOR;

  @State private messageBoxParams: IMessageBoxParams = {
    messageBoxSettings: undefined,
    icon: undefined,
    callback: () => {}
  };
  // fix(m3b): 每次设置新的弹窗参数时递增序号,驱动 MessageBox 重置按钮防连点状态
  @State private messageBoxSeq: number = 0;
  private windowNodeController: WindowNodeController = new WindowNodeController({
    moduleName: this.MODULE_NAME,
    xComponentId: this.xComponentId,
    uri: this.startUri,
    nativeContext: this.nativeContext,
    window: this.window,
    electronRelaunchArgs: this.electronRelaunchArgs,
    darkTheme: this.useDarkMode
  });

  private dialogController: CustomDialogController = new CustomDialogController({
    builder: MessageBox({
      title: this.messageBoxParams.messageBoxSettings?.title,
      message: this.messageBoxParams.messageBoxSettings?.message,
      detail: this.messageBoxParams.messageBoxSettings?.detail,
      buttons: this.messageBoxParams.messageBoxSettings?.buttons,
      checkboxLabel: this.messageBoxParams.messageBoxSettings?.checkbox_label,
      checkboxChecked: this.messageBoxParams.messageBoxSettings?.checkbox_checked,
      icon: this.messageBoxParams?.icon,
      callback: this.messageBoxParams.callback,
      dialogSeq: this.messageBoxSeq
    }),
    cancel: () => {},
    autoCancel: false,
    alignment: DialogAlignment.Center,
    customStyle: false,
  })

  setMessageBoxParams() {
    const that = this;
    return (messageBoxParams: IMessageBoxParams) => {
      that.messageBoxParams = messageBoxParams;
      that.messageBoxSeq = that.messageBoxSeq + 1;
    }
  }

  aboutToAppear(): void {
    this.dragParamManager.addDragContextData({
      id: this.xComponentId,
      uiContext: this.getUIContext(),
    });
    this.abilityManager.addMessageBox({
      id: this.xComponentId,
      setMessageBoxParams: this.setMessageBoxParams(),
      dialogController: this.dialogController
    });
  }

  aboutToDisappear(): void {
    this.dragParamManager.removeDragContextData(this.xComponentId);
    // fix(m2): 原代码只移除拖拽上下文,不移除 messageBox 注册,
    // 窗口反复创建/销毁后 messageBoxList 持有已销毁窗口的 dialogController
    // 与回调(泄漏,且可能把消息框路由到死窗口)。
    this.abilityManager.removeMessageBox(this.xComponentId);
  }

  build() {
    NodeContainer(this.windowNodeController)
      // fix(splash-v3): 接入主题底色(原 bgColor 状态被定义但从未使用)。
      // XComponent(surface) 首帧就绪前为透明/空白,窗口层会露出 Index 页面色或
      // 合成器默认白——深色系统下曾出现"resize 后白屏(m/d 屏")。此处以主题色兜底,
      // 与 startWindow/Index/S1 的 #17181a(深)/#FFFFFF(浅) 全链路一致。
      .backgroundColor(this.bgColor)
      .gesture(
        PanGesture({ direction: PanDirection.Vertical | PanDirection.Horizontal, distance: 1 })
          .onActionStart((event: GestureEvent) => {
            this.multiInputAdapter.OnPanEvent(PanAction.kStart, this.xComponentId, event);
          })
          .onActionUpdate((event: GestureEvent) => {
            this.multiInputAdapter.OnPanEvent(PanAction.kUpdate, this.xComponentId, event);
          })
          .onActionEnd((event: GestureEvent) => {
            this.multiInputAdapter.OnPanEvent(PanAction.kEnd, this.xComponentId, event);
          })
          .onActionCancel(() => {
            this.multiInputAdapter.OnPanEvent(PanAction.kCancel, this.xComponentId, undefined);
          })
      )
      .gesture(
        PinchGesture()
          .onActionStart((event: GestureEvent) => {
            this.multiInputAdapter.OnPinchEvent("start", this.xComponentId, event);
          })
          .onActionUpdate((event: GestureEvent) => {
            this.multiInputAdapter.OnPinchEvent("update", this.xComponentId, event);
          })
          .onActionEnd((event: GestureEvent) => {
            this.multiInputAdapter.OnPinchEvent("end", this.xComponentId, event);
          })
      )
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 2})
            .onAction(() => {})
        )
      )
      .onDragEnter((event?: DragEvent) => {
        LogUtil.info(WebWindow.TAG, 'OhosDrag WebWindow onDragEnter xComponentId:' + this.xComponentId);
        this.dragDropAdapter.dragEnterData(this.xComponentId, (event as DragEvent).getSummary());
      })
      .onDragMove((event?: DragEvent) => {
        let windowX = event?.getWindowX();
        let windowY = event?.getWindowY();
        windowX = vp2px(windowX);
        windowY = vp2px(windowY);
        this.dragDropAdapter.dragMove(this.xComponentId,
                                      windowX,
                                      windowY - this.statusBarHeight);
      })
      .onDragLeave(() => {
        LogUtil.info(WebWindow.TAG, 'OhosDrag WebWindow onDragLeave xComponentId:' + this.xComponentId);
        this.dragDropAdapter.dragLeave(this.xComponentId);
      })
      .onDrop((event?: DragEvent) => {
        if (!event) {
          LogUtil.error(WebWindow.TAG, 'OhosDrag WebWindow DragDrop onDrop event is null');
          return;
        }
        LogUtil.info(WebWindow.TAG, 'OhosDrag WebWindow onDrop xComponentId:' + this.xComponentId);
        let dragData: UnifiedData = (event as DragEvent).getData() as UnifiedData;
        this.dragDropAdapter.dropData(this.xComponentId, dragData);
      })
      .id(this.MODULE_NAME)
  }
}
