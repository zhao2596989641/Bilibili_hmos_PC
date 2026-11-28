// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// feat(share): 碰一碰/隔空传送分享适配器——把"当前视频"以 B 站链接分享到手机端,
// 对端系统按 App Linking 自动拉起哔哩哔哩客户端(yylx.danmaku.bili), 直达播放页。
//   · 碰一碰(手机轻碰 PC 屏幕): harmonyShare.on('knockShare', {windowId}, cb)  (PC/2in1 形态, API 26)
//   · 隔空传送(一抓一放):       harmonyShare.on('gesturesShare', {windowId}, cb)
//   · 回调后须在 3 秒内 sharableTarget.share(SharedData), 否则超时失败。
//   · 链接来源(AppStorage, 由 MediaSessionAdapter 从媒体桥上报中缓存):
//       1) mediaCurUrl 含 BV 号 → https://www.bilibili.com/video/<bvid>(精准直达)
//       2) mediaCurUrl 本身是 B 站域名链接 → 直接使用
//       3) mediaCurTitle → 搜索链接(兜底)         4) 首页(最终兜底)
//   · 官方约束(参考): 双端亮屏解锁 + 华为分享开启 + 同华为账号; 轻碰/抓取需窗口有焦点。
//
// fix(share-v2, 2026-10-14 实测后): B 站 PC 客户端页面 URL 使用内部域名 bilipc.bilibili.com
//   (libelectron 启动参数 host-rules 映射; 形如 /index.html#/page/home/recommends 的 hash 路由)。
//   v1 的 "bilibili.com 子串" 检查把它误放行为可透传链接——实测分享出主页 bilipc 地址(手机端无法解析)。
//   v2: ① BV 提取保持全 URL 范围(player.html?bvid=BV… 直接命中); ② 含 bilipc 的 URL 禁止透传,
//   转标题搜索/首页; ③ 搜索兜底排除客户端主页泛标题("哔哩哔哩…干杯~")。
//   配套(MediaSessionAdapter, share-v2): 多窗口桥竞争防覆盖——视频类 URL 优先于主页类。
//
// fix(share-v4, 2026-10-14 深夜): 播放窗注册方案最终定型——播放窗由 libelectron/原生体系创建,
//   不在任何已知 ArkTS 创建路径上(v3 的 SubWindowAdapter 挂钩实测无效——那是别的弹出窗)。
//   v4: window.getWindowsByCoordinate(API14+, 无特殊权限)枚举本应用全部可见窗口并注册;
//   触发三层: 启动首枚举(2s) + 新媒体实例 iid 信号(防抖 300ms) + 周期兜底(15s)。
//   (实测 ✓: discover 清单捕获播放窗 485 并注册成功, 碰播放窗可触发。)
//
// fix(share-v5, 2026-10-15 凌晨): 按主人实测要求——**主窗不再注册**碰一碰/隔空传送
//   (碰主窗不应触发; 只有播放窗等非主窗窗口生效)。本类仅经发现机制注册非主窗可见窗口。

