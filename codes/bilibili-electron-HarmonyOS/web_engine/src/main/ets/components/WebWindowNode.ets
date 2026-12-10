// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { CmdArgsHelper } from '../utils/CmdArgsHelper';
import { NativeContext, WindowBound } from '../interface/CommonInterface';
import lazy { DragDropAdapter } from '../adapter/DragDropAdapter';
import LogUtil from '../utils/LogUtil';
import { ConfigData, ContextType, PanAction } from '../common/Constants';
import Inject from '../common/InjectModule';
import JsBindingUtils from '../utils/JsBindingUtils';
import { MultiInputAdapter } from '../adapter/MultiInputAdapter';
import { typeNode as TypedNode, NodeController, FrameNode } from '@ohos.arkui.node';
import { DragParamManager } from '../common/DragParamManager';
import { window } from '@kit.ArkUI';

interface ComponentConfig {
  moduleName: string,
  xComponentId: string,
  uri: string,
  nativeContext: NativeContext,
  window?: window.Window
}

const TAG: string = 'WebWindowNode';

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

  constructor(config: ComponentConfig) {
    super();
    this.config = config;
  }

  private initialWidthVp(uiContext: UIContext): Length {
    try {
      const prop = this.config.window?.getWindowProperties();
      const w = prop?.windowRect.width;
      if (w && w > 0) {
        return uiContext.px2vp(w);
      }
    } catch (e) {
      LogUtil.warn(TAG, 'initial width read failed: ' + JSON.stringify(e));
    }
    return '100%';
  }

  private initialHeightVp(uiContext: UIContext): Length {
    try {
      const prop = this.config.window?.getWindowProperties();
      const h = prop?.windowRect.height;
      if (h && h > 0) {
        return uiContext.px2vp(h);
      }
    } catch (e) {
      LogUtil.warn(TAG, 'initial height read failed: ' + JSON.stringify(e));
    }
    return '100%';
  }

  makeNode(uiContext: UIContext): FrameNode | null {
    let node = new FrameNode(uiContext);
    this.xComponent = TypedNode.createNode(uiContext, "XComponent", {
      type: XComponentType.SURFACE,
      controller: this.xComponentController
    })
    this.xComponent.initialize(
      {
        id: this.config.moduleName,
        type: XComponentType.SURFACE,
        controller: this.xComponentController,
        libraryname: "adapter"
      });
    this.xComponent.attribute
      .defaultFocus(true)
      .focusable(true)
      .focusOnTouch(true)
      .backgroundColor(Color.Transparent)
      .renderFit(RenderFit.TOP_LEFT)
      // fix(bug-b4): 播放窗口(browser3 等)为独立 ability,其窗口布局在窗口事件监听
      // 注册之前就已完成,windowSizeChange 被错过,native surface 卡死在初始 0×0
      // → 黑屏(音频正常,视频画面画不出来)。XComponent 原先无任何尺寸约束,
      // 布局尺寸天生 0×0。此处显式设置尺寸(优先取当前窗口内容区尺寸 px→vp,
      // 窗口属性不可用时回退 100%),使 surface 初始即非 0。
      .width(this.initialWidthVp(uiContext))
      .height(this.initialHeightVp(uiContext))
      .onLoad(() => {
        LogUtil.info(TAG, 'onLoad xComponentId:' + this.config.xComponentId);
        this.setDefaultBounds();
        let vec_args = this.buildArgs();
        this.config.nativeContext.runBrowser(vec_args);
      })
    node.appendChild(this.xComponent);
    return node;
  }

  private setDefaultBounds() {
    if (this.config.xComponentId !== ConfigData.DEFAULT_WINDOW_ID) {
      return;
    }

    let prop = this.config.window?.getWindowProperties();
    if (prop) {
      let windowRect: WindowBound = {
        left: prop.windowRect.left,
        top: prop.windowRect.top,
        width: prop.windowRect.width,
        height: prop.windowRect.height
      }

      let drawableRect: WindowBound = {
        left: prop.drawableRect.left,
        top: prop.drawableRect.top,
        width: prop.drawableRect.width,
        height: prop.drawableRect.height
      }

      let displayId = prop.displayId ?? ConfigData.INVALID_DISPLAY_ID;
      this.config.nativeContext.OnWindowInitSize(windowRect, drawableRect, displayId);
    }
  }

  // fix(so-migrate v2, 2026-12-10): argv[0] 必须是程序名，见 WebWindow.buildArgs 说明。
  private buildArgs(): string[] {
    let default_uri = '';
    if (this.config.uri.length !== 0) {
      default_uri = this.config.uri;
    }
    let vec_args = CmdArgsHelper.buildArgs(default_uri);
    CmdArgsHelper.preProcessArgs(vec_args);
    return vec_args;
  }
}

@Component
export struct WebWindowNode {
  @LocalStorageLink('xcomponentId') xComponentId: string = '';
  @LocalStorageLink('startUri') startUri: string = '';
  @LocalStorageLink('window') window: window.Window | undefined = undefined;
  private XCOMPONENT_NAME: string = 'xcomponent';
  private MODULE_NAME: string = this.xComponentId + ':' + this.XCOMPONENT_NAME;
  private dragDropAdapter: DragDropAdapter = Inject.get(DragDropAdapter);
  private nativeContext: NativeContext = JsBindingUtils.getNativeContext(ContextType.kMainProcess);
  private multiInputAdapter: MultiInputAdapter = Inject.get(MultiInputAdapter);
  private dragParamManager = Inject.get(DragParamManager);

  private windowNodeController: WindowNodeController =
    new WindowNodeController({
      moduleName: this.MODULE_NAME,
      xComponentId: this.xComponentId,
      uri: this.startUri,
      nativeContext: this.nativeContext,
      window: this.window
    });

  aboutToAppear() {
    this.dragParamManager.addDragContextData({
      id: this.xComponentId,
      uiContext: this.getUIContext(),
    });
    LogUtil.info(TAG, 'aboutToAppear xComponentId' + this.xComponentId);
  }

  aboutToDisappear(): void {
    this.dragParamManager.removeDragContextData(this.xComponentId);
    LogUtil.info(TAG, 'aboutToDisappear xComponentId' + this.xComponentId);
  }

  build() {
    // fix(bug-b4): 占位容器显式撑满父布局,保证 makeNode 返回的节点树有非 0 布局约束。
    NodeContainer(this.windowNodeController)
      .width('100%')
      .height('100%')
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
      .onDragEnter((event?: DragEvent) => {
        this.dragDropAdapter.dragEnterData(this.xComponentId, (event as DragEvent).getSummary());
      })
      .onDragMove((event?: DragEvent) => {
        let windowX = event?.getWindowX();
        let windowY = event?.getWindowY();
        windowX = vp2px(windowX);
        windowY = vp2px(windowY);
        this.dragDropAdapter.dragMove(this.xComponentId, windowX, windowY);
      })
      .onDragLeave(() => {
        this.dragDropAdapter.dragLeave(this.xComponentId);
      })
      .onDrop((event?: DragEvent) => {
        if (!event) {
          LogUtil.error(TAG, 'OhosDrag WebWindow DragDrop onDrop event is null');
          return;
        }
        let dragData: UnifiedData = (event as DragEvent).getData() as UnifiedData;
        this.dragDropAdapter.dropData(this.xComponentId, dragData);
      })
      .id(this.MODULE_NAME)
  }
}
