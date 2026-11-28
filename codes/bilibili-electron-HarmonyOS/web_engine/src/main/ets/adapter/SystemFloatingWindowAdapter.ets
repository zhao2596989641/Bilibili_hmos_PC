// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { inject, injectable } from 'inversify';
import { BusinessError } from '@ohos.base';
import { deviceInfo } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { BaseWindowAdapter } from '../common/BaseWindowAdapter';
import LogUtil from '../utils/LogUtil';
import { AbilityManager } from '../common/AbilityManager';
import LogMethod from '../common/LogDecorator';
import { NewWindowParam, WindowBound, WindowType } from '../interface/CommonInterface';
import lazy { SystemFloatingWindowManager } from '../common/SystemFloatingWindowManager';
import lazy { ContextAdapter } from './ContextAdapter';
import { common } from '@kit.AbilityKit';
import { WindowStyle, IStyleData, IUpdateStyle } from '../common/WindowStyle';

const TAG: string = 'SystemFloatingWindowWindow';

@injectable()
export class SystemFloatingWindowAdapter extends BaseWindowAdapter {
  private abilityManager: AbilityManager;
  private systemFloatingWindowManager: SystemFloatingWindowManager;
  // perf(n27): windowSizeChange 节流状态(见 onWindowCreated 内的注册处)。
  // perf(n27-fix): pending 只存 size(不再存算好的 WindowBound)——见 emitFloatingSize 的注释。
  private sizeThrottleTimer: number = -1;
  private sizeThrottlePending: window.Size | undefined = undefined;
  // fix(pipparent-v2): startWindowMoving 的去抖(Chromium 会按鼠标移动逐次调用)
  private lastMoveAt: number = 0;
  private lastMoveLogAt: number = 0;

  constructor(
    @inject(ContextAdapter) ctxAdapter: ContextAdapter,
    @inject(AbilityManager) abilityManager: AbilityManager,
    @inject(SystemFloatingWindowManager) systemFloatingWindowManager: SystemFloatingWindowManager,
  ) {
    super(ctxAdapter);
    this.abilityManager = abilityManager;
    this.systemFloatingWindowManager = systemFloatingWindowManager;
  }

