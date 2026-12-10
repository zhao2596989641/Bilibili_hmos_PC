// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import UIAbility from '@ohos.app.ability.UIAbility';
import LogUtil from '../utils/LogUtil';
import window from '@ohos.window';
import Want from '@ohos.app.ability.Want';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import JsBindingUtils from '../utils/JsBindingUtils';
import { ChangeEventType, NativeContext, WindowPreferences } from '../interface/CommonInterface';
import { CommandType, ConfigData, ContextType } from '../common/Constants';
import CheckEmptyUtils from '../utils/CheckEmptyUtils';
import { WebProxy } from '../interface/WebProxy';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { WebAbilityStage } from '../application/WebAbilityStage';
import { deviceInfo } from '@kit.BasicServicesKit'
import { DeviceInfoAdapter } from '../adapter/DeviceInfoAdapter';

const TAG: string = 'WebBaseAbility';

export class WebBaseAbility extends UIAbility implements WebProxy {
  protected xcomponentId: string = '';
  protected startUri: string = '';
  protected windowStage: window.WindowStage | undefined = undefined;
  protected nativeContext: NativeContext =
    JsBindingUtils.getNativeContext(ContextType.kMainProcess);
  protected hideTitleBar: boolean = ! (deviceInfo.deviceType == 'tablet');
  protected originWindowId: number = -1;
  protected useDarkMode: boolean = false;
  protected appId: string = '';
  protected deviceModeChangeEvent: ChangeEventType | undefined = undefined;
  public deviceInfoAdapter: DeviceInfoAdapter | undefined = undefined;

  // Electron
  protected electronRelaunchArgs: string[] = [];
  protected minimizable: boolean = !this.hideTitleBar;
  protected maximizable: boolean = !this.hideTitleBar;
  protected closable: boolean = !this.hideTitleBar;
  protected alwaysOntop: boolean = false;
  protected resizable: boolean = true;
  protected isModal: boolean = false;
  protected isPanel: boolean = false;

  private initParameters(want: Want) {
    if (want && want.parameters) {
      if (want.parameters['xcomponentId'] !== undefined) {
        this.xcomponentId = want.parameters['xcomponentId'] as string;
      }
      if (want.parameters["useDarkMode"] !== undefined) {
        this.useDarkMode = want.parameters['useDarkMode'] as boolean;
      }
      if (want.parameters["hideTitleBar"] !== undefined) {
        this.hideTitleBar = want.parameters['hideTitleBar'] as boolean;
      }
      if (want.parameters['minimizable'] !== undefined) {
        this.minimizable = want.parameters['minimizable'] as boolean;
      }
      if (want.parameters['maximizable'] !== undefined) {
        this.maximizable = want.parameters['maximizable'] as boolean;
      }
      if (want.parameters['closable'] !== undefined) {
        this.closable = want.parameters['closable'] as boolean;
      }
      if (want.parameters['isPanel'] !== undefined) {
        this.isPanel = want.parameters['isPanel'] as boolean;
      }
      if (want.parameters["electronRelaunchArgs"] !== undefined) {
        (want.parameters["electronRelaunchArgs"] as string[]).forEach((arg: string) => {
          this.electronRelaunchArgs.push(arg);
        });
        LogUtil.info(TAG, 'electronRelaunchArgs = ' + JSON.stringify(this.electronRelaunchArgs));
      }
      if (want.parameters["appId"] !== undefined) {
        this.appId = want.parameters['appId'] as string;
      }
      if (want.parameters["webappWindow"] !== undefined && want.parameters["webappWindow"] !== '') {
        this.appId = "--app-id=" + want.parameters['webappWindow'] as string;
      }
    }

    if (want["uri"]) {
      let storePath = want['uri'] as string;
      // convert storage path to uri
      this.startUri = storePath.replace("file://docs/", "file:///");
    }
  }

