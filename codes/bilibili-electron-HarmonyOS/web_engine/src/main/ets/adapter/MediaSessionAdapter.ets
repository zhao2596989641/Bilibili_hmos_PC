// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// fix(avsession): 系统播控中心接入（转译层 v3 · 2026-10-13 推倒重做）。
// 播放器跑在 libelectron.so 的网页里,内核未桥接 MediaSession→AVSession（符号扫描为 0）,
// 因此由本 adapter 建立转译链路:
//   网页 video(preload hook) --HTTP 127.0.0.1--> 本 adapter --> AVSession --> 播控中心
//   播控中心命令 <--长轮询推送(GET /media/commands)<-- 本 adapter <-- AVSession 回调
// 说明: 127.0.0.1 绑定仅本机可达; preload 侧经 Node http(不经过页面 CSP)通信。
//
// v3 变更(对照 API 26 官方文档与社区 401 案例加固):
//   1) setAVMetadata 动态字段——空值字段一律不带(官方强制类型校验,空值会抛 401,
//      且 401 会跳过后续调用链,正是 v2 的隐患)
//   2) setAVMetadata / setAVPlaybackState 两步独立容错,互不阻塞
//   3) setLaunchAbility——点击播控卡片可拉起应用(官方实践要求)
//   4) 命令队列目标化: 返回 {target, cmds:[{id,cmd}]}, 仅"最后上报状态的窗口"执行
//      (v2 在多窗口同时挂桥场景下命令会重复下发,preload 侧配 id 去重)
//   5) 全链路日志细化: createAVSession 开始/结果、metadata/state 各自成功失败、
//      probe 事件分类(hello/found/diag/hooked/unload)、status 带实例 id(iid)
//
// perf-v10 变更(性能专项, 2026-10-13 夜) —— 服务端:
//   1) HTTP keep-alive: 响应不再 Connection: close, 按连接维持解析状态, 消除
//      "每请求一条 TCP 连接"风暴(实测 36 分钟 6496 连接 + 6496 条 NETSTACK 错误日志;
//      preload 侧配 keepAlive Agent 双端复用连接)。
//   2) 请求缓冲解析: 按连接累积字节, 组包完整后才处理(header \r\n\r\n + Content-Length);
//      修复原实现"TCP 分片导致 POST 丢包"的隐患, 并支持一条连接上顺序多请求(keep-alive 基础)。
//   3) /media/commands 长轮询: 带 wait 参数请求在无新命令时挂起, 命令到达(或超时)即刻响应;
//      空闲请求量从 1/s 降至 1/25s, 命令下发延迟从 ≤1s 降至 ~0ms。旧客户端(无 wait)行为不变。
//   4) 连接生命周期: close 事件清理 + 发送失败兜底清理; 不再依赖"对端关闭"驱动状态回收。
//   5) 性能采样器: 每 15s 经 @ohos.hidebug 记录 进程 CPU% / Top3 线程 CPU / PSS——
//      鸿蒙侧首次具备"风扇/资源消耗"的客观量化通道(日志即可导出分析)。
//   日志降噪: 连接日志从"每请求一条"改为"每连接建立/关闭一条"。
//
// feat(dlnotify-v1) 变更(小构思·下载圆环通知, 2026-10-13 夜) —— 新增:
//   1) 路由 POST /download/progress: 主进程(asar app.js 的 emitDownloadProgressChange)
//      直报下载进度 {itemId,title,progress(0-100),speed,status}(500ms/任务节流于主进程侧);
//   2) downloadTemplate 系统模板通知(官方 API 26, PC/2in1 13+ 支持): 圆环进度条,
//      同 id 更新(updateOnly+isAlertOnce 静默更新), 完成时 progressValue>=100 → 进度环消失。

import { injectable } from 'inversify';
import { BaseAdapter } from '../common/BaseAdapter';
import LogUtil from '../utils/LogUtil';
import common from '@ohos.app.ability.common';
import { avSession as AVSessionManager } from '@kit.AVSessionKit';
import { notificationManager } from '@kit.NotificationKit';
// feat(avcover): 播控中心封面要把网络图/本地缩略图解码成 PixelMap（AVMetadata.mediaImage 只认
// PixelMap 或本地 uri，远端 https 地址系统读不到）
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
// fix(avsession): wantAgent/WantAgent/WantAgentInfo 统一从 @kit.AbilityKit 命名导入
// (@ohos.app.ability.wantAgent 的 namespace 默认导出在 ArkTS 严格模式下不可直接 import);
// socket 从 @ohos.net.socket 直接导入(经 @kit 重导出时部分类型可见性会丢失)。
import { wantAgent, WantAgent } from '@kit.AbilityKit';
import socket from '@ohos.net.socket';
import util from '@ohos.util';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
// perf-v10: 性能采样(hidebug: getCpuUsage/getAppThreadCpuUsage/getPss)
import { hidebug } from '@kit.PerformanceAnalysisKit';
// fix(share-v4): 新媒体实例(iid)出现时通知分享适配器重新枚举窗口(播放窗等原生窗口注册监听)
import Inject from '../common/InjectModule';
import { ContinuationShareAdapter } from './ContinuationShareAdapter';
import lazy { StatusBarManagerAdapter } from './StatusBarManager';
// feat(share-card): 碰一碰大卡的元数据/封面/短链服务
import { ShareMetaService, PageReport } from '../utils/ShareMetaService';
// feat(quickbar): 快捷栏（任务栏 Dock）图标显示当前视频观看进度
import { QuickBarProgress } from './QuickBarProgress';

const TAG: string = 'MediaSession';
const LISTEN_PORT: number = 23333;
const PORT_RETRY: number = 8;
// feat(appclone): 应用分身 —— 每个分身独占一段端口。
// 为什么必须错开：分身的 ArkTS 进程各自监听 127.0.0.1，而回环地址是**全机共享**的，
// 不会因为沙箱不同而隔离。若两个分身都用 23333，后起的那个 listen 失败会 +1 退到 23334，
// 但它的 preload 仍然硬编码 23333 → 请求打到**另一个分身**的 server，
// 表现为：播控卡片显示别人的视频、碰一碰传错窗口、下载通知串台。
// 约定：主应用 = 23333，分身 N = 23333 + N * STEP（preload 侧有同一份常量）。
const APPCLONE_PORT_STEP: number = 10;
// feat(appclone): 端口落盘文件名（写在 filesDir 下，filesDir 按分身天然隔离）
const APPCLONE_PORT_FILE: string = '/bridge_port.txt';
// fix(avsession-v3): 命令历史保留条数(命令带自增 id, preload 端点按 id 去重执行)
const CMD_HISTORY_MAX: number = 60;
// perf-v10: 长轮询单次挂起上限(秒)——客户端 wait 参数超过此值按上限截断
const LONGPOLL_MAX_WAIT: number = 60;
// perf-v10: 连接缓冲硬上限——超出视为异常流量, 丢弃整段防内存无限增长
const CONN_BUF_LIMIT: number = 131072;
// feat(dlnotify-v6): 下载通知回收——客户端"取消/删除任务"不会发任何事件（只有 progressChange，
// 且删掉之后就不再上报），所以只能用「多久没进度」判定任务已失效。
// 客户端正常下载时每 500ms 必发一条（`_dmust || now-last>=500`），6s 无进度 = 12 条缺失，足够确定。
// completed/error/damaged 终态不进回收（保留"下载完成/失败"给用户看）。
const DL_REAP_IDLE_MS: number = 6000;
const DL_REAP_TICK_MS: number = 3000;
// fix(dl-table-cap v1, 2026-11-27): 资源表只增不减——终态通知按设计不参与 v6 回收，
// 于是 dlNotifyIds / dlLastPct / dlFinished / dlLastAt 四张表会随下载次数一直涨。
// 这里给四张表设总上限：超过后按插入顺序（Map 保序）淘汰最老的**已完成**条目并撤掉其通知；
// 进行中的任务永远保留（数量受同时下载数限制）。
const DL_TABLE_MAX: number = 32;
// perf-v10.4 (2026-11-05): hidebug 采样器总开关。
// 发布态 hidebug 返回垃圾值（实测 cpu≈0.001% / pss=0MB / top3 全 0；10-14 已判弃用），
// 默认关闭以免每 15s 刷一行无效日志。需要复测时改 true 再构建。
// 真正的 CPU/PSS 数据走 preload 的 procperf（/proc 直读）。
const PERF_SAMPLE_ENABLED: boolean = false;

// feat(dlnotify-probe): 下载通知排障探针总开关（2026-11-06 决定默认关）。
//   dlnotify 已结案：v3 之后一次下载都没触发；v2 的 69 条是「换了 app.js 没重编 ets」的操作漏步。
//   这四个探针是每个媒体请求固定 4 行，历史实测占长日志 48.8% 行数 / 52% 体积。
//   需要复查下载通知时改成 true 重编即可（代码保留，不删）。
const DL_PROBE: boolean = false;

interface MediaStatusPayload {
  // fix(avsession-v3): 上报实例标识(preload 端生成, 用于区分窗口来源与命令目标)
  iid?: string;
  title?: string;
  artist?: string;
  cover?: string;
  duration?: number; // 秒
  position?: number; // 秒
  state?: string;    // playing / paused
  // fix(splash-v6): 分P 前后集可用性(preload 探侧播放器按钮存在性)——映射到
  // AVMetadata.previousAssetId/nextAssetId, 让播控中心"上一个/下一个"按钮状态正确。
  hasPrev?: boolean;
  hasNext?: boolean;
  // feat(share): 当前页面 URL(碰一碰/隔空传送分享取 BV 号构造标准链接用)
  url?: string;
}

interface NotifyPayload {
  title?: string;
  text?: string;
  url?: string; // 点击通知后跳转的站内地址(v2: 经 kOpenURL 验证后启用页面级跳转)
}

// feat(dlnotify-v1): 下载进度上报(asar 主进程 emitDownloadProgressChange 直报)
interface DownloadProgressPayload {
  // fix(dlnotify-v5): 客户端发的 itemId 是**数字**（下载任务 id，JSON 里无引号），不是字符串。
  // 证据（2026-11-06 日志 This PC-1793926981）：客户端 `len` 是 UTF-8 字节、服务端 body 是字符数，
  // 两者恒差 12（= 6 个中文标题字符）；body 100 字符的构成只有「19 位无引号数字」能对上整型。
  itemId?: string | number;
  title?: string;
  progress?: number; // 0-100(前端以 ${progress}% 渲染, 故为百分比值)
  speed?: number;    // 预留: 下载速度(单位待实测)
  status?: string;   // completed / error / damaged / downloading / ...
}

// fix(avsession-v3): 命令条目(带自增 id)
interface CommandItem {
  id: number;
  cmd: string;
}

// fix(avsession-v3): /media/commands 响应体
interface CommandsResponse {
  target: string;              // 活跃实例 id(空串=无指定, 任何实例可执行)
  cmds: Array<CommandItem>;    // 最近命令历史(preload 按 id 去重)
  lp?: number;                 // perf-v10: 长轮询能力标记(旧 server 无此字段→客户端退回 1s 轮询)
}