  @LogMethod
  createWindow(param: NewWindowParam) {
    // fix(pipparent-v1): 系统浮窗(画中画/小窗)的 parent_id 实测指向**新窗口自身**——
    //   2026-11-04 日志: 点直播页「小窗」→ `getProxy failed, proxyId: browser7 not found`
    //   → `Failed to get active context`，本函数直接 return，于是窗口永远建不出来，
    //   Chromium 侧只剩 `XComponentManager::CreateWindow browser7 timeout` +
    //   `SystemFloatingWindow.SetBounds failed`，页面却已进入"以画中画模式播放"。
    //   兜底: 改用当前活动窗口的 Context —— 浮窗总是由当时的焦点窗口发起请求。
    let activeContext = this.abilityManager.getProxy(param.parent_id)?.getWindowContext();
    if (!activeContext) {
      activeContext = this.ctxAdapter.getActiveContext();
      LogUtil.info(TAG, 'pipparent: parent "' + param.parent_id + '" 无对应窗口, 改用活动窗口 Context');
    }
    if (!activeContext) {
      LogUtil.warn(TAG, 'Failed to get active context');
      return;
    }

    let bounds: WindowBound = {
      left: param.bounds.left,
      top: param.bounds.top,
      width: param.bounds.width,
      height: param.bounds.height,
    };
    const out_bounds = this.adjustBounds(bounds);
    let config: window.Configuration = {
      name: param.window_id,
      windowType: window.WindowType.TYPE_FLOAT,
      ctx: activeContext,
      decorEnabled: true
    };
    if (param.display_id !== -1) {
      config.displayId = param.display_id;
    }
    window.createWindow(config, (err: BusinessError, data) => {
      if (err.code) {
        LogUtil.error(TAG, 'Failed to create window. Cause: ' + JSON.stringify(err));
        return;
      }
      // fix(pipparent-v1): 建窗成功留一条可检索日志（验收/排障都用得上）
      LogUtil.info(TAG, 'pipparent: floating window created, name=' + param.window_id +
        ', bounds=' + out_bounds.left + ',' + out_bounds.top + ' ' +
        out_bounds.width + 'x' + out_bounds.height);
      // fix(pipparent-v2): 打开"拖边缩放"。此前只开了 startMoving(可拖动)，浮窗默认没有
      //   缩放热区 → 主人反馈"小窗不能调整大小"。setWindowLimits 在浮窗上直接报
      //   1300004(Unauthorized: 只有 main/sub window 支持) 所以走拖拽缩放这条路。
      try {
        data.setResizeByDragEnabled(true).then(() => {
          LogUtil.info(TAG, 'pipparent: resizeByDrag enabled');
        }).catch((err: BusinessError) => {
          LogUtil.warn(TAG, 'pipparent: setResizeByDragEnabled failed: ' + JSON.stringify(err));
        });
      } catch (eResize) {
        LogUtil.warn(TAG, 'pipparent: setResizeByDragEnabled throw: ' + JSON.stringify(eResize));
      }

      try {
        data.moveWindowTo(out_bounds.left, out_bounds.top)
          .then(() => {
            data.resize(out_bounds.width, out_bounds.height)
              .catch((err: BusinessError) => {
                LogUtil.error(TAG, 'Failed to change the window size. Cause:' + JSON.stringify(err));
              });
          }).catch((err: BusinessError) => {
          LogUtil.error(TAG, 'Failed to move the window. Cause:' + JSON.stringify(err));
        });
      } catch (exception) {
        LogUtil.error(TAG, 'move the window exception. Cause:' + JSON.stringify(exception));
      }

      try {
        // perf(n27): 同 n26,浮动窗拖动/缩放时对高频 windowSizeChange 做
        // leading+trailing 节流(16ms),减少 IPC + 同步 native 调用次数。
        // perf(n27-fix): getWindowProperties() 是同步 IPC,原来每帧都读;
        //   现在只在 leading / trailing 真正要发的那一帧读(几何语义不变)。
        data.on('windowSizeChange', (size) => {
          if (this.sizeThrottleTimer === -1) {
            this.emitFloatingSize(data, param.window_id, size);
            this.sizeThrottleTimer = setTimeout(() => {
              this.sizeThrottleTimer = -1;
              if (this.sizeThrottlePending !== undefined) {
                const pending = this.sizeThrottlePending;
                this.sizeThrottlePending = undefined;
                this.emitFloatingSize(data, param.window_id, pending);
              }
            }, 16);
          } else {
            this.sizeThrottlePending = size;
          }
        });
      } catch (exception) {
        LogUtil.error(TAG,'Failed to enable the listener for window size changes. Cause: ' + JSON.stringify(exception));
      }

      try {
        data.on("windowRectChange", (option) => {
          this.nativeContext.OnWindowRectChange(param.window_id, option.rect, option.reason.valueOf());
        });
      } catch (exception) {
        LogUtil.error(TAG,'Failed to enable the listener for window rect changes. Cause: ' + JSON.stringify(exception));
      }

      try {
        data.on('windowEvent', (type) => {
          this.nativeContext.OnWindowEvent(param.window_id, type.valueOf());
        });
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to register callback. Cause: ' + JSON.stringify(exception));
      }

      try {
        data.on("windowVisibilityChange", (visible) => {
          this.nativeContext.OnWindowVisibilityChange(param.window_id, visible);
        });
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to register callback. Cause: ' + JSON.stringify(exception));
      }

      try {
        // fix(m1): 原此处有两段逐字相同的 displayIdChange 注册(复制粘贴错误),
        // 导致每次显示器切换事件双倍投递给 native,已删除重复的第二段。
        data.on('displayIdChange', (displayId) => {
          this.nativeContext.OnWindowDisplayIdChange(param.window_id, displayId);
        });
      } catch (exception) {
        LogUtil.error(TAG, `register displayIdChange listener fail, xcomponentId:${param.window_id},
                      exception: ${JSON.stringify(exception)}`);
      }

      let windowClass = data;
      this.cacheWindow(param.parent_id, param.window_id, windowClass);

      let startUri: string = ''
      const para: Record<string, string | IUpdateStyle> = {
        'xcomponentId': param.window_id,
        'startUri': startUri,
        'updateStyle': {
          'registerUpdateStyleFunction': WindowStyle.registerUpdateStyleFunction,
          'removeUpdateStyleFunction': WindowStyle.removeUpdateStyleFunction
        }
      };
      let storage: LocalStorage = new LocalStorage(para);
      windowClass.loadContent("pages/Index", storage, (err, data) => {
        let errCode: number = err.code;
        if (errCode) {
          LogUtil.error(TAG, 'Failed to load the content. Cause:' + JSON.stringify(err));
          return;
        }
        if (deviceInfo.sdkApiVersion >= 15) {
          this.nativeContext.RegisterWindowEventFilter(windowClass.getWindowProperties().id);
        }
      })
    });
  }

