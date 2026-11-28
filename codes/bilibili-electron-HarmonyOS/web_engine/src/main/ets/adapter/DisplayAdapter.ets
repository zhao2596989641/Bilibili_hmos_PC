// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { inject, injectable } from 'inversify';
import { BusinessError } from '@ohos.base';
import display from '@ohos.display';
import { BaseAdapter } from '../common/BaseAdapter';
import LogUtil from '../utils/LogUtil';
import LogMethod from '../common/LogDecorator';
import { ContextAdapter } from './ContextAdapter';
import { common } from '@kit.AbilityKit';

export interface CompleteDisplay {
  id: number;
  baseDisplay: display.Display | undefined;
  availArea: display.Rect | undefined;
}

@injectable()
export class DisplayAdapter extends BaseAdapter {
  private static TAG: string = 'DisplayAdapter';
  private static VIRTUAL_ID: number = 1000;
  private fontSizeScale: number = 1.0;
  private ctxAdapter: ContextAdapter;
  private hasInit: boolean = false;
  // fix(cppcrash-1): 切后台时内核处理 display change 事件会 SIGTRAP 崩溃
  // (faultlog 实证: leaves foreground → DisplayAdapter.onChangeCallback →
  //  libelectron.so SIGTRAP)。后台期间挂起上报并缓存事件,回前台补报。
  private suspended: boolean = false;
  private pendingChangeIds: Set<number> = new Set<number>();
  // fix(m13-display): 防止 display 监听重复注册的幂等标志
  private isDisplayMonitored: boolean = false;
  private static invalidDisplay: CompleteDisplay = {
    id: -1,
    baseDisplay: undefined,
    availArea: undefined,
  };

  constructor(@inject(ContextAdapter) ctxAdapter: ContextAdapter) {
    super();
    this.ctxAdapter = ctxAdapter;
  }

  override init() {
    let activeContext = this.ctxAdapter.getActiveContext() as common.UIAbilityContext ||
                        this.ctxAdapter.getActiveContext() as common.UIExtensionContext;
    if (!activeContext) {
      return;
    }
    if (activeContext.config.fontSizeScale !== undefined) {
      this.fontSizeScale = activeContext.config.fontSizeScale;
    }
  }

  @LogMethod
  getPrimaryDisplay(callback: (completeDisplay: CompleteDisplay) => void) { 
    try {
      let displayClass: display.Display = display.getPrimaryDisplaySync();
      displayClass.getAvailableArea().then((availArea) => {
        let completeDisplay: CompleteDisplay = {
          id: displayClass.id,
          baseDisplay: displayClass,
          availArea: availArea,
        }
        LogUtil.info(DisplayAdapter.TAG,
          'getPrimaryDisplay, displayId: ' + displayClass.id +
          ', AvailArea.width: ' + availArea.width + ', height: '+ availArea.height);
        callback(completeDisplay);
      }).catch((err: BusinessError) => {
        LogUtil.error(DisplayAdapter.TAG, `Failed to get the available area in this display.
          Code: ${err.code}, message: ${err.message}`);
        callback(DisplayAdapter.invalidDisplay);
      })
    } catch (exception) {
      LogUtil.error(DisplayAdapter.TAG,
        'Failed to obtain the default display object. Code: ' + JSON.stringify(exception));
      callback(DisplayAdapter.invalidDisplay);
    }
  }
 
  @LogMethod
  getALLDisplays(callback: (completeDisplays: Array<CompleteDisplay>,
                            length: number) => void) {
    try {
      display.getAllDisplays((err: BusinessError, baseDisplays: Array<display.Display>) => {
        const errCode: number = err.code;
        if (errCode) {
          LogUtil.error(DisplayAdapter.TAG,
            'Failed to obtain all the display objects. Code: ' + JSON.stringify(err));
          callback([], 0);
          return;
        }
 
        Promise.all(baseDisplays.map(baseDisplay => baseDisplay.getAvailableArea()))
          .then(availAreas => {
            let completeDisplays: Array<CompleteDisplay> =
              baseDisplays.map((baseDisplay, index) => ({
                id: baseDisplay.id,
                baseDisplay: baseDisplay,
                availArea: availAreas[index] }
              ) as CompleteDisplay);
            for (let i = 0; i < completeDisplays.length; i++) {
              LogUtil.info(DisplayAdapter.TAG,
                'getAllDisplays, displayId: ' + completeDisplays[i].id +
                ', AvailArea.width: ' +completeDisplays[i].availArea?.width +
                ', height:'+ completeDisplays[i].availArea?.height);
            }
            callback(completeDisplays, completeDisplays.length);
          })
          .catch((err: BusinessError) => {
            LogUtil.error(DisplayAdapter.TAG, `Failed to get the available area in all displays.
              Code: ${err.code}, message: ${err.message}`);
            callback([], 0);
          });
      });
    } catch (exception) {
      callback([], 0);
      LogUtil.error(DisplayAdapter.TAG,
        'Failed to obtain all the display object. Code: ' + JSON.stringify(exception));
    }
  }