// perf-v10: 连接级解析状态(keep-alive 复用)
interface ConnState {
  client: socket.TCPSocketConnection;
  buf: Uint8Array;        // 尚未消费的字节(可能含半个请求)
  holding: boolean;       // 该连接有长轮询请求挂起中(解析循环暂停)
  lastActive: number;
  hdrLogged: boolean;     // feat(dlnotify-v4): stall 请求行本连接是否已打印(每连接最多一次)
}

// perf-v10: 长轮询等待条目
interface Waiter {
  connId: number;
  timer: number;
}

// perf-v10: 单条 HTTP 请求的解析结果(数据不全时 tryParseRequest 返回 undefined)
interface ParsedRequest {
  consumed: number;
  method: string;
  path: string;
  body: string;
  closeRequested: boolean;
}

@injectable()
export class MediaSessionAdapter extends BaseAdapter {
  private context: common.Context | undefined = undefined;
  private session: AVSessionManager.AVSession | undefined = undefined;
  private tcpServer: socket.TCPSocketServer | undefined = undefined;
  private port: number = LISTEN_PORT;
  // feat(appclone): 当前分身索引（0 = 主应用）。只用于端口分段与日志，不影响任何业务逻辑。
  private appIndex: number = 0;
  // fix(avsession-v3.7 清理): 移除历史遗留字段——commandQueue(已被 recentCommands 取代)、
  // lastStatusAt(未被消费)、decoder(已被 decodeMessage 每请求新建取代)。
  // 命令 id 自增序号 + 最近命令历史(preload 端按 id 去重执行)
  private cmdSeq: number = 0;
  private recentCommands: Array<CommandItem> = [];
  // fix(avsession-v3): 最后上报状态的实例 id(命令目标)
  private lastActiveIid: string = '';
  private launchAbilitySet: boolean = false;
  // fix(perf-v9): AVSession 调用节流缓存——原实现每 status(约1次/秒)全量调用系统 API,
  // 导致 AVSession 服务 "SetAVPlaybackState in syncExecutor timeout" 频发。
  private lastMetaSig: string = '';
  private lastPlayState: boolean = false;
  private lastPosRounded: number = -1;
  private lastPosAt: number = 0;
  private encoder: util.TextEncoder = new util.TextEncoder();
  // perf-v10: keep-alive 连接表 + 长轮询等待表 + 自增连接号
  // (不使用 clientId 字段——自增号由本端管理, 不依赖内核行为)
  private conns: Map<number, ConnState> = new Map<number, ConnState>();
  private waiters: Array<Waiter> = [];
  private connSeq: number = 0;
  // perf-v10: 性能采样器计时器句柄(-1 = 未启动)
  private perfTimer: number = -1;
  // feat(dlnotify-v1): 下载进度通知状态——itemId→通知id 映射 / 上次整数百分比 / 终态标记
  // (wantAgent 复用缓存, 避免每次进度更新重复创建)
  private dlNotifyIds: Map<string, number> = new Map<string, number>();
  private dlNotifySeq: number = 0;
  private dlLastPct: Map<string, number> = new Map<string, number>();
  private dlFinished: Map<string, boolean> = new Map<string, boolean>();
  // feat(dlnotify-v6): 每个 itemId 最后一次进度上报的时间戳——用于回收"取消/删除后不吭声"的通知
  private dlLastAt: Map<string, number> = new Map<string, number>();
  private dlReaperTimer: number = -1;
  private dlWantAgent: WantAgent | undefined = undefined;
  // fix(share-v2): URL 变化诊断日志去重(仅变化时打印, 防刷屏)
  private lastLoggedUrl: string = '';
  // feat(dlnotify-v1): 进度条模板支持性(官方流程: isSupportTemplate 先查询, 结果缓存)
  private dlTemplateChecked: boolean = false;
  private dlTemplateSupported: boolean = false;
  // feat(dlnotify-v2): 通知授权保障——首次下载事件时检查/申请通知权限(进程内最多弹一次授权窗)
  private dlNotifAuthTried: boolean = false;

  // ===== feat(avcover): 播控中心封面 =====
  // 根因：AVMetadata.mediaImage 的 string 形态只接受**本地 uri**（file://…），
  // 网页给的是 https://i0.hdslb.com/… 远端地址；系统播控进程不联网、也读不到网页缓存，
  // 于是封面永远不显示。正确做法是自己把图取回来解码成 image.PixelMap 再交给系统。
  private coverPixel: image.PixelMap | undefined = undefined;   // 当前生效的封面（交给系统的那份）
  private coverKey: string = '';        // coverPixel 对应的封面源标识（http url / share:<bvid>）
  private coverPendingKey: string = ''; // 正在下载/解码中的源（并发去重）
  private coverTryAt: number = 0;       // 上次发起时间（重试节流）
  private coverTrySrc: string = '';     // 上次发起的源（只对同一个源节流）
  // 封面晚到时要"用同一份字段重投"——所以把元数据快照下来
  private metaTitle: string = '';
  private metaArtist: string = '';
  private metaDuration: number = 0;
  private metaHasPrev: boolean = false;
  private metaHasNext: boolean = false;
  private metaIid: string = '';
  private metaTag: string = '';   // 封面文件 tag：bvid（视频）或 'live<roomId>'（直播）
  private metaCoverSrc: string = '';  // 当前元数据期望的封面源（丢弃过期解析结果用）

  // 启动入口: WebAbility.onWindowStageCreate 调用一次
  start(context: common.Context): void {
    if (this.context !== undefined) {
      return;
    }
    this.context = context;
    // feat(appclone): 读当前分身索引。0 = 主应用，1..4 = 分身（上限 5 含主应用）。
    // ApplicationInfo.appIndex 是 API 12 起的系统字段，分身装出来时由系统赋值；
    // 取不到就按 0 处理（等价主应用行为，绝不因为读不到索引而让媒体桥起不来）。
    try {
      const idx: number = context.applicationInfo.appIndex;
      this.appIndex = (idx !== undefined && idx !== null && idx > 0) ? idx : 0;
    } catch (eIdx) {
      this.appIndex = 0;
    }
    // feat(share-card): 分享元数据服务需要 filesDir 落盘缩略图
    try {
      ShareMetaService.init(context);
      // feat(avcover): 碰一碰的封面（960x540 JPEG）落盘完成时补投播控元数据。
      // 时序：打开播放页 → 媒体桥首报（还没封面）→ view 接口 + 下封面 1~2s 后到；
      // 没有这个回调，播控中心要等到下一次状态上报（5~30s）才有封面。
      ShareMetaService.setCoverListener((key: string) => {
        this.onShareCoverReady(key);
      });
    } catch (eSm) {
      LogUtil.warn(TAG, 'ShareMetaService init failed: ' + JSON.stringify(eSm));
    }
    this.startHttpServer();
    // perf-v10: 启动性能采样(进程 CPU/线程/PSS, 每 15s 一行日志)
    this.startPerfSampler();
    // feat(dlnotify-v6): 启动下载通知回收器(取消/删除任务后客户端不再上报, 只能靠超时回收)
    this.startDlNotifyReaper();
    // feat(quickbar): 探测快捷栏进度条能力（API 26；不支持则整套静默降级，不影响其它功能）
    try {
      QuickBarProgress.init(context);
    } catch (eQb) {
      LogUtil.warn(TAG, 'QuickBarProgress init failed: ' + JSON.stringify(eQb));
    }
  }

  // ==================== AVSession ====================

  private async ensureSession(): Promise<void> {
    if (this.session !== undefined || this.context === undefined) {
      return;
    }
    try {
      LogUtil.info(TAG, 'createAVSession begin (tag=bilibili_media, type=video)');
      const session = await AVSessionManager.createAVSession(this.context, 'bilibili_media', 'video');
      // 转译层: 命令经长轮询推送 → 网页 video 执行, 播控中心按钮全部有效(延迟 ~0ms)。
      session.on('play', () => {
        this.enqueueCommand('play');
      });
      session.on('pause', () => {
        this.enqueueCommand('pause');
      });
      session.on('seek', (time: number) => {
        this.enqueueCommand(`seek:${time}`);
      });
      session.on('playNext', () => {
        this.enqueueCommand('next');
      });
      session.on('playPrevious', () => {
        this.enqueueCommand('prev');
      });
      // fix(avsession-v3.4): 前进/后退 15s——播控中心对应按钮的显隐由"是否注册该命令"决定,
      // 未注册时按钮呈灰色不可用; 注册后按钮点亮, 命令由 preload 侧执行 ±15s。
      session.on('fastForward', () => {
        this.enqueueCommand('forward15');
      });
      session.on('rewind', () => {
        this.enqueueCommand('backward15');
      });
      await session.activate();
      this.session = session;
      LogUtil.info(TAG, 'AVSession created and activated');
      // fix(avsession-v3): 设置 launch ability——播控卡片点击可拉起应用(官方实践)
      await this.setLaunchAbilityIfNeeded();
    } catch (err) {
      LogUtil.error(TAG, 'createAVSession failed: ' + JSON.stringify(err));
    }
  }

  // feat(rename): 包名不硬编码——主人随时可能改 bundleName 做实验（应用接续/市场版对照），
  // 从应用上下文读真实包名，免得 getWantAgent 指向一个不存在的包（点击播控卡片/通知拉不起应用）。
  // 官方注释：ApplicationInfo.name 即 bundleName（"same as bundleName"）。
  private selfBundleName(): string {
    const ctx: common.Context | undefined = this.context;
    if (ctx !== undefined) {
      try {
        const n: string = ctx.applicationInfo.name;
        if (n.length > 0) {
          return n;
        }
      } catch (e) {
      }
    }
    return 'com.bilibili.ohos_electron';
  }

