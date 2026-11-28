// feat(quickbar): 快捷栏（底部 Dock）应用图标显示**当前视频观看进度**。
// 官方能力：Desktop Extension Kit / quickBarManager，起始 API 26（HarmonyOS 7）。
// 权限：ohos.permission.SET_ABILITY_INSTANCE_INFO（normal / system_grant，模块里早已声明）。
//
// 硬约束（官方文档）：
//   setProgressValue(context, completed, total)
//     completed ∈ [0, 100] 且 <= total；total ∈ (0, 100] —— **只能按整数百分比**，
//     不能直接塞秒数。长视频 1% 可能要几十秒才动一格，这是 API 限制，不是实现问题。
//   错误码 1020210010 快捷栏图标不存在 / 1020210011 调用太频繁（所以要节流）。
//
// ⚠️ 2026-11-06 首版编译失败教训：quickBarManager 是 **namespace**，
//    ArkTS 有 arkts-no-ns-as-obj 禁令，不能 `as ESObject` 动态调用。
//    HMS SDK 里有完整类型声明，直接静态调用即可。

import { quickBarManager } from '@kit.DeskTopExtensionKit';
import common from '@ohos.app.ability.common';
import LogUtil from '../utils/LogUtil';

const TAG: string = 'quickBar';
// 进度推送最小间隔：官方有"调用太频繁"错误码，2s 一次足够顺滑
const PUSH_MIN_GAP_MS: number = 2000;
// fix(quickbar-reap): 判「播放窗还在不在」只认**页面心跳**，不认媒体状态。
//
// 为什么不能用媒体状态：media-bridge 的位置类上报是「播放中 5s / **暂停 30s**」一次，
// 上一版按暂停 75s 判失效 → 关闭播放窗后进度条要挂 75 秒才消失（2026-11-06 主人反馈）。
//
// 为什么 pagehide 靠不住：实测 `kind='gone'` 全库 0 条、`onWebDestroy` 0 条 ——
// 关播放窗时 libelectron 是**直接销毁 webview**，不走浏览器标准关闭流程，
// 网页的 pagehide / beforeunload 根本不触发，`reportGone()` 永远不会跑。
//
// 可靠的只有 pageTick：preload 里 1s 轮询、**变化或有 5s 心跳**必发 `/share/page`，
// 且与视频是否在播完全无关。窗口没了 → 心跳立刻断。
// 12s = 容忍连续丢 2 次心跳；tick 2s → 关窗后最迟约 14s 消失。
const HEARTBEAT_ALIVE_MS: number = 12000;
const TICK_MS: number = 2000;

export class QuickBarProgress {
  private static ctx: common.Context | undefined = undefined;
  private static inited: boolean = false;
  private static supported: boolean = false;
  private static visible: boolean = false;
  private static lastPct: number = -1;
  private static lastPlaying: boolean = false;
  private static lastPushAt: number = 0;
  private static lastReportAt: number = 0;
  // fix(quickbar-reap): 最后一次收到**该播放窗页面心跳**（/share/page）的时间
  private static lastHeartbeatAt: number = 0;
  private static timer: number = -1;
  // fix(quickbar-resurrect): 最近一次「播放窗被关掉」的时间，用于挡住关窗瞬间的残留上报。
  private static closedAt: number = 0;
  private static errLogged: boolean = false;

  // 启动时探测一次能力（不同系统版本/机型可能不支持，不支持就静默降级）
  static init(ctx: common.Context): void {
    if (QuickBarProgress.inited) {
      return;
    }
    QuickBarProgress.inited = true;
    QuickBarProgress.ctx = ctx;
    try {
      quickBarManager.isQuickBarCapabilitySupported(ctx).then((ok: boolean) => {
        QuickBarProgress.supported = ok === true;
        LogUtil.info(TAG, 'quick bar supported: ' + QuickBarProgress.supported);
        if (QuickBarProgress.supported) {
          QuickBarProgress.startTicker();
        }
      }).catch((e: Error) => {
        LogUtil.warn(TAG, 'isQuickBarCapabilitySupported failed: ' + JSON.stringify(e));
      });
    } catch (err) {
      LogUtil.warn(TAG, 'quick bar module unavailable: ' + JSON.stringify(err));
    }
  }