  // fix(cppcrash-1): 由 WebAbility.onBackground/onForeground 驱动。
  // 切后台挂起 display 事件上报(内核后台处理会崩); 回前台补报缓存的 change 事件。
  suspendEvents(): void {
    this.suspended = true;
    LogUtil.info(DisplayAdapter.TAG, 'display events suspended (background)');
  }

  resumeEvents(): void {
    if (!this.suspended) {
      return;
    }
    this.suspended = false;
    const pending = Array.from(this.pendingChangeIds);
    this.pendingChangeIds.clear();
    LogUtil.info(DisplayAdapter.TAG, 'display events resumed, replay ' + pending.length + ' change events');
    for (const id of pending) {
      try {
        this.nativeContext.OnDisplayChangeCallback("change", id);
      } catch (exception) {
        LogUtil.error(DisplayAdapter.TAG, 'replay change event fail: ' + JSON.stringify(exception));
      }
    }
  }

  @LogMethod
  registerDisplayMonitor() {
    // fix(m13-display): 原无幂等保护,重复调用导致事件双倍投递。
    if (this.isDisplayMonitored) {
      return;
    }
    try {
      display.on("add", this.onAddCallback);
      display.on("remove", this.onRemoveCallback);
      display.on("change", this.onChangeCallback);
      this.isDisplayMonitored = true;
    } catch (exception) {
      LogUtil.error(DisplayAdapter.TAG, 'Failed to register callback. Code: ' + JSON.stringify(exception));
    }
  }

  private checkVirtualId(displayId: number) : boolean {
    if(displayId >= DisplayAdapter.VIRTUAL_ID){
        return true;
    }
    return false;
  }

  private onAddCallback = (data: number) => {
    try {
      if (this.checkVirtualId(data)) {
        LogUtil.warn(DisplayAdapter.TAG, JSON.stringify(data) + ' is a virtual display in onAddCallback');
        return;
      }
      // fix(cppcrash-1): 后台挂起期间不上报(仅 change 事件缓存补报)
      if (this.suspended) {
        LogUtil.info(DisplayAdapter.TAG, 'add event deferred (suspended), id=' + data);
        return;
      }
      this.nativeContext.OnDisplayChangeCallback("add", data);
    } catch (exception) {
      LogUtil.error(DisplayAdapter.TAG, 'Add event callback fail. Code: ' + JSON.stringify(exception));
    }
  }

  private onRemoveCallback = (data: number) => {
    try {
      if (this.checkVirtualId(data)) {
        LogUtil.warn(DisplayAdapter.TAG, JSON.stringify(data) + ' is a virtual display in onRemoveCallback');
        return;
      }
      // fix(cppcrash-1): 后台挂起期间不上报(仅 change 事件缓存补报)
      if (this.suspended) {
        LogUtil.info(DisplayAdapter.TAG, 'remove event deferred (suspended), id=' + data);
        return;
      }
      this.nativeContext.OnDisplayChangeCallback("remove", data);
    } catch (exception) {
      LogUtil.error(DisplayAdapter.TAG, 'remove event callback fail. Code: ' + JSON.stringify(exception));
    }
  }

  private onChangeCallback = (data: number) => {
    try {
      if (this.checkVirtualId(data)) {
        LogUtil.warn(DisplayAdapter.TAG, JSON.stringify(data) + ' is a virtual display in onChangeCallback');
        return;
      }
      // fix(cppcrash-1): 后台挂起期间缓存,回前台补报
      if (this.suspended) {
        this.pendingChangeIds.add(data);
        LogUtil.info(DisplayAdapter.TAG, 'change event deferred (suspended), id=' + data);
        return;
      }
      this.nativeContext.OnDisplayChangeCallback("change", data);
    } catch (exception) {
      LogUtil.error(DisplayAdapter.TAG, 'Change event callback fail. Code: ' + JSON.stringify(exception));
    }
  }

  @LogMethod
  getFontSizeScale(): number {
    if (!this.hasInit) {
      this.init();
      this.hasInit = true;
    }
    return this.fontSizeScale;
  }

  onSystemFontSizeChange(fontSizeZoom: number = 1.0) {
    this.fontSizeScale = fontSizeZoom;
    this.nativeContext.OnFontSizeChangeCallback(fontSizeZoom);
  }
}