  // fix(avsession-v3): 点击播控卡片拉起应用主窗
  private async setLaunchAbilityIfNeeded(): Promise<void> {
    if (this.session === undefined || this.launchAbilitySet) {
      return;
    }
    try {
      const agent: WantAgent = await wantAgent.getWantAgent({
        wants: [
          {
            bundleName: this.selfBundleName(),
            abilityName: 'EntryAbility'
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      await this.session.setLaunchAbility(agent);
      this.launchAbilitySet = true;
      LogUtil.info(TAG, 'setLaunchAbility ok');
    } catch (err) {
      LogUtil.error(TAG, 'setLaunchAbility failed: ' + JSON.stringify(err));
    }
  }

  private enqueueCommand(cmd: string): void {
    this.cmdSeq += 1;
    const item: CommandItem = { id: this.cmdSeq, cmd: cmd };
    this.recentCommands.push(item);
    if (this.recentCommands.length > CMD_HISTORY_MAX) {
      this.recentCommands.shift();
    }
    LogUtil.info(TAG, `enqueue command #${item.id}: ${cmd} (target=${this.lastActiveIid !== '' ? this.lastActiveIid : 'any'})`);
    // perf-v10: 长轮询——命令到达时立即唤醒全部挂起请求(转译延迟从 ≤1s 降至 ~0ms)
    this.flushWaiters();
  }

  // feat(quickbar-task): 快捷栏右键菜单「暂停 / 继续」的入口（QuickBarTasks.handleAction 调用）。
  // 直接用 AVSession 侧一直在维护的 lastPlayState 判断该发哪条命令，不额外探测 video 元素。
  togglePlayFromQuickBar(): void {
    const cmd: string = this.lastPlayState ? 'pause' : 'play';
    LogUtil.info(TAG, 'quick bar toggle -> ' + cmd + ' (playing=' + this.lastPlayState + ')');
    this.enqueueCommand(cmd);
  }

  // feat(quickbar-task): 右键菜单「首页/动态/历史…」跳转入口。
  // 命令走现成的 /media/commands 长轮询通道；但 preload 目前只认 play/pause/seek/next/prev，
  // `nav:` 的接收端要等 asar 重打时一起加（改动很小：拿到 nav:xxx 就 location.hash = '#/' + xxx）。
  // 在那之前这条命令会被 preload 静默忽略，不会报错、不影响其它功能。
  navigateToPage(hash: string): void {
    LogUtil.info(TAG, 'quick bar navigate -> ' + hash);
    this.enqueueCommand('nav:' + hash);
  }

  private async handleMediaStatus(payload: MediaStatusPayload): Promise<void> {
    try {
      const urlEarly = payload.url !== undefined ? payload.url : '';
      // feat(avcover): 播控元数据是**全局单例**（整个应用只有一个 AVSession），谁最后上报谁赢。
      // 主窗（index.html#/page/…）里 hover 预览用的 <video> 同样会走媒体桥（标题=哔哩哔哩、
      // 没有封面），每 5s 一次，会把播放窗刚设好的标题/封面冲掉——必须先把它挡在播控之外。
      const isShellWin: boolean = MediaSessionAdapter.isShellUrl(urlEarly);
      // fix(avsession-v3): 到达日志——区分「状态未上报」与「上报后 AVSession 调用失败」; 带实例 id
      LogUtil.info(TAG, `status received: state=${payload.state ?? 'unknown'}, iid=${payload.iid ?? ''}, ` +
        `title=${payload.title ?? ''}, pos=${payload.position ?? 0}, ` +
        `cover=${payload.cover !== undefined && payload.cover.length > 0 ? '1' : '0'}` +
        (isShellWin ? ', shell=1(skip-avsession)' : ''));
      const titleRaw = payload.title;
      const title = (titleRaw !== undefined && titleRaw.length > 0) ? titleRaw : '哔哩哔哩';
      // feat(share): 缓存当前视频标题/页面 URL——碰一碰/隔空传送分享时构造
      // B 站标准链接(优先 URL 提取 BV 号; 兜底标题搜索)用。
      // fix(share-v2): 多窗口媒体桥竞争防覆盖——主窗主页(有预览 video, 上报
      // index.html#/page/home/… 主页 URL)与播放窗(player.html?bvid=… 视频 URL)交替上报时,
      // "最后到达者获胜"会把视频 URL 冲成主页 URL(实测: 碰一碰取到主页)。
      // 规则: 视频类 URL(含 BV 或 player.html)总是更新; 非视频类仅当前无视频类值时更新。
      try {
        const urlNow = payload.url !== undefined ? payload.url : '';
        const curUrl = AppStorage.get<string>('mediaCurUrl');
        const curStr = curUrl !== undefined ? curUrl : '';
        const newIsVideo = urlNow.indexOf('BV') >= 0 || urlNow.indexOf('player.html') >= 0;
        const curIsVideo = curStr.indexOf('BV') >= 0 || curStr.indexOf('player.html') >= 0;
        if (newIsVideo || !curIsVideo) {
          AppStorage.setOrCreate('mediaCurTitle', titleRaw !== undefined ? titleRaw : '');
          AppStorage.setOrCreate('mediaCurUrl', urlNow);
        }
        // fix(share-v2): URL 到达序列诊断日志(仅变化时打)——排查"取到非预期页面"用
        if (urlNow !== this.lastLoggedUrl) {
          this.lastLoggedUrl = urlNow;
          LogUtil.info(TAG, `[share] mediaCurUrl <- ${urlNow.substring(0, 150)}`);
        }
        // feat(share-card): 视频元数据预热（view 接口 + 封面下载 + b23 短链），
        // 全部在碰一碰回调之外完成——回调里只读 ShareMetaService 的缓存，守住 3 秒铁律。
        try {
          ShareMetaService.onMediaStatus(urlNow, titleRaw !== undefined ? titleRaw : '',
            payload.cover !== undefined ? payload.cover : '',
            payload.iid !== undefined ? payload.iid : '');
        } catch (eSm) {
        }
      } catch (e) {
      }
      // feat(avcover): 主窗预览 video 到此为止——不碰元数据/播放状态/命令目标。
      // （碰一碰/分享所需的页面状态在上面已经喂给 ShareMetaService，不受影响）
      if (isShellWin) {
        return;
      }
      // 记录活跃实例(命令目标)
      const iidVal = payload.iid;
      if (iidVal !== undefined && iidVal.length > 0) {
        // fix(share-v4): 新媒体实例出现(新窗口的桥首报) → 通知分享适配器重新枚举
        // 本应用窗口并补注册(播放窗/直播窗等原生窗口的监听入口)。
        if (iidVal !== this.lastActiveIid) {
          try {
            Inject.get(ContinuationShareAdapter).notifyWindowMaybeChanged();
          } catch (eShareWin) {
          }
        }
        this.lastActiveIid = iidVal;
      }
      await this.ensureSession();
      if (this.session === undefined) {
        return;
      }

      const durationSec = payload.duration ?? 0;
      const positionSec = payload.position ?? 0;
      const playing = payload.state === 'playing';
      // feat(quickbar): 快捷栏图标进度 = 当前视频观看进度（暂停 → PAUSED，关播放页 15s 后自动消失）。
      // 放在 isShellWin 之后，主窗 hover 预览 video 不会影响任务栏。
      QuickBarProgress.update(positionSec, durationSec, playing);

      // fix(perf-v9): 变化检测 + 节流——元数据仅签名变化时调用; 播放状态在
      // state 变化 / 跳转>15s / 距上次>5s 时才调用(播控进度由 elapsedTime+updateTime自走)。
      const artistStr = payload.artist;
      const coverRaw = payload.cover !== undefined ? payload.cover : '';
      const hasPrevF = payload.hasPrev === true;
      const hasNextF = payload.hasNext === true;
      const bvid = MediaSessionAdapter.extractBvid(urlEarly);
      const liveId = bvid.length === 0 ? MediaSessionAdapter.extractLiveId(urlEarly) : '';
      // 封面文件的 tag（碰一碰缩略图命名规则：视频= bvid，直播= 'live'+roomId）
      const coverTag = bvid.length > 0 ? bvid : (liveId.length > 0 ? ('live' + liveId) : '');
      // feat(avcover): 封面源优先级——
      //   ① 碰一碰已落盘的本地缩略图（960×540，比网页那份 320×180 清晰，且零网络）
      //   ② 网页上报的图片地址（mmd artwork，通常只有 320×180）
      //   ③ 'share:<tag>' 占位：文件还没下好，等 onShareCoverReady / 下次上报再补
      // 实测：B 站播放器里 `navigator.mediaSession` 的 metadata 在首报时还没建好（探针 mmd=0&art=0），
      // `<video>` 也没有 poster 属性，所以 payload.cover 早期是空串，①才是真正的主路径。
      const localPath = coverTag.length > 0 ? ShareMetaService.coverPathForTag(coverTag) : '';
      let coverSrc = '';
      if (localPath.length > 0) {
        coverSrc = 'share:' + coverTag;
      } else if (coverRaw.length > 0) {
        coverSrc = coverRaw;
      } else if (coverTag.length > 0) {
        coverSrc = 'share:' + coverTag;
      }
      const metaSig = title + '|' + coverSrc + '|' + Math.round(durationSec) + '|'
        + (artistStr ?? '') + (hasPrevF ? '|p' : '') + (hasNextF ? '|n' : '');
      if (metaSig !== this.lastMetaSig) {
        this.lastMetaSig = metaSig;
        // 快照：封面晚到时要用同一份字段重投（见 setCoverPixel → applyMetadata）
        this.metaTitle = title;
        this.metaArtist = artistStr !== undefined ? artistStr : '';
        this.metaDuration = durationSec;
        this.metaHasPrev = hasPrevF;
        this.metaHasNext = hasNextF;
        this.metaIid = payload.iid !== undefined ? payload.iid : '';
        this.metaTag = coverTag;
        this.metaCoverSrc = coverSrc;
        // fix(avcover-v2): 换视频（封面源变了）→ **先撤掉旧图**。否则新封面解码完之前
        // （实测约 400ms）播控卡片会显示"新标题 + 上一个视频的封面"，比暂时没图更误导。
        if (coverSrc !== this.coverKey) {
          this.dropCoverPixel();
        }
        this.applyMetadata();
      }
      // 封面异步解析：不在状态上报路径上等网络/解码（否则 5s 的上报节流会被撑爆）
      if (coverSrc.length > 0 && coverSrc !== this.coverKey && coverSrc !== this.coverPendingKey) {
        this.requestCover(coverSrc, coverTag, false);
      }

      // fix(avsession-v3): 播放状态独立容错; fix(perf-v9): 节流上报
      const nowMs = Date.now();
      const posRounded = Math.round(positionSec);
      const stateChanged = this.lastPlayState !== playing;
      const jumped = Math.abs(posRounded - this.lastPosRounded) > 15;
      if (stateChanged || jumped || (nowMs - this.lastPosAt) > 5000) {
        this.lastPlayState = playing;
        this.lastPosRounded = posRounded;
        this.lastPosAt = nowMs;
        try {
          await this.session.setAVPlaybackState({
            state: playing ? AVSessionManager.PlaybackState.PLAYBACK_STATE_PLAY
              : AVSessionManager.PlaybackState.PLAYBACK_STATE_PAUSE,
            position: {
              elapsedTime: Math.round(positionSec * 1000),
              updateTime: nowMs
            }
          });
          LogUtil.info(TAG, `setAVPlaybackState ok: state=${playing ? 'PLAY' : 'PAUSE'}, pos=${posRounded}s`);
        } catch (stateErr) {
          LogUtil.error(TAG, 'setAVPlaybackState failed: ' + JSON.stringify(stateErr));
        }
      }
    } catch (err) {
      LogUtil.error(TAG, 'handleMediaStatus failed: ' + JSON.stringify(err));
    }
  }

  // ==================== 播控封面（feat/avcover） ====================

  // 主窗壳页面（index.html#/page/…）：页面里的 <video> 都是 hover 预览，不是"正在看的视频"
  private static isShellUrl(url: string): boolean {
    if (url.length === 0) {
      return false;
    }
    if (url.indexOf('player.html') >= 0) {
      return false;   // 播放窗（视频/番剧/影视都在这里播）
    }
    return url.indexOf('index.html') >= 0;
  }

  // feat(quickbar-v2): 是否是独立播放窗（关闭它要回收任务栏进度条）。
  // 只认 player.html —— 主窗里的视频详情页（index.html#/page/video/BV…）不算，
  // 关它不该影响进度条。
  private static isPlayerPageUrl(url: string): boolean {
    if (url === undefined || url === null || url.length === 0) {
      return false;
    }
    return url.indexOf('player.html') >= 0;
  }

  private static extractBvid(url: string): string {
    try {
      const m = /BV[0-9A-Za-z]{10}/.exec(url);
      if (m !== null) {
        return m[0];
      }
    } catch (e) {
    }
    return '';
  }

  // 直播间 id（live.bilibili.com/<id>，也覆盖 /desktop|blanc|h5/<id> 形态）
  private static extractLiveId(url: string): string {
    try {
      const m = /live\.bilibili\.com\/(?:desktop\/|blanc\/|h5\/)?(\d+)/.exec(url);
      if (m !== null) {
        return m[1];
      }
    } catch (e) {
    }
    return '';
  }

  // 碰一碰侧卡片（含封面）就绪 → 如果正是当前播控内容，补拉封面并重投元数据
  private onShareCoverReady(key: string): void {
    try {
      const idx = key.indexOf(':');
      if (idx < 0) {
        return;
      }
      const kind = key.substring(0, idx);
      if (kind !== 'video' && kind !== 'live') {
        return;
      }
      const id = key.substring(idx + 1);
      const tag = kind === 'video' ? id : ('live' + id);
      if (tag.length === 0 || tag !== this.metaTag || this.session === undefined) {
        return;
      }
      const src = 'share:' + tag;
      if (src === this.coverKey || src === this.coverPendingKey) {
        return;
      }
      LogUtil.info(TAG, 'cover ready from share card: ' + key);
      this.requestCover(src, tag, true);
    } catch (e) {
      LogUtil.warn(TAG, 'onShareCoverReady failed: ' + JSON.stringify(e));
    }
  }

  // 统一出口：用当前快照 + 当前封面投一次 AVMetadata。
  // 空字段一律不带（官方对 AVMetadata 做强类型校验，空值/非法值抛 401 并中断后续调用链）。
  private async applyMetadata(): Promise<void> {
    if (this.session === undefined) {
      return;
    }
    try {
      const metadata: AVSessionManager.AVMetadata = {
        // assetId 按内容变化（官方语义：唯一标识当前媒体）。固定值会让系统把
        // "换了视频但 assetId 没变" 当成同一条媒体，封面/时长的刷新行为不可预期。
        assetId: 'bili:' + (this.metaTag.length > 0 ? this.metaTag : 'current'),
        title: this.metaTitle
      };
      if (this.metaArtist.length > 0) {
        metadata.artist = this.metaArtist;
      }
      if (this.metaDuration > 0) {
        metadata.duration = Math.round(this.metaDuration * 1000);
      }
      // 关键：传 PixelMap（不是 url）。系统播控进程只认这个。
      const pmNow: image.PixelMap | undefined = this.coverPixel;
      if (pmNow !== undefined) {
        metadata.mediaImage = pmNow;
      }
      const iidTag = this.metaIid.length > 0 ? this.metaIid : 'x';
      if (this.metaHasPrev) {
        metadata.previousAssetId = 'bilibili-prev-' + iidTag;
      }
      if (this.metaHasNext) {
        metadata.nextAssetId = 'bilibili-next-' + iidTag;
      }
      await this.session.setAVMetadata(metadata);
      LogUtil.info(TAG, `setAVMetadata ok: title=${this.metaTitle}, cover=` +
        `${this.coverPixel !== undefined ? ('pixel:' + this.coverKey) : 'none'}, dur=${Math.round(this.metaDuration)}s`);
    } catch (metaErr) {
      LogUtil.error(TAG, 'setAVMetadata failed: ' + JSON.stringify(metaErr));
    }
  }

  // 发起封面解析（异步、去重、失败静默——封面不该影响播控主功能）
  private requestCover(src: string, tag: string, force: boolean): void {
    if (src.length === 0 || this.session === undefined) {
      return;
    }
    if (src === this.coverKey || src === this.coverPendingKey) {
      return;
    }
    const now = Date.now();
    // 重试节流：**同一个源** 1.5s 内不重复拉（本地缩略图可能是"还没下好"）；
    // 封面就绪回调走 force，迟到 1s 也要立刻补投，不等下一次状态上报。
    if (!force && src === this.coverTrySrc && now - this.coverTryAt < 1500) {
      return;
    }
    this.coverTrySrc = src;
    this.coverTryAt = now;
    this.coverPendingKey = src;
    this.resolveCover(src, tag).then((pm: image.PixelMap | undefined) => {
      if (this.coverPendingKey === src) {
        this.coverPendingKey = '';
      }
      if (pm === undefined) {
        return;
      }
      this.setCoverPixel(src, pm);
    }).catch((err: Error) => {
      if (this.coverPendingKey === src) {
        this.coverPendingKey = '';
      }
      LogUtil.warn(TAG, 'requestCover failed: ' + JSON.stringify(err));
    });
  }

  // 撤掉当前封面（换视频时用）。延迟释放：系统侧可能还在读这张 PixelMap。
  private dropCoverPixel(): void {
    const old: image.PixelMap | undefined = this.coverPixel;
    this.coverPixel = undefined;
    this.coverKey = '';
    if (old !== undefined) {
      setTimeout(() => {
        try {
          old.release().catch(() => {
          });
        } catch (eOld) {
        }
      }, 2000);
    }
  }

  private setCoverPixel(src: string, pm: image.PixelMap): void {
    // 过期结果（期间已经换了视频/换了封面源）→ 直接丢弃，别让旧封面盖上去
    if (this.metaCoverSrc.length > 0 && src !== this.metaCoverSrc) {
      try {
        pm.release().catch(() => {
        });
      } catch (eStale) {
      }
      return;
    }
    if (src === this.coverKey && this.coverPixel !== undefined) {
      // 并发重复到达 → 丢弃新的，保留已在用的那份
      try {
        pm.release().catch(() => {
        });
      } catch (eR) {
      }
      return;
    }
    const old: image.PixelMap | undefined = this.coverPixel;
    this.coverPixel = pm;
    this.coverKey = src;
    // 封面变了 → 用同一份快照重投元数据（标题等保持不变）
    this.applyMetadata();
    if (old !== undefined) {
      // 系统侧可能还在读，延迟释放，避免 use-after-release
      setTimeout(() => {
        try {
          old.release().catch(() => {
          });
        } catch (eOld) {
        }
      }, 5000);
    }
  }

  // 封面源 → PixelMap。三种源：share:<tag>（本地缩略图）/ file:// 或绝对路径 / http(s) 图片地址
  private async resolveCover(src: string, tag: string): Promise<image.PixelMap | undefined> {
    if (src.indexOf('share:') === 0) {
      const path = ShareMetaService.coverPathForTag(tag);
      if (path.length === 0) {
        return undefined;   // 缩略图还没落盘，等 onShareCoverReady / 下次状态上报
      }
      return await this.decodeCoverFile(path, src);
    }
    if (src.indexOf('file://') === 0) {
      // file://<bundle>/data/storage/el2/base/files/… → 取其后的绝对路径
      const idx = src.indexOf('/data/');
      if (idx < 0) {
        return undefined;
      }
      return await this.decodeCoverFile(src.substring(idx), src);
    }
    if (src.indexOf('/') === 0) {
      return await this.decodeCoverFile(src, src);
    }
    let url = src;
    if (url.indexOf('//') === 0) {
      url = 'https:' + url;
    } else if (url.indexOf('http://') === 0) {
      url = 'https://' + url.substring(7);
    }
    const buf = await this.downloadCover(url);
    if (buf === undefined) {
      // 网络失败 → 退到碰一碰那份本地缩略图
      if (tag.length > 0) {
        const path = ShareMetaService.coverPathForTag(tag);
        if (path.length > 0) {
          return await this.decodeCoverFile(path, 'share:' + tag);
        }
      }
      return undefined;
    }
    return await this.decodeCoverBuffer(buf, src);
  }

  private async downloadCover(url: string): Promise<ArrayBuffer | undefined> {
    let req: http.HttpRequest | undefined = undefined;
    try {
      req = http.createHttp();
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 5000,
        readTimeout: 8000,
        header: {
          'User-Agent': 'Mozilla/5.0 (HarmonyOS) bilibili-electron',
          'Referer': 'https://www.bilibili.com/'
        }
      };
      const resp: http.HttpResponse = await req.request(url, options);
      if (resp.responseCode !== 200 || resp.result === undefined) {
        LogUtil.warn(TAG, 'cover http ' + resp.responseCode + ' for ' + url.substring(0, 90));
        return undefined;
      }
      return resp.result as ArrayBuffer;
    } catch (e) {
      LogUtil.warn(TAG, 'cover download failed: ' + JSON.stringify(e));
      return undefined;
    } finally {
      if (req !== undefined) {
        try {
          req.destroy();
        } catch (eD) {
        }
      }
    }
  }

  private async decodeCoverBuffer(buf: ArrayBuffer, tag: string): Promise<image.PixelMap | undefined> {
    let src: image.ImageSource | undefined = undefined;
    try {
      src = image.createImageSource(buf);
      return await this.scaleToPixel(src, tag);
    } catch (e) {
      LogUtil.warn(TAG, 'decode cover buffer failed: ' + JSON.stringify(e));
      return undefined;
    } finally {
      if (src !== undefined) {
        try {
          await src.release();
        } catch (eS) {
        }
      }
    }
  }

  private async decodeCoverFile(path: string, tag: string): Promise<image.PixelMap | undefined> {
    let file: fileIo.File | undefined = undefined;
    let src: image.ImageSource | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      src = image.createImageSource(file.fd);
      return await this.scaleToPixel(src, tag);
    } catch (e) {
      LogUtil.warn(TAG, 'decode cover file failed: ' + JSON.stringify(e));
      return undefined;
    } finally {
      if (src !== undefined) {
        try {
          await src.release();
        } catch (eS) {
        }
      }
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (eF) {
        }
      }
    }
  }

  // 等比缩到长边 ≤800（官方播控模板：方形 800×800 上限 / 视频横向 16:9，超出由系统再裁切），
  // 统一 RGBA_8888 —— 避免把 4K 原图整块塞进 IPC。
  private async scaleToPixel(src: image.ImageSource, tag: string): Promise<image.PixelMap | undefined> {
    const info: image.ImageInfo = await src.getImageInfo();
    const sw: number = info.size.width;
    const sh: number = info.size.height;
    if (sw <= 0 || sh <= 0) {
      return undefined;
    }
    let tw: number = sw;
    let th: number = sh;
    const maxSide: number = 800;
    if (sw > maxSide || sh > maxSide) {
      const scale: number = Math.min(maxSide / sw, maxSide / sh);
      tw = Math.round(sw * scale);
      th = Math.round(sh * scale);
    }
    const dec: image.DecodingOptions = {
      desiredSize: { width: tw, height: th },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888
    };
    const pm: image.PixelMap = await src.createPixelMap(dec);
    LogUtil.info(TAG, `cover decoded: ${sw}x${sh} -> ${tw}x${th} <- ${tag.substring(0, 90)}`);
    return pm;
  }

  private async destroySession(): Promise<void> {
    if (this.session !== undefined) {
      try {
        await this.session.destroy();
      } catch (err) {
        LogUtil.warn(TAG, 'destroy session failed: ' + JSON.stringify(err));
      }
      this.session = undefined;
      this.launchAbilitySet = false;
      // feat(avcover): 会话没了，封面也释放；元数据签名清空，下次重建时会重投
      this.lastMetaSig = '';
      this.coverKey = '';
      this.coverPendingKey = '';
      const pmOld: image.PixelMap | undefined = this.coverPixel;
      this.coverPixel = undefined;
      if (pmOld !== undefined) {
        try {
          await pmOld.release();
        } catch (ePm) {
        }
      }
    }
  }

  // ==================== 系统通知(站内通知转发) ====================

  private async publishSystemNotification(payload: NotifyPayload): Promise<void> {
    if (this.context === undefined) {
      return;
    }
    try {
      // 点击通知 → 拉起应用主窗(v1)。v2 待 kOpenURL 真机验证后接入页面级跳转。
      // 注意: 参数字面量直接内联,getWantAgent 的参数类型上下文可推断内部结构,
      // 无需 import WantAgentInfo(该类型不在 @kit.AbilityKit 的导出列表)。
      const agent: WantAgent = await wantAgent.getWantAgent({
        wants: [
          {
            bundleName: this.selfBundleName(),
            abilityName: 'EntryAbility'
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      const request: notificationManager.NotificationRequest = {
        id: Math.floor(Date.now() / 1000) % 2147483647,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: payload.title ?? '哔哩哔哩',
            text: payload.text ?? '',
            additionalText: ''
          }
        },
        wantAgent: agent
      };
      await notificationManager.publish(request);
      LogUtil.info(TAG, 'system notification published: ' + (payload.title ?? ''));
    } catch (err) {
      LogUtil.error(TAG, 'publishSystemNotification failed: ' + JSON.stringify(err));
    }
  }

  // ==================== 系统通知(下载进度·圆环) feat(dlnotify-v1) ====================

  // 下载进度 → downloadTemplate 圆环通知:
  //   · itemId 映射固定通知 id: 首次 publish 创建, 后续同 id 更新(updateOnly+isAlertOnce 静默);
  //   · 节流: 整数百分比未变则跳过(主进程侧另有 500ms/任务节流兜底);
  //   · 终态: completed/进度≥100 → 进度环消失("下载完成"); error/damaged → "下载失败";
  //   · 终态幂等: 重复终态不重复发布; 终态后再来非终态(同 itemId 重新下载)则重置状态。
  private async handleDownloadProgress(payload: DownloadProgressPayload): Promise<void> {
    try {
      if (this.context === undefined) {
        return;
      }
      // fix(dlnotify-v5): 原来的 `itemIdRaw.length > 0` 对 **number** 恒为 false
      // （数字没有 length，undefined > 0 === false）→ 每条进度都静默 return，通知一条都不发。
      // 2026-11-06 实测：13 条 dispatch 全 200、body 正常，但 publishDownloadNotification 一次没进。
      const itemIdRaw = payload.itemId;
      const itemId: string =
        (itemIdRaw === undefined || itemIdRaw === null) ? '' : String(itemIdRaw);
      if (itemId.length === 0) {
        // 保留一条 warn（极低频）：万一以后客户端改字段名/改空值，日志能直接给出 payload 原貌
        LogUtil.warn(TAG, 'download progress without itemId, skipped: ' +
          JSON.stringify(payload).substring(0, 160));
        return;
      }
      // feat(dlnotify-v6): 只要还收到该 itemId 的进度就算"任务还活着"——
      // 必须放在百分比节流之前，否则同一整数百分比的连发会被误判成已停止。
      this.dlLastAt.set(itemId, Date.now());
      const titleRaw = payload.title;
      const title = (titleRaw !== undefined && titleRaw.length > 0) ? titleRaw : '哔哩哔哩视频';
      const pctRaw = payload.progress ?? 0;
      let pct = Math.round(pctRaw);
      if (pct < 0) {
        pct = 0;
      }
      if (pct > 100) {
        pct = 100;
      }
      const status = payload.status ?? '';
      const done = status === 'completed' || pct >= 100;
      const failed = status === 'error' || status === 'damaged';
      const finished = this.dlFinished.get(itemId) === true;
      if (finished && (done || failed)) {
        // 终态重复上报 → 幂等跳过
        return;
      }
      if (finished && !done && !failed) {
        // 终态后又来非终态 → 视为同 id 重新下载, 重置节流与终态标记
        this.dlFinished.delete(itemId);
        this.dlLastPct.delete(itemId);
      }
      const lastPct = this.dlLastPct.get(itemId);
      if (!done && !failed && lastPct !== undefined && lastPct === pct) {
        // 整数百分比未变 → 跳过(圆环可见粒度即 1%)
        return;
      }
      this.dlLastPct.set(itemId, pct);
      if (done || failed) {
        this.dlFinished.set(itemId, true);
      }
      let nid = this.dlNotifyIds.get(itemId);
      const firstPublish = nid === undefined;
      if (nid === undefined) {
        this.dlNotifySeq += 1;
        nid = 31000 + this.dlNotifySeq;
        this.dlNotifyIds.set(itemId, nid);
      }
      await this.publishDownloadNotification(nid, title, pct, done, failed, firstPublish);
    } catch (err) {
      LogUtil.error(TAG, 'handleDownloadProgress failed: ' + JSON.stringify(err));
    }
  }

  // 发布/更新下载模板通知(圆环)。wantAgent 复用缓存(点击拉起应用主窗)。
  private async publishDownloadNotification(nid: number, title: string, pct: number,
    done: boolean, failed: boolean, firstPublish: boolean): Promise<void> {
    try {
      // feat(dlnotify-v2): 授权保障——首次(进程内)检查通知开关, 未开启则申请(系统弹窗, 最多一次)
      if (!this.dlNotifAuthTried) {
        this.dlNotifAuthTried = true;
        try {
          const enabled = await notificationManager.isNotificationEnabled();
          LogUtil.info(TAG, 'notification enabled: ' + enabled);
          if (!enabled && this.context !== undefined) {
            await notificationManager.requestEnableNotification(this.context as common.UIAbilityContext);
            LogUtil.info(TAG, 'requestEnableNotification done');
          }
        } catch (authErr) {
          LogUtil.warn(TAG, 'ensureNotifyAuth failed: ' + JSON.stringify(authErr));
        }
      }
      // feat(dlnotify-v1): 官方流程——发布前查询系统是否支持进度条模板(仅查一次, 结果缓存)
      if (!this.dlTemplateChecked) {
        this.dlTemplateChecked = true;
        try {
          this.dlTemplateSupported = await notificationManager.isSupportTemplate('downloadTemplate');
        } catch (e) {
          this.dlTemplateSupported = true; // 查询异常时按支持处理, 由 publish 实际结果兜底
        }
        LogUtil.info(TAG, 'downloadTemplate supported: ' + this.dlTemplateSupported);
      }
      if (!this.dlTemplateSupported) {
        return; // 系统不支持进度条模板 → 跳过(避免无效调用)
      }
      let agent = this.dlWantAgent;
      if (agent === undefined) {
        agent = await wantAgent.getWantAgent({
          wants: [
            {
              bundleName: this.selfBundleName(),
              abilityName: 'EntryAbility'
            }
          ],
          actionType: wantAgent.OperationType.START_ABILITY,
          requestCode: 0,
          actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        });
        this.dlWantAgent = agent;
      }
      // fileName 长度保护(通知模板字段长度有限)
      const fileName = title.length > 100 ? title.substring(0, 100) : title;
      let stateText = '正在下载 ' + pct + '%';
      if (done) {
        stateText = '下载完成';
      }
      if (failed) {
        stateText = '下载失败';
      }
      // fix(dlnotify-v6): 主标题措辞 "下载" → "缓存"（主人 2026-11-06 指定）。
      // 完成后仍写"正在缓存"会自相矛盾，故终态跟随切换；要恒定文案时改回这一行即可。
      let mainTitle: string = '正在缓存';
      if (done) {
        mainTitle = '缓存完成';
      } else if (failed) {
        mainTitle = '缓存失败';
      }
      const template: notificationManager.NotificationTemplate = {
        name: 'downloadTemplate',
        data: {
          'title': mainTitle,
          'fileName': fileName,
          'progressValue': done ? 100 : pct
        }
      };
      const request: notificationManager.NotificationRequest = {
        id: nid,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: fileName,
            text: stateText,
            additionalText: done ? '' : pct + '%'
          }
        },
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        template: template,
        wantAgent: agent,
        isAlertOnce: true
      };
      if (!firstPublish) {
        // 非首次: 仅更新已存在的通知(用户划掉后不再重建)
        request.updateOnly = true;
      }
      await notificationManager.publish(request);
      LogUtil.info(TAG, `download notify id=${nid} pct=${pct} done=${done} failed=${failed} first=${firstPublish}`);
    } catch (err) {
      LogUtil.error(TAG, 'publishDownloadNotification failed: ' + JSON.stringify(err));
    }
  }

  // feat(dlnotify-v6): 下载通知回收器——客户端「取消/删除」任务时**不发任何事件**
  // （前端收到 `download/itemListEvent` 只是重新拉一次列表，主进程从不告诉我们哪个 id 没了），
  // 所以只能按「多久没进度」判定任务已失效并撤销通知。
  // 只回收未到终态的通知；completed/error/damaged 保留，让用户看到结果。
  private startDlNotifyReaper(): void {
    if (this.dlReaperTimer !== -1) {
      return;
    }
    this.dlReaperTimer = setInterval(() => {
      this.reapStaleDlNotifications();
      this.trimFinishedDlNotifications();
    }, DL_REAP_TICK_MS);
  }

  // fix(dl-table-cap v1): 淘汰最老的已完成下载通知，给四张状态表封顶（见 DL_TABLE_MAX 注释）。
  private trimFinishedDlNotifications(): void {
    if (this.dlNotifyIds.size <= DL_TABLE_MAX) {
      return;
    }
    const drop: string[] = [];
    const excess: number = this.dlNotifyIds.size - DL_TABLE_MAX;
    this.dlNotifyIds.forEach((nid: number, itemId: string) => {
      if (drop.length >= excess) {
        return;
      }
      if (this.dlFinished.get(itemId) === true) {
        drop.push(itemId);
      }
    });
    for (let i = 0; i < drop.length; i++) {
      const itemId: string = drop[i];
      const nid: number | undefined = this.dlNotifyIds.get(itemId);
      if (nid === undefined) {
        continue;
      }
      // 与 reapStaleDlNotifications 同序：先删状态再 cancel，避免留下"映射还在但通知没了"。
      this.dlNotifyIds.delete(itemId);
      this.dlLastPct.delete(itemId);
      this.dlFinished.delete(itemId);
      this.dlLastAt.delete(itemId);
      notificationManager.cancel(nid).then(() => {
        LogUtil.info(TAG, 'download notify trimmed id=' + nid + ' (cap=' + DL_TABLE_MAX + ')');
      }).catch((err: Error) => {
        LogUtil.warn(TAG, 'download notify trim cancel failed id=' + nid + ': ' + JSON.stringify(err));
      });
    }
  }

  private reapStaleDlNotifications(): void {
    if (this.dlNotifyIds.size === 0) {
      return;
    }
    const now: number = Date.now();
    const staleIds: string[] = [];
    this.dlNotifyIds.forEach((nid: number, itemId: string) => {
      if (this.dlFinished.get(itemId) === true) {
        return;   // 终态通知不回收
      }
      const at: number | undefined = this.dlLastAt.get(itemId);
      if (at === undefined || now - at >= DL_REAP_IDLE_MS) {
        staleIds.push(itemId);
      }
    });
    for (let i = 0; i < staleIds.length; i++) {
      const itemId: string = staleIds[i];
      const nid: number | undefined = this.dlNotifyIds.get(itemId);
      if (nid === undefined) {
        continue;
      }
      // 先清状态再 cancel：cancel 即便抛异常，也不会留下"映射还在但通知已没了"的状态——
      // 那种状态下同 id 再次下载会走 updateOnly，而 updateOnly 对不存在的通知是静默失败的。
      this.dlNotifyIds.delete(itemId);
      this.dlLastPct.delete(itemId);
      this.dlFinished.delete(itemId);
      this.dlLastAt.delete(itemId);
      notificationManager.cancel(nid).then(() => {
        LogUtil.info(TAG, 'download notify recycled id=' + nid + ' (no progress ' +
          DL_REAP_IDLE_MS + 'ms)');
      }).catch((err: Error) => {
        LogUtil.warn(TAG, 'download notify cancel failed id=' + nid + ': ' + JSON.stringify(err));
      });
    }
  }

  // ==================== 本地 HTTP server (keep-alive) ====================

  private startHttpServer(): void {
    // API 24 起 TCPSocketServer 经工厂方法创建(类本身不再直接导出)
    const server = socket.constructTCPSocketServerInstance();
    this.tcpServer = server;
    // feat(appclone): 按分身索引错开端口段（主应用 23333，分身 N = 23333 + N*10）。
    // 段内仍保留 PORT_RETRY 次 +1 重试：端口被系统占用时不至于整套失联。
    const basePort: number = LISTEN_PORT + this.appIndex * APPCLONE_PORT_STEP;
    LogUtil.info(TAG, `app clone: index=${this.appIndex}, basePort=${basePort}, ` +
      `filesDir=${this.context !== undefined ? this.context.filesDir : 'unknown'}`);
    this.tryListen(server, basePort, PORT_RETRY);
  }

  private tryListen(server: socket.TCPSocketServer, port: number, retry: number): void {
    // 使用 promise 形态的 listen(callback 形态返回 void,不可链式 .catch)
    server.listen({ address: '127.0.0.1', port: port, family: 1 }).then(() => {
      this.port = port;
      LogUtil.info(TAG, `media bridge listening on 127.0.0.1:${port} (keep-alive + long-poll)`);
      // feat(appclone): 把**实际**监听端口落盘（不是 basePort，因为可能有 +1 重试），
      // preload 在 renderer 进程里读这个文件就知道自己该连哪。
      this.persistBridgePort(port);
      server.on('connect', (client: socket.TCPSocketConnection) => {
        // perf-v10: 自增连接号(不依赖 clientId 语义), 连接级解析状态闭包持有
        this.connSeq += 1;
        const cid: number = this.connSeq;
        const st: ConnState = {
          client: client,
          buf: new Uint8Array(0),
          holding: false,
          lastActive: Date.now(),
          hdrLogged: false
        };
        this.conns.set(cid, st);
        LogUtil.info(TAG, `media bridge conn opened id=${cid}, total=${this.conns.size}`);
        client.on('message', (value: socket.SocketMessageInfo) => {
          this.onConnData(cid, value);
        });
        client.on('close', () => {
          this.cleanupConn(cid, 'peer-close');
        });
      });
    }).catch((err: BusinessError) => {
      LogUtil.warn(TAG, `listen ${port} failed: ${JSON.stringify(err)}`);
      if (retry > 0) {
        // 段内 +1 重试；因为 STEP=10 > PORT_RETRY=8，永远不会越界撞进下一个分身的端口段
        this.tryListen(server, port + 1, retry - 1);
      }
    });
  }

  // feat(appclone): 端口落盘 —— preload 跑在 renderer 进程里，拿不到 ArkTS 的 appIndex，
  // 但能读同一个沙箱里的文件（filesDir 按分身隔离，不会串）。
  // 内容两行：第 1 行端口，第 2 行分身索引（供 preload 打日志对账）。
  // 失败只降级为 warn：preload 侧还有 /proc 反推和默认 23333 两级兜底。
  private persistBridgePort(port: number): void {
    if (this.context === undefined) {
      return;
    }
    const path: string = this.context.filesDir + APPCLONE_PORT_FILE;
    try {
      const file = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, port.toString() + '\n' + this.appIndex.toString() + '\n');
      } finally {
        fileIo.closeSync(file);
      }
      LogUtil.info(TAG, `bridge port persisted: ${path} -> ${port} (appIndex=${this.appIndex})`);
    } catch (e) {
      LogUtil.warn(TAG, 'persist bridge port failed: ' + JSON.stringify(e));
    }
  }

  // perf-v10: 连接收包 —— 累积字节, 组包完整请求后逐个处理
  private onConnData(cid: number, value: socket.SocketMessageInfo): void {
    const st = this.conns.get(cid);
    if (st === undefined) {
      return;
    }
    try {
      st.lastActive = Date.now();
      const chunk = new Uint8Array(value.message as ArrayBuffer);
      // feat(dlnotify-v3): 字节级探针——server 实际收到的原始数据形态(前 80 字节, 控制字符转义)。
      // feat(dlnotify-probe): 受 DL_PROBE 控制，默认关（省日志）。
      if (DL_PROBE) {
        LogUtil.info(TAG, `conn#${cid} recv ${chunk.length}B: ${this.previewBytes(chunk, 80)}`);
      }
      st.buf = this.concatU8(st.buf, chunk);
      this.processBuffer(cid, st);
    } catch (err) {
      LogUtil.error(TAG, 'onConnData failed: ' + JSON.stringify(err));
    }
  }

  // feat(dlnotify-v3): 字节预览(前 max 字节; 可打印 ASCII 原样, \r\n 转义, 其余 \xNN)
  private previewBytes(u8: Uint8Array, max: number): string {
    let out = '';
    const n = u8.length < max ? u8.length : max;
    for (let i = 0; i < n; i++) {
      const b = u8[i];
      if (b === 13) {
        out += '\\r';
      } else if (b === 10) {
        out += '\\n';
      } else if (b >= 32 && b < 127) {
        out += String.fromCharCode(b);
      } else {
        let hex = b.toString(16);
        if (hex.length < 2) {
          hex = '0' + hex;
        }
        out += '\\x' + hex;
      }
    }
    if (u8.length > max) {
      out += '...(total ' + u8.length + ')';
    }
    return out;
  }

  private processBuffer(cid: number, st: ConnState): void {
    // guard 仅防御性上限(每步 consumed ≥ 4, 理论必收敛); 128 足以覆盖真实场景的成批请求
    let guard = 0;
    while (!st.holding && guard < 128) {
      guard += 1;
      const parsed = this.tryParseRequest(st.buf);
      if (parsed === undefined) {
        // feat(dlnotify-v4): 有字节但拼不出完整请求 → 打一次原始请求行(每连接仅一次)
        this.logStallHeader(cid, st);
        break;
      }
      st.buf = this.sliceFrom(st.buf, parsed.consumed);
      // feat(dlnotify-v3): 解析结果探针——每条完整解析的请求(method/path/body长/close)
      if (DL_PROBE) {
        LogUtil.info(TAG, `parsed#${cid}: ${parsed.method} ${parsed.path} body=${parsed.body.length}B close=${parsed.closeRequested ? 1 : 0}`);
      }
      this.dispatchRequest(cid, st, parsed.method, parsed.path, parsed.body, parsed.closeRequested);
    }
  }

  // feat(dlnotify-v4): stall 请求行探针 —— 只在「缓冲里有字节、却拼不出完整请求」时打一次。
  // 为什么需要：v3 的 conn# 只预览**单包**前 80 字节，不跨包累积；TCP 一旦把请求行切碎，
  // 「字节里找不到 /download/progress」就只证明分片，不能证明没发（性能线 2026-11-05 指出）。
  // 判据分层：有 CRLF 说明请求行已完整、只是 body 没齐 → 打出该行即可锁定 path；
  //           攒到 512B 仍无 CRLF 属异常流量 → 打前 512B 原始字节。
  // 正常解析成功的请求**不经过这里**，日志量与 v3 持平。
  private logStallHeader(cid: number, st: ConnState): void {
    if (st.hdrLogged || st.buf.length === 0) {
      return;
    }
    const n: number = st.buf.length;
    let crlf: number = -1;
    for (let i = 0; i + 1 < n; i++) {
      if (st.buf[i] === 13 && st.buf[i + 1] === 10) {
        crlf = i;
        break;
      }
    }
    if (crlf >= 0) {
      // 请求行完整、body 未收齐（TCP 分片）——打请求行，直接证伪「path 没发出」
      st.hdrLogged = true;
      const end: number = crlf < 512 ? crlf : 512;
      LogUtil.info(TAG,
        `conn#${cid} stall-line (${n}B pending): ${this.previewBytes(this.sliceRange(st.buf, 0, end), 512)}`);
      return;
    }
    if (n >= 512) {
      // 512B 里连一个 CRLF 都没有 —— 异常流量（非 HTTP 或行超长），打原始前缀
      st.hdrLogged = true;
      LogUtil.info(TAG, `conn#${cid} stall-raw (${n}B, no CRLF): ${this.previewBytes(st.buf, 512)}`);
    }
    // n < 512 且无 CRLF：请求行还没收全，等下一片，不置位、不打（避免把正常分片误报成异常）
  }

  // perf-v10: 从缓冲中尝试解析一条完整请求(header \r\n\r\n + Content-Length body)
  private tryParseRequest(buf: Uint8Array): ParsedRequest | undefined {
    const n = buf.length;
    if (n < 4) {
      return undefined;
    }
    let headerEnd = -1;
    for (let i = 0; i + 3 < n; i++) {
      if (buf[i] === 13 && buf[i + 1] === 10 && buf[i + 2] === 13 && buf[i + 3] === 10) {
        headerEnd = i;
        break;
      }
    }
    if (headerEnd < 0) {
      // 头部未收齐; 超出硬上限视为异常流量, 整段消费并要求关闭
      if (n > CONN_BUF_LIMIT) {
        const junk: ParsedRequest = {
          consumed: n, method: 'BAD', path: '/bad', body: '', closeRequested: true
        };
        return junk;
      }
      return undefined;
    }
    const headerText = this.decodeBytes(this.sliceRange(buf, 0, headerEnd));
    const firstLineEnd = headerText.indexOf('\r\n');
    const requestLine = firstLineEnd >= 0 ? headerText.substring(0, firstLineEnd) : headerText;
    const parts = requestLine.split(' ');
    if (parts.length < 2) {
      const bad: ParsedRequest = {
        consumed: headerEnd + 4, method: 'BAD', path: '/bad', body: '', closeRequested: true
      };
      return bad;
    }
    const method = parts[0];
    const path = parts[1];
    let needBody = 0;
    const clMatch = /\r\nContent-Length:\s*(\d+)/i.exec(headerText);
    if (clMatch) {
      needBody = parseInt(clMatch[1]);
    }
    const total = headerEnd + 4 + needBody;
    if (n < total) {
      // body 未收齐(TCP 分片)——等下一片
      return undefined;
    }
    let body = '';
    if (needBody > 0) {
      body = this.decodeBytes(this.sliceRange(buf, headerEnd + 4, total));
    }
    const closeRequested = /Connection:\s*close/i.test(headerText);
    const req: ParsedRequest = {
      consumed: total,
      method: method,
      path: path,
      body: body,
      closeRequested: closeRequested
    };
    return req;
  }

  private dispatchRequest(cid: number, st: ConnState, method: string, path: string, body: string, closeRequested: boolean): void {
    // feat(dlnotify-v3): dispatch 入口探针——与 parsed 双保险(区分"解析后异常"与"分支未命中")
    if (DL_PROBE) {
      LogUtil.info(TAG, `dispatch#${cid}: ${method} ${path} close=${closeRequested ? 1 : 0}`);
    }
    if (method === 'POST' && path.startsWith('/media/status')) {
      let payload: MediaStatusPayload = {};
      try {
        payload = JSON.parse(body) as MediaStatusPayload;
      } catch (e) {
        // fix(v3.2): 解析失败附带 body 预览, 便于定位提取/编码问题
        LogUtil.error(TAG, `bad json (${body.length}B): ${body.substring(0, 150)}`);
        this.respond(cid, st.client, 400, '{"error":"bad json"}', closeRequested);
        return;
      }
      this.handleMediaStatus(payload);
      this.respond(cid, st.client, 200, '{"ok":true}', closeRequested);
    } else if (method === 'POST' && path.startsWith('/notify')) {
      // fix(notify): 站内通知转发——preload 检测到 B 站站内通知(如新消息)时,
      // 经此路由转成系统通知(通知中心统一样式),点击后拉起应用主窗。
      let payload: NotifyPayload = {};
      try {
        payload = JSON.parse(body) as NotifyPayload;
      } catch (e) {
        LogUtil.error(TAG, `bad json (${body.length}B): ${body.substring(0, 150)}`);
        this.respond(cid, st.client, 400, '{"error":"bad json"}', closeRequested);
        return;
      }
      this.publishSystemNotification(payload);
      this.respond(cid, st.client, 200, '{"ok":true}', closeRequested);
    } else if (method === 'POST' && path.startsWith('/download/progress')) {
      // feat(dlnotify-v1): 主进程下载进度 → 系统下载模板通知(圆环进度)。
      let payload: DownloadProgressPayload = {};
      try {
        payload = JSON.parse(body) as DownloadProgressPayload;
      } catch (e) {
        LogUtil.error(TAG, `bad json (${body.length}B): ${body.substring(0, 150)}`);
        this.respond(cid, st.client, 400, '{"error":"bad json"}', closeRequested);
        return;
      }
      this.handleDownloadProgress(payload);
      this.respond(cid, st.client, 200, '{"ok":true}', closeRequested);
    } else if (method === 'POST' && path.startsWith('/share/page')) {
      // feat(share-card): preload 1s 页面轮询——上报"当前窗口在哪一页"。
      // 与 /media/status 分开的原因：空间页/直播页/全屏图片**没有 video 元素**，
      // report() 会在 `if (!v) return` 处早退，永远报不上来。
      let payload: PageReport = {};
      try {
        payload = JSON.parse(body) as PageReport;
      } catch (e) {
        LogUtil.error(TAG, `bad json (${body.length}B): ${body.substring(0, 150)}`);
        this.respond(cid, st.client, 400, '{"error":"bad json"}', closeRequested);
        return;
      }
      // feat(quickbar-v2): 播放窗关闭 → 任务栏进度条回收。
      // fix(quickbar-reap): 这条路实测**不会被触发** —— 关播放窗时 libelectron 直接销毁 webview，
      // 网页的 pagehide/beforeunload 不跑（全库 `kind='gone'` 0 条、`onWebDestroy` 0 条）。
      // 真正生效的是下面的心跳续期 + QuickBarProgress 里的 12s 超时。
      const pageUrl: string = payload.url !== undefined ? payload.url : '';
      const isPlayerPage: boolean = MediaSessionAdapter.isPlayerPageUrl(pageUrl);
      if (payload.kind === 'gone' && isPlayerPage) {
        QuickBarProgress.onPlayerClosed();
      } else if (isPlayerPage) {
        // 播放窗的 pageTick 心跳：1s 轮询、变化或 5s 必发一条，与视频是否在播无关。
        // 最小化时心跳照跑 → 进度条保留（符合"最小化不回收"）；关窗 → 心跳断 → 12s 后回收。
        QuickBarProgress.keepAlive();
      }
      try {
        ShareMetaService.onPageReport(payload);
      } catch (eSp) {
        LogUtil.warn(TAG, 'share/page failed: ' + JSON.stringify(eSp));
      }
      // feat(tray-state): 播放窗/直播窗开关 → 托盘菜单里「播放/暂停」「小窗」「静音」三项
      // 出现或消失（鸿蒙托盘菜单项没有 disabled 字段，只能这个等价做法）。
      // StatusBarManagerAdapter 内部有状态去重，这里 5s 一次心跳不会反复重建菜单。
      try {
        Inject.getOrCreate(StatusBarManagerAdapter).updateMenuForPlayerState(
          ShareMetaService.hasPlayerWindow());
      } catch (eMenu) {
      }
      this.respond(cid, st.client, 200, '{"ok":true}', closeRequested);
    } else if (method === 'GET' && path.startsWith('/probe')) {
      // preload 探针: 确认渲染进程→ArkTS 回环可达; query 可带事件明细
      // (v3: event=hello/found/diag/hooked/unload, 附 id/top/href/title/frames 实例信息)。
      const qIdx = path.indexOf('?');
      const query = qIdx >= 0 ? path.substring(qIdx + 1) : '';
      if (query.length > 0) {
        let decoded = query;
        try {
          decoded = decodeURIComponent(query.replace(/\+/g, ' '));
        } catch (e) {
        }
        LogUtil.info(TAG, 'probe event: ' + decoded);
        // fix(splash-v6): 网页开屏就绪信号 → AppStorage 广播 → Index 的 logo 覆盖层渐隐
        // (跨模块通道: web_engine adapter 写, electron 模块 Index 读)。
        if (query.indexOf('event=splash') >= 0) {
          try {
            AppStorage.setOrCreate('splashReady', true);
            LogUtil.info(TAG, 'splashReady broadcast to AppStorage');
          } catch (e) {
            LogUtil.error(TAG, 'splashReady broadcast failed: ' + JSON.stringify(e));
          }
        }
        // feat(decor-theme v1): 网页侧主题 → 系统三键颜色。
        // 为什么需要：三键是系统绘制的，此前只在建窗时按系统深浅色设过 DARK，
        // 系统深色 + 主窗浅色时按钮仍是白色，浅色背景上完全看不见。
        // 只存两个布尔值（主窗/播放窗），由各窗口的 WebAbility 每秒读一次 AppStorage 应用。
        if (query.indexOf('event=theme-decor') >= 0) {
          let mainDark: number = -1;
          let playerDark: number = -1;
          const dparts: string[] = query.split('&');
          for (let di = 0; di < dparts.length; di++) {
            const dkv: string = dparts[di];
            const deq: number = dkv.indexOf('=');
            if (deq < 0) {
              continue;
            }
            const dk: string = dkv.substring(0, deq);
            const dv: string = dkv.substring(deq + 1);
            if (dk === 'main') {
              mainDark = (dv === '1') ? 1 : 0;
            } else if (dk === 'player') {
              playerDark = (dv === '1') ? 1 : 0;
            }
          }
          try {
            if (mainDark >= 0) {
              AppStorage.setOrCreate('biliDecorMainDark', mainDark);
            }
            if (playerDark >= 0) {
              AppStorage.setOrCreate('biliDecorPlayerDark', playerDark);
            }
            LogUtil.info(TAG, `decor theme <- main=${mainDark} player=${playerDark}`);
          } catch (eDt) {
            LogUtil.warn(TAG, 'decor theme apply failed: ' + JSON.stringify(eDt));
          }
        }
        // feat(mini-ctrl v2, 2026-11-06): 小窗系统三键跟随播放控件显隐。
        //   页面侧改为直接观察播放器根节点的 class（`player.fe08700c.css` 实证）：
        //     `.app_player.screen_mini`            = 当前是小窗
        //     `.app_player--active / --deactive`   = 控件显示 / 已收起
        //   变化即上报 v=0|1 与 mini=0|1，与控件完全同步（v1 靠"鼠标 3s 无操作"猜，
        //   实测收得晚 2s、出得晚 1s）。
        if (query.indexOf('event=ctrlvis') >= 0) {
          let ctrlVis: number = -1;
          let miniMode: number = -1;
          const cparts: string[] = query.split('&');
          for (let ci = 0; ci < cparts.length; ci++) {
            const cpart: string = cparts[ci];
            if (cpart === 'v=1') {
              ctrlVis = 1;
            } else if (cpart === 'v=0') {
              ctrlVis = 0;
            } else if (cpart === 'mini=1') {
              miniMode = 1;
            } else if (cpart === 'mini=0') {
              miniMode = 0;
            }
          }
          try {
            if (ctrlVis >= 0) {
              AppStorage.setOrCreate('biliMiniCtrl', ctrlVis);
            }
            if (miniMode >= 0) {
              AppStorage.setOrCreate('biliMiniMode', miniMode);
            }
            LogUtil.info(TAG, 'mini ctrl <- vis=' + ctrlVis + ' mini=' + miniMode);
          } catch (eCv2) {
            LogUtil.warn(TAG, 'mini ctrl apply failed: ' + JSON.stringify(eCv2));
          }
        }
      } else {
        LogUtil.info(TAG, 'probe from preload reached server');
      }
      this.respond(cid, st.client, 200, '{"ok":true}', closeRequested);
    } else if (method === 'GET' && path.startsWith('/media/device')) {
      // fix(pad-pause v1): 设备形态查询——preload 启动时拉一次，用于"平板专属行为"开关。
      // 为什么让网页问原生：网页侧拿不到 deviceType（UA 里没有平板/PC 之分），
      // 而"窗口隐藏即暂停"这类行为在 PC 上会破坏 B 站小窗的后台续播，必须精确区分。
      let isTablet = (deviceInfo.deviceType === 'tablet');
      this.respond(cid, st.client, 200,
        '{"tablet":' + (isTablet ? 'true' : 'false') + ',"device":"' + deviceInfo.deviceType + '"}',
        closeRequested);
    } else if (method === 'GET' && path.startsWith('/media/commands')) {
      // fix(avsession-v3): 目标化命令响应——附活跃实例 id。(v4: 长轮询)
      const qIdx = path.indexOf('?');
      const query = qIdx >= 0 ? path.substring(qIdx + 1) : '';
      let ackVal = -1;
      let waitVal = 0;
      const parts = query.split('&');
      for (let i = 0; i < parts.length; i++) {
        const kv = parts[i];
        const eq = kv.indexOf('=');
        if (eq < 0) {
          continue;
        }
        const k = kv.substring(0, eq);
        const v = kv.substring(eq + 1);
        if (k === 'ack') {
          if (/^\d+$/.test(v)) {
            ackVal = parseInt(v);
          }
        } else if (k === 'wait') {
          if (/^\d+$/.test(v)) {
            waitVal = parseInt(v);
          }
        }
      }
      if (waitVal > LONGPOLL_MAX_WAIT) {
        waitVal = LONGPOLL_MAX_WAIT;
      }
      const hasNew = this.cmdSeq > ackVal;
      if (waitVal > 0 && !hasNew && !closeRequested) {
        // perf-v10: 长轮询——无新命令时挂起该连接, 命令到达(flushWaiters)或超时后响应
        st.holding = true;
        const holdMs: number = waitVal * 1000;
        const timerId: number = setTimeout(() => {
          this.releaseWaiter(cid);
        }, holdMs);
        this.waiters.push({ connId: cid, timer: timerId });
      } else {
        this.respondCommands(cid, st);
      }
    } else {
      // feat(dlnotify-v2): 未匹配路由可见化——诊断"请求到达但路由未命中"类问题(低频, 安全)
      LogUtil.info(TAG, 'unhandled request: ' + method + ' ' + path);
      this.respond(cid, st.client, 404, '{}', closeRequested);
    }
  }

  // perf-v10: 组装命令响应(带长轮询能力标记)
  private respondCommands(cid: number, st: ConnState): void {
    const resp: CommandsResponse = {
      target: this.lastActiveIid,
      cmds: this.recentCommands,
      lp: 1
    };
    this.respond(cid, st.client, 200, JSON.stringify(resp), false);
  }

  // perf-v10: 长轮询超时释放
  private releaseWaiter(cid: number): void {
    let idxFound = -1;
    for (let i = 0; i < this.waiters.length; i++) {
      if (this.waiters[i].connId === cid) {
        idxFound = i;
        break;
      }
    }
    if (idxFound >= 0) {
      this.waiters.splice(idxFound, 1);
    }
    const st = this.conns.get(cid);
    if (st !== undefined) {
      st.holding = false;
      this.respondCommands(cid, st);
      this.processBuffer(cid, st);
    }
  }

  // perf-v10: 命令到达时立即唤醒全部挂起请求(目标过滤由 preload 端做, 与旧协议一致)
  private flushWaiters(): void {
    if (this.waiters.length === 0) {
      return;
    }
    const list = this.waiters;
    this.waiters = [];
    for (let i = 0; i < list.length; i++) {
      const w = list[i];
      try {
        clearTimeout(w.timer);
      } catch (e) {
      }
      const st = this.conns.get(w.connId);
      if (st !== undefined) {
        st.holding = false;
        this.respondCommands(w.connId, st);
        this.processBuffer(w.connId, st);
      }
    }
  }

  // perf-v10: 连接清理(对端关闭 / 发送失败 / 主动关闭)
  private cleanupConn(cid: number, reason: string): void {
    const st = this.conns.get(cid);
    if (st === undefined) {
      return;
    }
    let idxFound = -1;
    for (let i = 0; i < this.waiters.length; i++) {
      if (this.waiters[i].connId === cid) {
        idxFound = i;
        break;
      }
    }
    if (idxFound >= 0) {
      try {
        clearTimeout(this.waiters[idxFound].timer);
      } catch (e) {
      }
      this.waiters.splice(idxFound, 1);
    }
    this.conns.delete(cid);
    LogUtil.info(TAG, `media bridge conn closed id=${cid} (${reason}), total=${this.conns.size}`);
  }

  // perf-v10: 响应(keep-alive 语义; closeAfter=true 时发送完成后关闭连接)
  private respond(cid: number, client: socket.TCPSocketConnection, code: number, body: string, closeAfter: boolean): void {
    // feat(dlnotify-v3): 响应探针——钉死"谁在响应/响应内容前缀/是否关连接"(local-close 来源可见)
    if (DL_PROBE) {
      LogUtil.info(TAG, `respond#${cid}: code=${code} closeAfter=${closeAfter ? 1 : 0} body=${body.substring(0, 50)}`);
    }
    const bodyBytes = this.encodeUtf8(body);
    const header =
      `HTTP/1.1 ${code} ${code === 200 ? 'OK' : 'ERR'}\r\n` +
      'Content-Type: application/json; charset=utf-8\r\n' +
      `Content-Length: ${bodyBytes.byteLength}\r\n` +
      'Access-Control-Allow-Origin: *\r\n' +
      `Connection: ${closeAfter ? 'close' : 'keep-alive'}\r\n\r\n`;
    const merged = this.concatBytes(this.encodeUtf8(header), bodyBytes);
    client.send({ data: merged }).then(() => {
      if (closeAfter) {
        this.closeConn(cid);
      }
    }).catch((err: Error) => {
      LogUtil.warn(TAG, 'respond send failed: ' + JSON.stringify(err));
      // perf-v10: 发送失败说明连接已不可用——兜底清理, 释放等待表
      this.closeConn(cid);
    });
  }

  private closeConn(cid: number): void {
    const st = this.conns.get(cid);
    if (st !== undefined) {
      try {
        st.client.close().catch(() => {
        });
      } catch (e) {
      }
    }
    this.cleanupConn(cid, 'local-close');
  }

  // perf-v10: 字节工具 —— 连接解码(每调用新建 decoder, 流式接口在本实现中只用于
  // 一次性完整切片, 无跨请求残留问题)
  private decodeBytes(u8: Uint8Array): string {
    const td = util.TextDecoder.create('utf-8');
    return td.decodeWithStream(u8);
  }

  private concatU8(a: Uint8Array, b: Uint8Array): Uint8Array {
    const merged = new Uint8Array(a.length + b.length);
    merged.set(a, 0);
    merged.set(b, a.length);
    return merged;
  }

  // [from, to) 手动拷贝(避免依赖 TypedArray.slice 的引擎实现差异)
  private sliceRange(buf: Uint8Array, from: number, to: number): Uint8Array {
    const out = new Uint8Array(to - from);
    for (let i = 0; i < out.length; i++) {
      out[i] = buf[from + i];
    }
    return out;
  }

  private sliceFrom(buf: Uint8Array, from: number): Uint8Array {
    return this.sliceRange(buf, from, buf.length);
  }

  private encodeUtf8(text: string): ArrayBuffer {
    // ArkTS 无全局 TextEncoder,使用 @ohos.util.TextEncoder
    const u8: Uint8Array = this.encoder.encodeInto(text);
    return u8.buffer as ArrayBuffer;
  }

  private concatBytes(a: ArrayBuffer, b: ArrayBuffer): ArrayBuffer {
    const ua = new Uint8Array(a);
    const ub = new Uint8Array(b);
    const merged = new Uint8Array(ua.length + ub.length);
    merged.set(ua, 0);
    merged.set(ub, ua.length);
    return merged.buffer as ArrayBuffer;
  }

  // ==================== 性能采样 (perf-v10) ====================

  private startPerfSampler(): void {
    // perf-v10.4: 默认关闭——hidebug 在发布态不可用，见文件头常量注释。
    // 真正的 CPU/PSS 数据走 preload 的 procperf（/proc 直读）。
    if (!PERF_SAMPLE_ENABLED) {
      return;
    }
    if (this.perfTimer !== -1) {
      return;
    }
    // 每 15s 采样一次: 进程 CPU% / Top3 线程 CPU / PSS。开销可忽略(单次读取 ~µs)。
    this.perfTimer = setInterval(() => {
      this.samplePerf();
    }, 15000);
  }

  private samplePerf(): void {
    try {
      let cpu: number = -1;
      try {
        cpu = hidebug.getCpuUsage();
      } catch (e1) {
      }
      let pssMb: number = -1;
      try {
        pssMb = Math.round(Number(hidebug.getPss()) / 1048576);
      } catch (e2) {
      }
      let topStr: string = '';
      try {
        topStr = this.perfTop3(hidebug.getAppThreadCpuUsage());
      } catch (e3) {
      }
      LogUtil.info(TAG, `perf: cpu=${cpu}% pss=${pssMb}MB top3=[${topStr}]`);
    } catch (e) {
    }
  }

  // perf-v10: 取线程 CPU 占用 Top3(手动选择, 不使用 sort 回调——零类型兼容风险)
  private perfTop3(threads: Array<hidebug.ThreadCpuUsage>): string {
    const n = threads.length;
    const chosen: Array<number> = [];
    for (let round = 0; round < 3; round++) {
      let best = -1;
      let bestVal = -1;
      for (let i = 0; i < n; i++) {
        let skip = false;
        for (let c = 0; c < chosen.length; c++) {
          if (chosen[c] === i) {
            skip = true;
            break;
          }
        }
        if (skip) {
          continue;
        }
        const v = threads[i].cpuUsage;
        if (v > bestVal) {
          bestVal = v;
          best = i;
        }
      }
      if (best < 0) {
        break;
      }
      chosen.push(best);
    }
    const parts: Array<string> = [];
    for (let c = 0; c < chosen.length; c++) {
      const t = threads[chosen[c]];
      parts.push(`${t.threadId}:${t.cpuUsage.toFixed(1)}`);
    }
    return parts.join(',');
  }

  stop(): void {
    if (this.tcpServer !== undefined) {
      this.tcpServer.close();
      this.tcpServer = undefined;
    }
    if (this.perfTimer !== -1) {
      clearInterval(this.perfTimer);
      this.perfTimer = -1;
    }
    // perf-v10: 仅清理计时器, 不做响应(server 已在关闭中); 连接表清空
    for (let i = 0; i < this.waiters.length; i++) {
      try {
        clearTimeout(this.waiters[i].timer);
      } catch (e) {
      }
    }
    this.waiters = [];
    this.conns.clear();
    this.destroySession();
  }
}
