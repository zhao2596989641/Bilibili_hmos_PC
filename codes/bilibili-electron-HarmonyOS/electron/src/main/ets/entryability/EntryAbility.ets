// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import window from '@ohos.window';
import Want from '@ohos.app.ability.Want';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import { Configuration } from '@ohos.app.ability.Configuration';

import { WebAbility, ContinuationShareAdapter, QuickBarTasks, QB_PARAM_ACTION } from 'web_engine';

export default class EntryAbility extends WebAbility {
  onConfigurationUpdate(config: Configuration) {
    super.onConfigurationUpdate(config);
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam) {
    super.onCreate(want, launchParam);
    // feat(quickbar-task): 注册 Dock 图标右键菜单（Jump List）。
    // 只在这里注册 —— MediaSessionAdapter 不反向依赖它，避免两模块循环引用。
    try {
      QuickBarTasks.init(this.context);
    } catch (e) {
      console.warn('[quickBarTask] init failed: ' + JSON.stringify(e));
    }
    // 冷启动也可能带着任务项动作（应用没在跑时点 Jump List 走的是 onCreate 而非 onNewWant）
    this.consumeQuickBarWant(want);
  }

  // feat(quickbar-task): 点击 Dock 右键任务项 → 系统拉起本 Ability 并带 want.parameters。
  // 动作值见 QuickBarTasks 里的 QB_ACTION_*。
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam) {
    super.onNewWant(want, launchParam);
    this.consumeQuickBarWant(want);
  }

  private consumeQuickBarWant(want: Want): void {
    try {
      const p = want.parameters;
      if (p === undefined || p === null) {
        return;
      }
      const action = p[QB_PARAM_ACTION];
      if (action !== undefined && action !== null) {
        QuickBarTasks.handleAction(String(action));
      }
    } catch (e) {
      console.warn('[quickBarTask] consume want failed: ' + JSON.stringify(e));
    }
  }

  // feat(share): 应用接续——源端保存"当前视频链接/标题"供跨端恢复。
  // 目标端=手机端哔哩哔哩(yylx.danmaku.bili, 见 module.json5 continueBundleName);
  // 链接经 ContinuationShareAdapter 静态方法构造(URL 提取 BV 号 → 标准链接; 标题搜索兜底)。
  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    try {
      const link = ContinuationShareAdapter.buildCurrentVideoLink();
      const title = ContinuationShareAdapter.readCurTitleStatic();
      // url/data 双字段: data 为官方 FAQ 案例使用的通用字段名, url 为语义直读字段
      wantParam['url'] = link;
      wantParam['data'] = link;
      if (title.length > 0) {
        wantParam['title'] = title;
      }
      console.info('[share] onContinue ok: ' + link.substring(0, 120));
      return AbilityConstant.OnContinueResult.AGREE;
    } catch (err) {
      console.error('[share] onContinue failed: ' + JSON.stringify(err));
      return AbilityConstant.OnContinueResult.REJECT;
    }
  }

  async onPrepareToTerminateAsync(): Promise<boolean> {
    return await super.onPrepareToTerminateAsync();
  }

  async onDestroy(): Promise<void> {
    await super.onDestroy();
  }

  onWindowStageCreate(windowStage: window.WindowStage) {
    super.onWindowStageCreate(windowStage);
  }

  onWindowStageDestroy() {
    super.onWindowStageDestroy();
  }

  onForeground() {
    super.onForeground();
  }

  onBackground() {
    super.onBackground();
  }
};