import { injectable } from 'inversify';
import { BaseAdapter } from '../common/BaseAdapter';
import LogUtil from '../utils/LogUtil';
import common from '@ohos.app.ability.common';
import { harmonyShare, systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
// feat(share-card): 大卡数据（封面/标题/作者·播放量/b23 短链）——回调里只读缓存
import { ShareMetaService, ShareCard } from '../utils/ShareMetaService';

const TAG: string = 'ContinuationShare';

// feat(share-card): 每个窗口一套监听句柄——回调需要知道"是哪个窗口被碰了"，
// 才能决定分享视频 / UP主空间 / 图片。原实现所有窗口共用一个回调，无法区分。
interface WindowShareBinding {
  registry: harmonyShare.SendCapabilityRegistry;
  knock: (target: harmonyShare.SharableTarget) => void;
  gesture: (target: harmonyShare.SharableTarget) => void;
  isMain: boolean;
  // feat(share-window): 这套监听绑定的 ArkTS 窗口 id —— 回调里据此精确定位"被碰窗口显示的是什么页面"。
  windowId: number;
}

@injectable()
export class ContinuationShareAdapter extends BaseAdapter {
  private context: common.Context | undefined = undefined;
  private started: boolean = false;
  // fix(share-v5): 主窗不再注册监听(按主人实测要求: 碰一碰只对播放窗生效, 碰主窗不应触发);
  // 原 listening 字段废弃; discoveryStarted 防发现机制重复初始化。
  private discoveryStarted: boolean = false;
  private boundWindowId: number = -1;
  private retryTimer: number = -1;
  // fix(share-v3): 额外窗口监听表——由 registerExtraWindow 维护(幂等, 同 id 重复注册跳过)。
  // 写入方: v4 窗口发现器(getWindowsByCoordinate 枚举, 见 discoverAndRegisterWindows)
  // + SubWindowAdapter(ArkTS 子窗口创建时即时注册)。
  // fix(share-v5-note, 2026-10-17 代码审查): 原注释"主窗在 start() 注册/播放窗经
  // createSubWindow 创建"为 v3 时代描述, 已过时——v4 实测播放窗为原生体系窗口、
  // 不经 createSubWindow; v5 起主窗不再注册(按主人要求, 碰主窗不触发)。
  // Map: windowId -> registry(off 时配对使用)。
  // 并行维护 id 数组——ArkTS 约束(避免 Map.forEach), 遍历统一走 for 循环。
  private extraWindows: Map<number, WindowShareBinding> = new Map<number, WindowShareBinding>();
  private extraWindowIds: number[] = [];
  // feat(share-card): 主窗监听句柄——主窗**按页面动态注册**：
  // 只有停在 UP主空间 / 直播 / 视频 / 全屏图片 时才注册；主页/动态页等保持"碰了没反应"（旧行为）。
  private mainBinding: WindowShareBinding | undefined = undefined;
  // feat(share-card): HarmonyShare 能力是否可用（能力缺失时不要尝试注册主窗）
  private capabilityOk: boolean = false;
  // fix(share-v4): 窗口自动发现——枚举"本应用全部可见窗口"批量注册监听。
  // 背景: 播放窗等由 libelectron/原生体系创建, 不在任何已知 ArkTS 创建路径上,
  // 无法在"创建点"挂钩。window.getWindowsByCoordinate(API14+, 无特殊权限)可枚举
  // 本应用当前屏幕的全部可见窗口 → 无需知道"窗口从哪来"即可完成注册。
  // 触发: 启动首枚举(2s) + 新媒体实例(iid)信号(防抖 300ms) + 低频兜底轮询(15s)。
  private lastDisplayId: number = 0;
  private discoveryTimer: number = -1;
  private discoveryDebounce: number = -1;
  private lastDiscoveryCount: number = -1;
  // fix(share-b2): 窗口销毁后监听表不清理会留"幽灵监听"（实测日志里已关的播放窗仍在表内）。
  // 连续两轮枚举都缺席 → 注销（一轮缺席可能只是最小化/临时不在本屏）。
  private missingStreak: Map<number, number> = new Map<number, number>();
  private static readonly DISCOVERY_INTERVAL: number = 15000;

  // 回调引用保持稳定(off 需要同一引用) —— 主窗/额外窗各自一套（见 WindowShareBinding）
  private makeBinding(winId: number, isMain: boolean): WindowShareBinding {
    const binding: WindowShareBinding = {
      registry: { windowId: winId },
      knock: (target: harmonyShare.SharableTarget): void => {
        this.handleShareEvent(target, 'knock', winId, isMain);
      },
      gesture: (target: harmonyShare.SharableTarget): void => {
        this.handleShareEvent(target, 'gesture', winId, isMain);
      },
      isMain: isMain,
      windowId: winId
    };
    return binding;
  }

  // 启动入口: WebAbility.onWindowStageCreate 调用(start 内幂等; 首个 ability 即主窗)
  start(context: common.Context, windowStage: window.WindowStage): void {
    if (this.started) {
      return;
    }
    this.started = true;
    this.context = context;
    try {
      // feat(share-card): 分享元数据服务初始化 + 主窗"可分享性"监听
      try {
        ShareMetaService.init(context);
        ShareMetaService.setShareableListener((shareable: boolean): void => {
          this.syncMainWindowRegistration(shareable);
        });
      } catch (eSm) {
        LogUtil.warn(TAG, 'ShareMetaService init/listener failed: ' + JSON.stringify(eSm));
      }
      if (!canIUse('SystemCapability.Collaboration.HarmonyShare')) {
        LogUtil.warn(TAG, 'HarmonyShare capability unsupported, skip');
        return;
      }
      this.capabilityOk = true;
      // 取主窗 ID(仅用于"排除主窗"与 displayId; fix(share-v5): 不再注册主窗监听);
      // 失败(窗口尚未就绪)则延迟重试
      try {
        const mainWin = windowStage.getMainWindowSync();
        const mainProps = mainWin.getWindowProperties();
        this.boundWindowId = mainProps.id;
        // displayId 为可选属性(API 26)——缺省 0(PC 主屏)
        this.lastDisplayId = mainProps.displayId !== undefined ? mainProps.displayId : 0;
        this.startDiscovery();
      } catch (innerErr) {
        LogUtil.warn(TAG, 'getMainWindowSync early-fail, will retry: ' + JSON.stringify(innerErr));
        this.retryBindWindow(3);
      }
    } catch (err) {
      LogUtil.error(TAG, 'start failed: ' + JSON.stringify(err));
    }
  }

  // feat(share): 延迟绑定窗口(窗口未就绪时的兜底; 每秒重试一次, 最多 remain 次)
  private retryBindWindow(remain: number): void {
    if (this.discoveryStarted || this.context === undefined) {
      return;
    }
    const ctx = this.context;
    this.retryTimer = setTimeout(() => {
      window.getLastWindow(ctx).then((win: window.Window) => {
        const props = win.getWindowProperties();
        this.boundWindowId = props.id;
        this.lastDisplayId = props.displayId !== undefined ? props.displayId : 0;
        this.startDiscovery();
      }).catch((err: BusinessError) => {
        LogUtil.warn(TAG, `getLastWindow retry failed (remain=${remain}): ` + JSON.stringify(err));
        if (remain > 1) {
          this.retryBindWindow(remain - 1);
        }
      });
    }, 1000);
  }

  // fix(share-v5): 启动窗口发现(替代原主窗监听注册——主窗不再注册, 只注册非主窗的可见窗口)。
  private startDiscovery(): void {
    if (this.discoveryStarted || this.boundWindowId < 0) {
      return;
    }
    this.discoveryStarted = true;
    LogUtil.info(TAG, `share discovery started (main window ${this.boundWindowId} uses page-gated registration)`);
    // feat(share-card): 窗口 ID 就绪后按当前页面状态补一次主窗注册判定
    // （页面报告可能先于 start() 到达，listener 那时还拿不到 boundWindowId）
    try {
      this.syncMainWindowRegistration(ShareMetaService.hasShareable(true));
    } catch (eSync) {
    }
    // 首枚举延迟 2s 等初始窗口就绪; 之后周期兜底
    this.scheduleDiscovery(2000);
  }

  // 碰一碰/隔空传送 共同回调: 3 秒内 share 预组装好的卡片
  // feat(share-card): 优先用 ShareMetaService 的缓存（封面 + 标题 + 作者·播放量 + b23 短链）；
  // 缓存未就绪（刚打开视频 1~2s 内就碰）时退回旧的"链接"分享，保证功能不丢。
  // feat(share-coord): API 26 起，PC/2in1 · Tablet 作为发送端触发碰一碰时，回调可拿到**触点坐标**
  // （sharableTarget.getInfo().coordinate.screenX/screenY，以屏幕左上角为原点）。
  // 这里用于**校验 + 诊断**：反查该坐标落在哪个窗口，与系统回调的 windowId 比对。
  //   · 拿不到（老 SDK / 手机形态）→ 静默跳过，不影响分享；
  //   · 不一致 → 打 warn，说明"回调窗口 ≠ 用户实际碰的窗口"，是排查串窗的第一手证据。
  // 不拿它改判本次结果：回调已给定 windowId，再走一遍异步反查会挤占 3 秒时限。
  // 用 ESObject 动态访问——getInfo 是 26.0.0 新增，若本机 SDK 声明缺失也不至于编译失败。
  private logKnockPoint(target: harmonyShare.SharableTarget, windowId: number): void {
    try {
      const t: ESObject = target as ESObject;
      let info: ESObject = undefined;
      try {
        info = t.getInfo();
      } catch (eGet) {
        return;
      }
      if (info === undefined || info === null) {
        return;
      }
      const coord: ESObject = info.coordinate;
      if (coord === undefined || coord === null) {
        return;
      }
      // 用 as number 而非 Number()：ArkTS 对 Number(ESObject) 的类型推断不稳定；
      // 非数值时后面 Number.isFinite 会直接判掉。
      const x: number = coord.screenX as number;
      const y: number = coord.screenY as number;
      if (!Number.isFinite(x) || !Number.isFinite(y)) {
        return;
      }
      LogUtil.info(TAG, `knock point=(${x},${y}) callbackWin=${windowId}`);
      // fix(share-coord-2): displayId=0 是**主屏的合法 id**，原实现 `if (displayId <= 0) return`
      // 把反查整段跳过了（日志里从来没有 `knock point ->` 行）。这里不再早退。
      const displayId: number = this.lastDisplayId;
      window.getWindowsByCoordinate(displayId, 1, x, y).then((wins: window.Window[]) => {
        try {
          if (wins.length === 0) {
            LogUtil.info(TAG, 'knock point -> no window matched');
            return;
          }
          const hitId: number = wins[0].getWindowProperties().id;
          if (hitId === windowId) {
            LogUtil.info(TAG, `knock point -> window ${hitId} (match)`);
          } else {
            LogUtil.warn(TAG, `knock point -> window ${hitId} but callbackWin=${windowId} (MISMATCH)`);
          }
        } catch (eInner) {
        }
      }).catch((err: BusinessError) => {
        LogUtil.warn(TAG, 'knock point resolve failed: ' + JSON.stringify(err));
      });
    } catch (e) {
    }
  }

  // feat(share-rect): 补一次窗口矩形缓存（毫秒级，回调 3 秒时限内完全够）。
  private async refreshWindowRects(): Promise<void> {
    try {
      const winList: window.Window[] = await window.getWindowsByCoordinate(this.lastDisplayId);
      for (let i = 0; i < winList.length; i++) {
        try {
          const props: window.WindowProperties = winList[i].getWindowProperties();
          const wr: window.Rect = props.windowRect;
          if (wr !== undefined) {
            ShareMetaService.noteWindowRect(props.id, {
              left: wr.left, top: wr.top, width: wr.width, height: wr.height
            });
          }
        } catch (eItem) {
        }
      }
    } catch (eAll) {
      LogUtil.warn(TAG, 'refreshWindowRects failed: ' + JSON.stringify(eAll));
    }
  }

  private handleShareEvent(target: harmonyShare.SharableTarget, kind: string,
    windowId: number, isMain: boolean): void {
    this.dispatchShareEvent(target, kind, windowId, isMain, false);
  }

  private dispatchShareEvent(target: harmonyShare.SharableTarget, kind: string,
    windowId: number, isMain: boolean, retried: boolean): void {
    try {
      // feat(share-rect): 每次被碰都**实时**枚举一次窗口矩形再取卡片。
      // 原因：几何匹配是"碰哪传哪"的唯一依据，缺了它只能退回"猜"，而猜必错；
      // 缓存（15s 轮询）还会因用户拖动/缩放窗口而失效。
      // 枚举是本地调用（毫秒级），不会挤占 3 秒响应时限；失败也继续走原逻辑。
      if (!retried && windowId > 0 && !isMain) {
        this.refreshWindowRects().then(() => {
          this.dispatchShareEvent(target, kind, windowId, isMain, true);
        }).catch(() => {
          this.dispatchShareEvent(target, kind, windowId, isMain, true);
        });
        return;
      }
      // feat(share-coord): API 26「精准碰一碰」——取触点坐标（屏幕左上角为原点）。
      // 系统本就是按 windowId 分发回调的，坐标在此用于**校验**（碰的位置是否真的落在回调窗口内），
      // 单位不一致/老设备拿不到时静默跳过，绝不影响主链路。
      this.logKnockPoint(target, windowId);
      const card: ShareCard | undefined = ShareMetaService.cardFor(isMain, windowId);
      if (card !== undefined && card.ready) {
        this.dispatchCard(target, card, `${kind}, win=${windowId}, main=${isMain}`);
        return;
      }
      // 接口失败 / 缩略图还没下载完：空间页与直播页退化成"长链 + 标题"，至少能传出去
      const fallback: ShareCard | undefined = ShareMetaService.fallbackCardFor(isMain, windowId);
      if (fallback !== undefined) {
        this.dispatchCard(target, fallback, `${kind}, win=${windowId}, main=${isMain}, fallback`);
        return;
      }
      // 主窗没有可分享内容：正常情况下不会走到（主窗只在可分享页面注册），保险起见直接返回。
      if (isMain) {
        LogUtil.warn(TAG, `share event (${kind}) on main window, nothing shareable -> ignore`);
        return;
      }
      // ---- 最后一层兜底 ----
      // fix(share-b2): 原实现直接取 AppStorage 里的 mediaCurUrl（全局、永远是最后一个视频），
      // 于是"关掉播放页后碰直播页"会分享旧视频。改为**优先取当前被碰窗口自己的页面**，
      // 只有确实不知道当前页面时才退回旧逻辑。
      const pageKind: string = ShareMetaService.currentKind(isMain, windowId);
      const link: string = ShareMetaService.currentLink(isMain, windowId);
      if (link.length > 0) {
        const longTitle: string = ShareMetaService.fallbackTitle(isMain, windowId);
        LogUtil.info(TAG, `share event (${kind}, page-fallback): kind=${pageKind} ${link.substring(0, 120)}`);
        const shareData2: systemShare.SharedData = new systemShare.SharedData({
          utd: utd.UniformDataType.HYPERLINK,
          content: link,
          title: longTitle.length > 0 ? longTitle : '哔哩哔哩',
          description: '来自哔哩哔哩 PC 版'
        });
        target.share(shareData2).then(() => {
          LogUtil.info(TAG, 'share dispatched (page-fallback)');
        }).catch((err: BusinessError) => {
          LogUtil.error(TAG, 'share failed: ' + JSON.stringify(err));
        });
        return;
      }
      // ---- 旧兜底：链接 / 标题搜索 / 首页 ----
      const link2 = this.buildVideoLink();
      const title = this.readCurTitle();
      LogUtil.info(TAG, `share event (${kind}, fallback): ${link2.substring(0, 120)}`);
      const shareData: systemShare.SharedData = new systemShare.SharedData({
        utd: utd.UniformDataType.HYPERLINK,
        content: link2,
        title: title.length > 0 ? title : '哔哩哔哩',
        description: '来自哔哩哔哩 PC 版'
      });
      target.share(shareData).then(() => {
        LogUtil.info(TAG, 'share dispatched');
      }).catch((err: BusinessError) => {
        LogUtil.error(TAG, 'share failed: ' + JSON.stringify(err));
      });
    } catch (err) {
      LogUtil.error(TAG, 'handleShareEvent failed: ' + JSON.stringify(err));
    }
  }

  // feat(share-card): 统一出口——按卡片类型组装 SharedData 并发起分享。
  // 关键点（官方文档）：title + description + thumbnailUri 三者齐备时，手机端才会渲染
  // "带封面的大卡"；缺 thumbnailUri 就退化成默认图标。
  private dispatchCard(target: harmonyShare.SharableTarget, card: ShareCard, tag: string): void {
    LogUtil.info(TAG, `share card (${tag}): ${card.key} | ${card.title} | thumb=` +
      (card.thumbUri.length > 0 ? 'yes' : 'no') + ' | ' + card.link);
    let shareData: systemShare.SharedData;
    if (card.isImage) {
      shareData = new systemShare.SharedData({
        utd: utd.UniformDataType.IMAGE,
        uri: card.uri,
        thumbnailUri: card.thumbUri
      });
    } else if (card.thumbUri.length > 0) {
      shareData = new systemShare.SharedData({
        utd: utd.UniformDataType.HYPERLINK,
        content: card.link,
        title: card.title.length > 0 ? card.title : '哔哩哔哩',
        description: card.description,
        thumbnailUri: card.thumbUri
      });
    } else {
      shareData = new systemShare.SharedData({
        utd: utd.UniformDataType.HYPERLINK,
        content: card.link,
        title: card.title.length > 0 ? card.title : '哔哩哔哩',
        description: card.description
      });
    }
    target.share(shareData).then(() => {
      LogUtil.info(TAG, 'share dispatched (card)');
    }).catch((err: BusinessError) => {
      LogUtil.error(TAG, 'share failed: ' + JSON.stringify(err));
    });
  }

  // fix(share-v3): 为额外窗口(子窗口/播放窗)注册碰一碰/抓一抓监听。
  // 幂等: 同一 windowId 重复注册直接跳过。
  // fix(share-v5): 主窗仍走独立通道（见 syncMainWindowRegistration）——这里只处理非主窗。
  registerExtraWindow(winId: number): void {
    if (winId < 0 || winId === this.boundWindowId || this.extraWindows.has(winId)) {
      return;
    }
    try {
      const binding: WindowShareBinding = this.makeBinding(winId, false);
      harmonyShare.on('knockShare', binding.registry, binding.knock);
      harmonyShare.on('gesturesShare', binding.registry, binding.gesture);
      this.extraWindows.set(winId, binding);
      this.extraWindowIds.push(winId);
      LogUtil.info(TAG, `extra window registered (windowId=${winId})`);
    } catch (err) {
      LogUtil.error(TAG, 'registerExtraWindow failed: ' + JSON.stringify(err));
    }
  }

  // fix(share-v3): 窗口销毁时注销对应监听(防监听表积压)
  unregisterExtraWindow(winId: number): void {
    const binding = this.extraWindows.get(winId);
    if (binding === undefined) {
      return;
    }
    try {
      harmonyShare.off('knockShare', binding.registry, binding.knock);
      harmonyShare.off('gesturesShare', binding.registry, binding.gesture);
      LogUtil.info(TAG, `extra window unregistered (windowId=${winId})`);
    } catch (err) {
      LogUtil.warn(TAG, 'unregisterExtraWindow failed: ' + JSON.stringify(err));
    }
    this.extraWindows.delete(winId);
    const idx = this.extraWindowIds.indexOf(winId);
    if (idx >= 0) {
      this.extraWindowIds.splice(idx, 1);
    }
  }

  // feat(share-card): 主窗按页面动态注册/注销。
  // 需求来源：主人既要"主界面能传 UP 主主页"，又要保持"在主页/动态页碰了没反应"的旧体验。
  // 做法：只在 ShareMetaService 判定当前主窗页面可分享（空间/直播/视频/全屏图片）时注册。
  private syncMainWindowRegistration(shareable: boolean): void {
    if (!this.started || !this.capabilityOk) {
      return;
    }
    if (shareable) {
      this.registerMainWindow();
    } else {
      this.unregisterMainWindow();
    }
  }

  private registerMainWindow(): void {
    if (this.mainBinding !== undefined || this.boundWindowId < 0) {
      return;
    }
    try {
      const binding: WindowShareBinding = this.makeBinding(this.boundWindowId, true);
      harmonyShare.on('knockShare', binding.registry, binding.knock);
      harmonyShare.on('gesturesShare', binding.registry, binding.gesture);
      this.mainBinding = binding;
      LogUtil.info(TAG, `main window registered for share (windowId=${this.boundWindowId})`);
    } catch (err) {
      LogUtil.error(TAG, 'registerMainWindow failed: ' + JSON.stringify(err));
    }
  }

  private unregisterMainWindow(): void {
    const binding = this.mainBinding;
    if (binding === undefined) {
      return;
    }
    try {
      harmonyShare.off('knockShare', binding.registry, binding.knock);
      harmonyShare.off('gesturesShare', binding.registry, binding.gesture);
      LogUtil.info(TAG, `main window unregistered for share (windowId=${this.boundWindowId})`);
    } catch (err) {
      LogUtil.warn(TAG, 'unregisterMainWindow failed: ' + JSON.stringify(err));
    }
    this.mainBinding = undefined;
  }

  // fix(share-v4): 窗口布局可能变化的外部信号(如新媒体实例 iid 出现 = 新窗口桥启动)
  // → 防抖 300ms 后重新枚举注册。
  notifyWindowMaybeChanged(): void {
    if (!this.started || this.discoveryDebounce !== -1) {
      return;
    }
    this.discoveryDebounce = setTimeout(() => {
      this.discoveryDebounce = -1;
      this.discoverAndRegisterWindows();
    }, 300);
  }

  // fix(share-v4): 枚举本应用当前屏幕全部可见窗口并注册(幂等, 重复枚举无副作用)。
  // 依赖 window.getWindowsByCoordinate(API 14+; 坐标/数量不传 = 返回全部可见窗口)。
  private discoverAndRegisterWindows(): void {
    try {
      window.getWindowsByCoordinate(this.lastDisplayId).then((winList: window.Window[]) => {
        if (winList === undefined || winList.length === 0) {
          return;
        }
        // 窗口数量变化时打一条汇总(含全部 windowId)——诊断"播放窗是否在枚举范围内"的关键日志
        if (winList.length !== this.lastDiscoveryCount) {
          this.lastDiscoveryCount = winList.length;
          let ids: string[] = [];
          for (let i = 0; i < winList.length; i++) {
            try {
              ids.push(String(winList[i].getWindowProperties().id));
            } catch (eId) {
            }
          }
          LogUtil.info(TAG, `discover: ${winList.length} window(s) [${ids.join(',')}] (main=${this.boundWindowId})`);
        }
        const liveIds: number[] = [];
        for (let i = 0; i < winList.length; i++) {
          try {
            const props: window.WindowProperties = winList[i].getWindowProperties();
            const wid: number = props.id;
            this.registerExtraWindow(wid);
            liveIds.push(wid);
            // feat(share-rect): 记录窗口矩形——碰一碰回调只有 windowId，而页面内容按 iid 存，
            // 两者唯一的公共坐标就是"屏幕上的位置/尺寸"（详见 ShareMetaService.findByRect）。
            const wr: window.Rect = props.windowRect;
            if (wr !== undefined) {
              ShareMetaService.noteWindowRect(wid, {
                left: wr.left, top: wr.top, width: wr.width, height: wr.height
              });
            }
          } catch (eItem) {
          }
        }
        // fix(share-b2): 清理已销毁窗口的监听（连续两轮缺席才动手）
        for (let i = this.extraWindowIds.length - 1; i >= 0; i--) {
          const id: number = this.extraWindowIds[i];
          if (liveIds.indexOf(id) >= 0) {
            this.missingStreak.delete(id);
            continue;
          }
          const prev: number | undefined = this.missingStreak.get(id);
          const streak: number = (prev !== undefined ? prev : 0) + 1;
          if (streak >= 2) {
            this.missingStreak.delete(id);
            this.unregisterExtraWindow(id);
          } else {
            this.missingStreak.set(id, streak);
          }
        }
      }).catch((err: BusinessError) => {
        LogUtil.warn(TAG, 'discover windows failed: ' + JSON.stringify(err));
      });
    } catch (err) {
      LogUtil.warn(TAG, 'discover windows exception: ' + JSON.stringify(err));
    }
  }

  // fix(share-v4): 发现调度——首枚举 + 周期兜底(自循环定时器; 幂等)。
  private scheduleDiscovery(delayMs: number): void {
    if (this.discoveryTimer !== -1) {
      return;
    }
    this.discoveryTimer = setTimeout(() => {
      this.discoveryTimer = -1;
      this.discoverAndRegisterWindows();
      this.scheduleDiscovery(ContinuationShareAdapter.DISCOVERY_INTERVAL);
    }, delayMs);
  }

  private readCurTitle(): string {
    return ContinuationShareAdapter.readCurTitleStatic();
  }

  // 当前视频标题(静态版; 应用接续侧也复用, 经 Index.ets 导出)
  static readCurTitleStatic(): string {
    try {
      const t = AppStorage.get<string>('mediaCurTitle');
      if (t !== undefined && t.length > 0) {
        return t;
      }
    } catch (e) {
    }
    return '';
  }

  // 当前视频链接构造(三级兜底; 见文件头注释)
  private buildVideoLink(): string {
    return ContinuationShareAdapter.buildCurrentVideoLink();
  }

  // 当前视频链接构造(静态版; 应用接续侧也复用)
  static buildCurrentVideoLink(): string {
    let urlRaw = '';
    let title = '';
    try {
      const u = AppStorage.get<string>('mediaCurUrl');
      if (u !== undefined) {
        urlRaw = u;
      }
      const t = AppStorage.get<string>('mediaCurTitle');
      if (t !== undefined) {
        title = t;
      }
    } catch (e) {
    }
    if (urlRaw.length > 0) {
      // 1) BV 号提取 → 标准链接(手机端 App Linking 最稳形态; 全 URL 范围匹配,
      //    兼容播放窗 player.html?bvid=BV… 与路径/hash 两种形态)
      const m = /BV[0-9A-Za-z]{10}/.exec(urlRaw);
      if (m !== null) {
        // feat(share-card): 统一走 b23 短链——主人实测长链在手机端除视频外都会跳浏览器；
        // b23.tv/<BV> 直接 302（已实测），App Linking 命中率更高，视频短链无需调接口。
        return 'https://b23.tv/' + m[0];
      }
      // 2) ★ fix(share-v2): bilipc.bilibili.com = B 站 PC 客户端内部域名(libelectron
      //    host-rules 映射, hash 路由形态)——手机端无法解析, 严禁透传;
      //    无 BV 时转标题搜索/首页兜底。(v1 缺陷: 被下方 "bilibili.com" 子串检查误放行)
      if (urlRaw.indexOf('bilipc') < 0) {
        // 2b) 常规 B 站域名链接(网页版/短链) → 直接使用
        if ((urlRaw.indexOf('https://') === 0 || urlRaw.indexOf('http://') === 0) &&
          (urlRaw.indexOf('bilibili.com') >= 0 || urlRaw.indexOf('b23.tv') >= 0 || urlRaw.indexOf('biligame') >= 0)) {
          return urlRaw;
        }
      }
    }
    // 3) 标题搜索链接兜底(排除客户端主页默认泛标题——搜索它没有意义)
    if (title.length > 0 && title.indexOf('哔哩哔哩') < 0) {
      try {
        return 'https://www.bilibili.com/search?keyword=' + encodeURIComponent(title);
      } catch (e2) {
      }
    }
    // 4) 首页最终兜底
    return 'https://www.bilibili.com/';
  }

  stop(): void {
    if (this.retryTimer !== -1) {
      clearTimeout(this.retryTimer);
      this.retryTimer = -1;
    }
    // fix(share-v5): 主窗已不注册监听——原主窗 off 段删除
    // feat(share-card): 主窗改为动态注册后需要显式注销
    this.unregisterMainWindow();
    // fix(share-v3): 同步注销全部额外窗口监听(倒序遍历, 防 splice 错位)
    for (let i = this.extraWindowIds.length - 1; i >= 0; i--) {
      this.unregisterExtraWindow(this.extraWindowIds[i]);
    }
    // fix(share-v4): 停止窗口发现定时器
    if (this.discoveryTimer !== -1) {
      clearTimeout(this.discoveryTimer);
      this.discoveryTimer = -1;
    }
    if (this.discoveryDebounce !== -1) {
      clearTimeout(this.discoveryDebounce);
      this.discoveryDebounce = -1;
    }
  }
}