  // 每次媒体桥上报状态时调用（已在「非主窗壳页」分支内，不会拿到 hover 预览 video）
  static update(positionSec: number, durationSec: number, playing: boolean): void {
    if (!QuickBarProgress.supported) {
      return;
    }
    const ctx: common.Context | undefined = QuickBarProgress.ctx;
    if (ctx === undefined) {
      return;
    }
    QuickBarProgress.lastReportAt = Date.now();
    // 媒体状态本身也是"窗口还活着"的证据（播放中 5s 一条），一并刷新心跳时间
    QuickBarProgress.lastHeartbeatAt = QuickBarProgress.lastReportAt;
    if (durationSec <= 0 || positionSec < 0) {
      QuickBarProgress.hide('no duration');
      return;
    }
    const ratio: number = positionSec / durationSec;
    let pct: number = Math.round((ratio > 1 ? 1 : ratio) * 100);
    if (pct < 0) {
      pct = 0;
    }
    if (pct > 100) {
      pct = 100;
    }
    const stateChanged: boolean = (playing !== QuickBarProgress.lastPlaying) ||
      !QuickBarProgress.visible;
    // fix(quickbar-resurrect v1, 2026-11-06): 关掉播放窗后，进度条会"消失一会儿又冒出来"。
    //   根因：上面的 stateChanged 把「当前不可见」也算成一次变化，于是**任何**一条残留上报
    //   都会重新点亮；而关窗时页面被 pause，正好会补发一条 playing=false 的媒体状态。
    //   → 不在显示中时，只允许"确实在播"的上报点亮；刚关窗的 1.5s 内一律忽略（挡竞态残留）。
    //   暂停中（visible=true）不受影响，仍然正常更新/保持 PAUSED。
    if (!QuickBarProgress.visible) {
      if (!playing) {
        return;
      }
      if (Date.now() - QuickBarProgress.closedAt < 1500) {
        return;
      }
    }
    if (!stateChanged && pct === QuickBarProgress.lastPct) {
      return;
    }
    if (!stateChanged && Date.now() - QuickBarProgress.lastPushAt < PUSH_MIN_GAP_MS) {
      return;
    }
    try {
      if (stateChanged) {
        const st: quickBarManager.ProgressState = playing
          ? quickBarManager.ProgressState.NORMAL
          : quickBarManager.ProgressState.PAUSED;
        quickBarManager.setProgressState(ctx, st).then(() => {
        }).catch((e: Error) => {
          QuickBarProgress.logErrOnce('setProgressState', e);
        });
        QuickBarProgress.visible = true;
        QuickBarProgress.lastPlaying = playing;
      }
      QuickBarProgress.lastPct = pct;
      QuickBarProgress.lastPushAt = Date.now();
      quickBarManager.setProgressValue(ctx, pct, 100).then(() => {
      }).catch((e: Error) => {
        QuickBarProgress.logErrOnce('setProgressValue', e);
      });
    } catch (err) {
      QuickBarProgress.logErrOnce('update', err as Error);
    }
  }

  // fix(quickbar-reap): 播放窗的页面心跳（preload pageTick 每 5s 一条 /share/page）。
  // 这是判断「播放窗还在不在」的主信号 —— 暂停多久都照发，关窗立刻断。
  // 只在**进度条正在显示**时才有意义，没显示时不用记（避免无谓开销）。
  static keepAlive(): void {
    QuickBarProgress.lastHeartbeatAt = Date.now();
  }

  // feat(quickbar-v2): 播放窗被关闭 → 立即回收。
  // ⚠️ 实测这条路**走不到**（关窗时 libelectron 直接销毁 webview，pagehide 不触发），
  // 保留是为了兜住万一将来触发；真正生效的是 ticker 里的心跳超时判定。
  static onPlayerClosed(): void {
    if (!QuickBarProgress.visible) {
      return;
    }
    QuickBarProgress.hide('player closed');
  }

  // 撤掉进度条（NO_PROGRESS = 0）。只在确实显示过的时候调用，避免无谓的系统调用。
  private static hide(reason: string): void {
    if (!QuickBarProgress.supported || !QuickBarProgress.visible) {
      return;
    }
    const ctx: common.Context | undefined = QuickBarProgress.ctx;
    if (ctx === undefined) {
      return;
    }
    if (reason.indexOf('player closed') === 0) {
      QuickBarProgress.closedAt = Date.now();
    }
    QuickBarProgress.visible = false;
    QuickBarProgress.lastPct = -1;
    QuickBarProgress.lastPlaying = false;
    try {
      quickBarManager.setProgressState(ctx, quickBarManager.ProgressState.NO_PROGRESS).then(() => {
        LogUtil.info(TAG, 'progress cleared (' + reason + ')');
      }).catch((e: Error) => {
        QuickBarProgress.logErrOnce('clear', e);
      });
    } catch (err) {
      QuickBarProgress.logErrOnce('clear', err as Error);
    }
  }

  private static startTicker(): void {
    if (QuickBarProgress.timer !== -1) {
      return;
    }
    QuickBarProgress.timer = setInterval(() => {
      if (!QuickBarProgress.visible) {
        return;
      }
      // fix(quickbar-reap): 只认页面心跳（5s 一次，与是否播放无关）。
      // 媒体状态暂停时要 30s 才来一条，拿它判活会把暂停误判成关窗。
      const idle: number = Date.now() - QuickBarProgress.lastHeartbeatAt;
      if (idle > HEARTBEAT_ALIVE_MS) {
        QuickBarProgress.hide('no heartbeat ' + idle + 'ms');
      }
    }, TICK_MS);
  }

  // 错误只打第一条（"调用太频繁"会连续刷屏，日志里留个证据就够）
  private static logErrOnce(where: string, e: Error): void {
    if (QuickBarProgress.errLogged) {
      return;
    }
    QuickBarProgress.errLogged = true;
    LogUtil.warn(TAG, where + ' failed (subsequent suppressed): ' + JSON.stringify(e));
  }
}
