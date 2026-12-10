// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// fix(so-migrate v1, 2026-12-10): 换 CPF-Electron v34.8.6 运行时（Chromium 132.0.6834.161，
// 与旧包同内核）后，NativeContext 删除了 runOtherProcessType，改为 runArkProcess
// (entryParams, fdsFrom, fdsTo)。这是本次迁移**唯一的接口破坏性变更**，
// 其余 43 个方法签名全部未变（已逐项 diff 验证）。
// 本文件实现直接对齐新包 ohos_hap/web_engine/.../process/WebChildProcess.ets。

import { ChildProcess, ChildProcessArgs } from '@kit.AbilityKit';
import { ContextType } from '../common/Constants';
import { NativeContext } from '../interface/CommonInterface';
import JsBindingUtils from '../utils/JsBindingUtils';
import LogUtil from '../utils/LogUtil';

export class WebChildProcess extends ChildProcess {
  private nativeContext: NativeContext = JsBindingUtils.getNativeContext(ContextType.kRenderProcess);

  onStart(args?: ChildProcessArgs): void {
    LogUtil.info("childProcess", "WebChildProcess onStart, args: " + JSON.stringify(args));
    const entryParams = args?.entryParams || '';
    const fd_mappings = args?.fds || {};
    const fdsId: number[] = [];
    const fds: number[] = [];
    const keys: string[] = Object.keys(fd_mappings);
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i];
      fdsId.push(parseInt(key));
      fds.push(fd_mappings[key]);
    }
    this.nativeContext.runArkProcess(entryParams, fdsId, fds);
  }
}