  @LogMethod
  closeWindow(id: number) {
    let mainWindowId = this.systemFloatingWindowManager.getMainWindowId(id);
    if (mainWindowId) {
      // fix(n21): destroyWindow 的 rejection 原无人处理(同文件 showWindow 均有 catch)。
      this.systemFloatingWindowManager.getWindow(id)?.destroyWindow().catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to destroy floating window: ' + JSON.stringify(err));
      });
      this.systemFloatingWindowManager.removeSystemFloatingWindow(mainWindowId, id);
    }
  }

  @LogMethod
  showWindow(id: number) {
    let windowClass = this.systemFloatingWindowManager.getWindow(id);
    let promise = windowClass?.showWindow();
    promise?.then(() => {
        LogUtil.info(TAG, 'Succeeded in showing the window.');
    }).catch((err: BusinessError) => {
        LogUtil.error(TAG, `Failed to show the window. Cause code: ${err.code}, message: ${err.message}`);
    });
  }

    @LogMethod
  hideWindow(id: number) {
    let windowClass = this.systemFloatingWindowManager.getWindow(id);
    let promise = windowClass?.minimize();
    promise?.then(() => {
        LogUtil.info(TAG, 'Succeeded in hiding the window.');
    }).catch((err: BusinessError) => {
        LogUtil.error(TAG, `Failed to hide the window. Cause code: ${err.code}, message: ${err.message}`);
    });
  }

  @LogMethod
  setBounds(id: number,
            bounds: WindowBound,
            onCompleted: (ret: boolean) => void) {
    let windowClass = this.systemFloatingWindowManager.getWindow(id);
    if (!windowClass) {
      onCompleted(false);
      LogUtil.error(TAG, 'Failed to obtain the main window.');
      return;
    }

    const windowProp = windowClass?.getWindowProperties();
    let xComBorder: number = windowProp?.drawableRect.left || 0;
    let xComTop: number = windowProp?.drawableRect.top || 0;
    bounds.left -= xComBorder;
    bounds.top -= xComTop;
    bounds.width = bounds.width + xComBorder + xComBorder;
    bounds.height = bounds.height + xComBorder + xComTop;

    try {
      windowClass.moveWindowTo(bounds.left, bounds.top)
        .then(() => {
          windowClass?.resize(bounds.width, bounds.height)
            .then(() => {
              onCompleted(true);
            }).catch((err: BusinessError) => {
            onCompleted(false);
            LogUtil.error(TAG, 'Failed to change the window size. Cause:' + JSON.stringify(err));
          });
        }).catch((err: BusinessError) => {
        onCompleted(false);
        LogUtil.error(TAG, 'Failed to move the window. Cause:' + JSON.stringify(err));
      });
    } catch (exception) {
      onCompleted(false);
      LogUtil.error(TAG, 'move the window exception. Cause:' + JSON.stringify(exception));
    }
  }

  @LogMethod
  setWindowLimits(minWidth: number,
                  minHeight: number,
                  maxWidth: number,
                  maxHeight: number,
                  id: number) {
    let windowClass = this.systemFloatingWindowManager.getWindow(id);
    const windowProp = windowClass?.getWindowProperties();
    let xComBorder: number = windowProp?.drawableRect.left || 0;
    let xComTop: number = windowProp?.drawableRect.top || 0;

    try {
      let windowLimits: window.WindowLimits = {
        minWidth: minWidth === 0 ? minWidth : minWidth + xComBorder + xComBorder,
        minHeight: minHeight === 0 ? minHeight : minHeight + xComTop + xComBorder,
        maxWidth: maxWidth === 0 ? maxWidth : maxWidth + xComBorder + xComBorder,
        maxHeight: maxHeight === 0 ? maxHeight : maxHeight + xComTop + xComBorder,
      };
      windowClass?.setWindowLimits(windowLimits)
        .catch((err: BusinessError) => {
          LogUtil.error(TAG, 'Failed to change the window limits. Cause: ' + JSON.stringify(err));
        });
    } catch (exception) {
      LogUtil.error(TAG, 'change the window limits exception. Cause:' + JSON.stringify(exception));
    }
  }

  @LogMethod
  startWindowMoving(id: number) {
    // fix(pipparent-v2): Chromium 在拖动过程中会**每个鼠标移动事件**都调一次 StartMoving，
    //   实测一次拖动 90+ 次调用、全部 1300001(Repeated operation)——徒增 IPC 与 hilog 噪声。
    //   这里 300ms 内只放行一次（首次成功后系统已进入拖动，后续调用本就是空转）。
    const now: number = Date.now();
    if (now - this.lastMoveAt < 300) {
      return;
    }
    this.lastMoveAt = now;
    let window = this.systemFloatingWindowManager.getWindow(id);
    window?.startMoving().then(() => {
    }).catch((err: BusinessError) => {
      if (now - this.lastMoveLogAt > 2000) {
        this.lastMoveLogAt = now;
        LogUtil.error(TAG, `startWindowMoving fail, error info: ${JSON.stringify(err)}`);
      }
    });
  }

  @LogMethod
  getOriginWindowId(windowId?: number): number {
    // fix(n25): 参数可选需判 undefined,原 !windowId 会把合法的 0 号 id 当未传。
    if (windowId === undefined) {
      return -1;
    }
    try {
      let window = this.systemFloatingWindowManager.getWindow(windowId);
      if (window) {
        return window.getWindowProperties().id;
      }
    } catch (err) {
      let message = (err as BusinessError).message;
      LogUtil.error(TAG, `getOriginWindowId failed, windowId:${windowId}, message:: ${message}`);
    }
    return -1;
  }

  private adjustBounds(bounds: WindowBound): WindowBound {
    let out_bounds = bounds;
    let mainWindow = this.ctxAdapter.getActiveProxy().getWindow();
    if (!mainWindow) {
      return out_bounds;
    }
    const windowProp = mainWindow?.getWindowProperties();
    let xComBorder: number = windowProp?.drawableRect.left || 0;
    let xComTop: number = windowProp?.drawableRect.top || 0;
    out_bounds.left -= xComBorder;
    out_bounds.top -= xComTop;
    out_bounds.width += xComBorder + xComBorder;
    out_bounds.height += xComBorder + xComTop;
    return out_bounds;
  }

  // perf(n27-fix): 发一次 windowSizeChange 给 native 层——**只有这里读 getWindowProperties()**。
  // 原来这个读取在节流判断之前，拖动时每帧一次同步 IPC；现在只在 leading/trailing 帧各读一次，
  // 几何语义与改前完全一致（drawableRect 在拖动过程中本身不变）。
  private emitFloatingSize(win: window.Window, windowId: string, size: window.Size): void {
    try {
      const windowProp = win.getWindowProperties();
      const windowBound: WindowBound = {
        left: windowProp.windowRect.left + windowProp.drawableRect.left,
        top: windowProp.windowRect.top + windowProp.drawableRect.top,
        width: size.width - windowProp.drawableRect.left - windowProp.drawableRect.left,
        height: size.height - windowProp.drawableRect.top - windowProp.drawableRect.top,
      };
      this.nativeContext.OnWindowSizeChange(windowId, windowBound);
    } catch (err) {
      LogUtil.warn(TAG, 'windowSizeChange emit failed: ' + JSON.stringify(err));
    }
  }

  private cacheWindow(parentId: string, windowId: string, windowClass: window.Window) {
    let mainWindowId = this.abilityManager.getProxy(parentId)?.getWindowId();
    if (mainWindowId === undefined || mainWindowId === '') {
      // fix(pipparent-v1): 同 createWindow —— parent_id 可能指向浮窗自身(不存在)，
      // 拿不到注册键时退到当前活动窗口，否则本浮窗不进 SystemFloatingWindowManager，
      // 后续 SetBounds / Close / getOriginWindowId 全部"找不到窗口"。
      mainWindowId = this.ctxAdapter.getActiveProxy().getWindowId();
    }
    if (mainWindowId === undefined || mainWindowId === '') {
      LogUtil.warn(TAG, 'cacheWindow: no parent window id, floating window not registered');
      return;
    }
    super.initialize(windowId, windowClass);
    this.abilityManager.addProxy(this);
    this.systemFloatingWindowManager.addSystemFloatingWindow(mainWindowId, {
      "id": windowId,
      "window": windowClass
    });
  }
};