  // fix(so-migrate v4, 2026-12-10): 新运行时（CPF v34.8.6）在支持同层渲染的设备上，
  // libadapter 会走 NodeHandleXComponentImpl 路径，要求 ArkTS 侧加载 pages/NodeHandleWindow
  // 并在 aboutToAppear 里 addNodeContent + OnAbilityStartedCB 注册 NodeContent。
  // 原实现永远返回 pages/Index（普通 XComponent），导致：
  //   libadapter 按 NodeHandle 回调 -> NodeContent 为空 ->
  //   std::__libcpp_verbose_abort -> SIGABRT
  //   （崩溃转储：NodeHandleXComponentImpl::OnSurfaceCreated+172 -> XComponentManager::OnWidgetAvailable）
  // 对齐新包：按 IsSupportNodeHandleFeature() 动态选择。
  protected getContentPath(): string {
    try {
      if (this.nativeContext.IsSupportNodeHandleFeature()) {
        return 'pages/NodeHandleWindow';
      }
    } catch (e) {
      LogUtil.warn(TAG, 'IsSupportNodeHandleFeature failed: ' + JSON.stringify(e));
    }
    return 'pages/Index';
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam) {
    this.initParameters(want);

    if (CheckEmptyUtils.isEmpty(this.xcomponentId)) {
      LogUtil.info(TAG, 'onCreate, Allocate xcomponent id');
      if (want.parameters?.openInNewWindow) {
        this.xcomponentId = WebAbilityStage.X_COMPONENT_ID;
        return;
      }
      let widgetId = this.nativeContext.ExecuteCommand(CommandType.kGetWidget, {}).widget_Id;
      this.xcomponentId = ConfigData.WINDOW_PREFIX + widgetId;
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage) {
    this.windowStage = windowStage;
    this.originWindowId = windowStage?.getMainWindowSync().getWindowProperties().id;
  }

  // implements WebProxy interface
  getWindowStage(): window.WindowStage | undefined {
    return this.windowStage;
  }

  getWindow(): window.Window | undefined {
    return this.windowStage?.getMainWindowSync();
  }

  getWindowContext(): common.Context {
    return this.context;
  }

  getWindowId(): string {
    return this.xcomponentId;
  }

  getOriginWindowId(): number {
    return this.originWindowId;
  }

  closeWindow() {
    this.context.terminateSelf()
      .then(() => {
        LogUtil.info(TAG, 'terminate Self id: ' + this.getWindowId());
      })
      .catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to terminate Self: ' + JSON.stringify(err));
      });
  }

  setWindowTitle(title: string) {
    this.context.setMissionLabel(title)
      .catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to set title: ' + JSON.stringify(err));
      });
  }

  createSubWindow(name: string): Promise<window.Window> {
    return new Promise<window.Window>((resolve, reject) => {
      if (!this.windowStage) {
        reject('Failed to get windowStage');
        return;
      }
      this.windowStage.createSubWindow(name)
        .then((data: window.Window) => {
          resolve(data);
        }).catch((error: BusinessError) => {
        reject(error);
      })
    });
  }

  isUIAbility(): boolean {
    return true;
  }

  public setDeviceModeChangeEvent(deviceModeChangeEvent: ChangeEventType | undefined) {
    let windowClass = this.getWindow();
    if(this.deviceInfoAdapter?.isFreeWindowsMode() && deviceInfo.deviceType === 'tablet'){
      // fix(pad-crash-5): setWindowTitleButtonVisible 声明会抛 801（平板普通模式不支持）。
      // 本方法在「自由多窗 ↔ 平板模式」切换时会被调用，正好是主人复现崩溃的路径之一；
      // 未捕获的 801 会直接杀进程，这里必须兜住。
      try {
        windowClass?.setWindowTitleButtonVisible(false, false, false);
      } catch (eBtn) {
        LogUtil.warn(TAG, 'setWindowTitleButtonVisible failed: ' + JSON.stringify(eBtn));
      }
      try {
        windowClass?.setSpecificSystemBarEnabled('status', false).then(() => {
          LogUtil.info(TAG, 'setDeviceModeChangeEvent -> is isFreeWindowsMode and device is tablet.');
        }).catch((err: BusinessError) => {
          LogUtil.error(TAG, `Failed to set the status bar to be invisible. Code is ${err.code}, message is ${err.message}`);
        });
      } catch (eBar) {
        LogUtil.warn(TAG, 'setSpecificSystemBarEnabled failed: ' + JSON.stringify(eBar));
      }
    }

    this.deviceModeChangeEvent = deviceModeChangeEvent;
  }

  getWindowPreferences(): WindowPreferences {
    return {
      hideTitleBar: this.hideTitleBar,
      maximizable: this.maximizable,
      minimizable: this.minimizable,
      closable: this.closable
    };
  }

  setWindowPreferences(preferences: WindowPreferences) {
    this.hideTitleBar = preferences.hideTitleBar;
    this.maximizable = preferences.maximizable;
    this.minimizable = preferences.minimizable;
    this.closable = preferences.closable;
  }

  public updateAvoidAreaStatus(isFullScreen: boolean) {
    let windowClass = this.getWindow();

    // fix(pad-crash-6): 三个系统栏接口都走 Promise，但同样可能在调用瞬间同步抛错
    // （401/1300002）。同步抛在 Promise 链外，.catch 接不住 → 未捕获异常 → 进程被杀。
    // 逐个 try/catch 兜底：系统栏设置失败只影响观感，绝不能影响存活。
    try {
      // Set window to full screen.
      windowClass?.setWindowLayoutFullScreen(true).then(() => {
        LogUtil.info(TAG, 'Succeeded in setting the window layout to full-screen mode.');
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'Failed to set the window layout to full-screen mode. Cause:' + JSON.stringify(err));
      });
    } catch (eLayout) {
      LogUtil.warn(TAG, 'setWindowLayoutFullScreen threw: ' + JSON.stringify(eLayout));
    }

    try {
      // Hide the navigation bar here.
      windowClass?.setSpecificSystemBarEnabled('navigationIndicator', false).then(() => {
        LogUtil.info(TAG, 'Succeeded in setting the navigation indicator to be invisible.');
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, `Failed to set the navigation indicator to be invisible. Code is ${err.code}, message is ${err.message}`);
      });
    } catch (eNav) {
      LogUtil.warn(TAG, 'hide navigationIndicator threw: ' + JSON.stringify(eNav));
    }

    // The top status bar is set up to be hidden when in full-screen mode and displayed when maximized.
    // sfaucet fix: when in normal tablet mode, should be true
    if(!this.deviceInfoAdapter?.isFreeWindowsMode() && deviceInfo.deviceType === 'tablet'){
      isFullScreen = true;
    }
    try {
      windowClass?.setSpecificSystemBarEnabled('status', !isFullScreen).then(() => {
        LogUtil.info(TAG, 'Succeeded in setting the status bar to be invisible.');
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, `Failed to set the status bar to be invisible. Code is ${err.code}, message is ${err.message}`);
      });
    } catch (eStatus) {
      LogUtil.warn(TAG, 'set status bar visible threw: ' + JSON.stringify(eStatus));
    }
  }
};
