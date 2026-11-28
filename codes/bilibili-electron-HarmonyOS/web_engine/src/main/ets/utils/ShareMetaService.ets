// feat(share-card): 碰一碰/隔空传送「带封面大卡」数据服务 (2026-10-18)
//
// 背景：原先只传一条 HYPERLINK，手机端碰一碰界面只有一个图标。
// 官方客户端传的是「封面 + 标题 + 作者·播放量」的沉浸式大卡（主人提供了截图），
// 依据官方文档：SharedRecord 同时给 title/description/thumbnailUri 时，系统会选大卡模板。
//
// 本服务的职责（全部在**碰一碰回调之外**完成，回调里只取缓存，守住 3 秒铁律）：
//   1) 接收两路页面信息（都带窗口标识 iid）：
//      · preload 的 1s 页面轮询（POST /share/page）——空间/直播/番剧/专栏/搜索/全屏图片
//      · 媒体桥的 /media/status（播放页有 video）——附带 cover
//   2) 变化时懒加载元数据：
//      · 视频 → api.bilibili.com/x/web-interface/view   （标题/封面/UP主/播放量）
//      · UP主 → api.bilibili.com/x/web-interface/card   （昵称/头像/粉丝/投稿/获赞）
//      · 直播 → api.live.bilibili.com/room/v1/Room/get_info
//      · 番剧 → api.bilibili.com/pgc/view/web/season     （season_id 或 ep_id 均可）
//      · 专栏/搜索/动态 → 无公开免签接口，直接合成"链接卡"（用页面标题）
//   3) 下载封面/头像 → 压缩成 JPEG → 写 filesDir → 得到 thumbnailUri（本地文件 URI）
//   4) 生成 b23 短链（长链在手机端除视频外都会跳浏览器，主人实测）：
//      · 视频：https://b23.tv/<BV号> 直接 302，无需接口（已实测）
//      · 其余站内页：POST api.bilibili.com/x/share/click
//        - UP主：share_id=main.space-total.more.0.click, oid=<mid>
//        - 任意：share_id=public.webview.0.0.pv,       oid=<完整 bilibili 链接>
//        （视频/空间/直播/番剧/专栏/搜索/动态 七类均已在 2026-10-18 实机联网验证）
//
// ===== 2026-10-18 v2 修复（主人实测反馈）=====
//  B1 「评论图片放大后碰一碰，还是传当前视频」
//     → B 站评论图片查看器（.v_gallery--screen--pic）把图放在 **background-image** 上，
//       不是 <img>；上一版只找 <img>，永远命中不了。已改为「Gallery 优先 + 中心命中兜底」。
//  B2 「关掉播放页后碰直播页，还是传播放页的视频」
//     → 旧实现把页面状态塞进 main/player/other 三个**全局桶**，playerPage 一旦有值就永不清空，
//       且 tracker.html 隐藏窗口会把直播页冲掉。已改为「按窗口(iid)分桶 + 心跳存活判定」：
//       每个窗口每 5s 发一次心跳，20s 没心跳视为窗口已关，其页面状态自动失效。
//  P  「番剧/影视、专栏、动态、搜索页」支持（新需求）。

import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import common from '@ohos.app.ability.common';
import LogUtil from './LogUtil';

const TAG: string = 'ShareMeta';
// 短链接口要求 build > 5520400；buvid 任意非空即可（官方文档原话：形同虚设）
const SHARE_BUILD: string = '7700300';
const SHARE_BUVID: string = 'A1B2C3D4E5F60718293A4B5C6D7E8F90infoc';
// 窗口存活判定：preload 心跳 5s 一次，超过 15s（≈3 次心跳）视为窗口已关闭/页面已换。
// 取值权衡：太大 → 关掉播放页后一段时间内仍可能选中旧视频；太小 → 页面卡顿漏一次心跳就误判。
const ALIVE_MS: number = 15000;
// feat(share-rect): 几何匹配容差（物理像素）。两侧来源不同（renderer 的 screenX 与
// 系统的 windowRect），存在几像素的取整差；60px 足够覆盖而无误配风险。
const RECT_TOL: number = 60;

// preload POST /share/page 的原始载荷
export interface PageReport {
  iid?: string;    // 窗口标识（preload 每次文档加载生成，同一窗口内稳定）
  url?: string;
  kind?: string;   // video / space / live / image / season / read / search / dynamic / other / gone
  id?: string;     // bvid / mid / roomId / season_id / cv号 / 关键词
  img?: string;    // 全屏图片 URL（kind=image 时）
  title?: string;
  vis?: number;    // 1 = 页面不可见（最小化/切后台）——不参与碰一碰候选
  // feat(share-window): ArkTS 窗口 id（由 URL 的 `__arkwid` 带来）。
  // ⚠️ 2026-10-18 实测：该通道**从未生效**（awid 恒 -1）——窗口 URL 由 libelectron 内部
  //    决定，ArkTS 的 startUri 恒为空，注入点落空。保留字段以兼容将来可能的注入，
  //    但真正的映射改用下面的几何信息（renderer 与 ArkTS 都能拿到，且实测可用）。
  awid?: string;
  // feat(share-rect): 窗口几何（**物理像素**，与 ArkTS WindowProperties.windowRect 同尺度）。
  // renderer 侧取 window.screenX/screenY * devicePixelRatio；无装饰窗口下与 windowRect
  // 左上角重合，因此可作为"页面 ↔ 窗口"的匹配键（同时开播放页+直播页时靠它区分）。
  sx?: number;
  sy?: number;
  ow?: number;
  oh?: number;
}

// 窗口/页面矩形（物理像素，左上角 + 尺寸）
export interface PageRect {
  left: number;
  top: number;
  width: number;
  height: number;
}

export interface PageInfo {
  url: string;
  kind: string;
  id: string;
  img: string;
  title: string;
}

// 供分享适配器直接消费的卡片数据（回调中零 IO）
export interface ShareCard {
  ready: boolean;
  isImage: boolean;   // true: 以图片本体分享(IMAGE)；false: 链接(HYPERLINK)
  link: string;
  uri: string;        // isImage 时的本地文件 uri
  title: string;
  description: string;
  thumbUri: string;   // 本地缩略图 uri（为空则系统用默认图标）
  key: string;
}

// 一个窗口（iid）的最新页面状态
interface PageEntry {
  key: string;
  page: PageInfo;
  ts: number;
  isMain: boolean;
  hidden: boolean;   // 页面自己说"我不可见了"（最小化/切后台）——**直接出局**，不参与候选
  arkWid: number;    // ArkTS 窗口 id（-1 = 该页面还没上报/注入失败）
  // feat(share-rect): 该页面上报时的窗口几何（物理像素）；undefined = 老版本 preload 没带
  rect?: PageRect;
}

interface CardEntry {
  key: string;
  card: ShareCard;
}

// fix(share-thumb-cleanup v1): 缩略图落盘目录的清理条目（按 mtime 淘汰最老的）
interface ThumbEntry {
  name: string;
  mtime: number;
}

interface ViewOwner {
  name?: string;
  mid?: number;
}

interface ViewStat {
  view?: number;
  danmaku?: number;
}

interface ViewData {
  title?: string;
  pic?: string;
  owner?: ViewOwner;
  stat?: ViewStat;
  aid?: number;
  bvid?: string;
}

interface ViewResp {
  code?: number;
  data?: ViewData;
}

interface CardInfo {
  name?: string;
  face?: string;
  fans?: number;
}

interface UpCardData {
  card?: CardInfo;
  archive_count?: number;
  like_num?: number;
}

interface UpCardResp {
  code?: number;
  data?: UpCardData;
}

interface LiveRoomData {
  title?: string;
  user_cover?: string;
  keyframe?: string;
  area_name?: string;
}

interface LiveResp {
  code?: number;
  data?: LiveRoomData;
}

interface SeasonArea {
  name?: string;
}

interface SeasonNewEp {
  desc?: string;
}

interface SeasonStat {
  views?: number;
  favorites?: number;
}

interface SeasonData {
  title?: string;
  cover?: string;
  evaluate?: string;
  season_id?: number;
  areas?: SeasonArea[];
  new_ep?: SeasonNewEp;
  stat?: SeasonStat;
}

interface SeasonResp {
  code?: number;
  result?: SeasonData;
}

interface ShareClickData {
  content?: string;
}

interface ShareClickResp {
  code?: number;
  data?: ShareClickData;
}

function blankCard(): ShareCard {
  return {
    ready: false, isImage: false, link: '', uri: '', title: '', description: '', thumbUri: '', key: ''
  };
}

function blankPage(): PageInfo {
  return { url: '', kind: 'other', id: '', img: '', title: '' };
}

export class ShareMetaService {
  private static ctx: common.Context | undefined = undefined;
  // 按窗口(iid)分桶的页面状态（最多几个窗口，数组线性查找足够）
  private static pages: PageEntry[] = [];
  // feat(share-rect): windowId → 窗口矩形（由 ContinuationShareAdapter 枚举窗口时写入）。
  // 用途：把"被碰的 windowId"与"页面自报的屏幕坐标"接上——这是当前唯一实测可行的血缘通道。
  private static winRects: Map<number, PageRect> = new Map<number, PageRect>();
  // 卡片缓存：key = kind:id / image:<url>
  private static cards: CardEntry[] = [];

  // 防重复请求：正在准备的 key 集合（多个 key 可能并发，例如空间页+视频同时在准备）
  private static preparing: Set<string> = new Set<string>();
  // b23 短链缓存（key -> url）
  private static shortLinks: Map<string, string> = new Map<string, string>();
  // fix(share-shortlink-cap v1, 2026-11-27): 短链缓存只增不减（每个视频/空间一个 key），
  // 长会话会累积。封顶 200，超出按插入顺序淘汰最老的（Map 保序），只影响缓存命中，不改功能。
  private static readonly SHORT_LINK_MAX: number = 200;
  // fix(share-thumb-cleanup v1, 2026-11-27): 碰一碰缩略图落盘后从不清理——实机导出日志时
  // filesDir 里已有 **555 个 share_*.jpg / 52.4MB**（10-18 起累积）。这里只保留最新 20 张
  // （约 2-3MB，足够当前分享/播控封面使用），启动 2s 后清一次 + 每次新落盘后清一次。
  private static readonly THUMB_KEEP: number = 20;
  // 主窗是否可分享 → 通知 ContinuationShareAdapter 动态注册/注销监听
  private static shareableListener: (shareable: boolean) => void = (shareable: boolean) => {};
  // feat(avcover): 视频封面就绪通知（key = 'video:<bvid>'）——媒体桥先到、封面后到时的补投触发点
  private static coverListener: (key: string) => void = (key: string) => {};

  static init(ctx: common.Context): void {
    if (ShareMetaService.ctx === undefined) {
      ShareMetaService.ctx = ctx;
      LogUtil.info(TAG, 'init, filesDir=' + (ctx.filesDir !== undefined ? ctx.filesDir : ''));
      // fix(share-thumb-cleanup v1): 延迟 2s 清历史缩略图，避开启动首帧；只保留最新 THUMB_KEEP 张。
      setTimeout(() => {
        ShareMetaService.cleanupThumbs();
      }, 2000);
    }
  }

  // fix(share-thumb-cleanup v1): 清理 filesDir 下的 share_*.jpg，按 mtime 保留最新 THUMB_KEEP 张。
  // 只删自己命名的 share_ 前缀 + .jpg，不碰其他文件；任何异常只 warn，不影响分享主流程。
  private static cleanupThumbs(): void {
    const ctx: common.Context | undefined = ShareMetaService.ctx;
    if (ctx === undefined) {
      return;
    }
    try {
      const dir: string = ctx.filesDir;
      const names: string[] = fileIo.listFileSync(dir);
      const entries: ThumbEntry[] = [];
      for (let i = 0; i < names.length; i++) {
        const name: string = names[i];
        if (name.indexOf('share_') !== 0 || !name.endsWith('.jpg')) {
          continue;
        }
        try {
          const st: fileIo.Stat = fileIo.statSync(dir + '/' + name);
          entries.push({ name: name, mtime: st.mtime });
        } catch (eStat) {
        }
      }
      if (entries.length <= ShareMetaService.THUMB_KEEP) {
        return;
      }
      entries.sort((a: ThumbEntry, b: ThumbEntry) => a.mtime - b.mtime);
      const drop: number = entries.length - ShareMetaService.THUMB_KEEP;
      let removed: number = 0;
      for (let i = 0; i < drop; i++) {
        try {
          fileIo.unlinkSync(dir + '/' + entries[i].name);
          removed++;
        } catch (eUnlink) {
        }
      }
      LogUtil.info(TAG, 'thumb cleanup: kept=' + ShareMetaService.THUMB_KEEP +
        ', removed=' + removed + ', total=' + entries.length);
    } catch (e) {
      LogUtil.warn(TAG, 'thumb cleanup failed: ' + JSON.stringify(e));
    }
  }

  static setShareableListener(cb: (shareable: boolean) => void): void {
    ShareMetaService.shareableListener = cb;
    // 立即同步一次当前状态（监听方可能在页面已就绪后才注册）
    ShareMetaService.shareableListener(ShareMetaService.hasShareable(true));
  }

  // feat(avcover): 视频封面就绪回调注册（播控中心用）。key 形如 'video:BVxxxx'。
  static setCoverListener(cb: (key: string) => void): void {
    ShareMetaService.coverListener = cb;
  }

  // feat(avcover): 取某张已落盘缩略图的**沙箱文件路径**（tag = bvid / 'live<roomId>'）。
  // 为什么复用碰一碰的缩略图：那张图已经按 960x540 压好落盘，播控中心只需要再解码成 PixelMap，
  // 既不重复下载，也不受图片 CDN 的防盗链/超时影响。
  // 用「文件是否存在」而不是「卡片是否 ready」判定——卡片缓存只有 12 条且会被裁剪，
  // 但文件一直在，跨会话也能复用。
  static coverPathForTag(tag: string): string {
    const ctx: common.Context | undefined = ShareMetaService.ctx;
    if (ctx === undefined || tag.length === 0) {
      return '';
    }
    const path: string = ctx.filesDir + '/share_' + ShareMetaService.safeName(tag) + '.jpg';
    try {
      return fileIo.accessSync(path) ? path : '';
    } catch (e) {
      return '';
    }
  }

  // feat(share-rect): 记录某个 ArkTS 窗口当前的屏幕矩形（物理像素）。
  // 由 ContinuationShareAdapter 的窗口枚举填充；碰一碰回调取卡片时用它做几何匹配。
  static noteWindowRect(windowId: number, rect: PageRect): void {
    if (windowId > 0 && rect.width > 0 && rect.height > 0) {
      ShareMetaService.winRects.set(windowId, rect);
    }
  }

  static hasWindowRect(windowId: number): boolean {
    return ShareMetaService.winRects.has(windowId);
  }

  // 页面信息入口（preload 1s 轮询，每 5s 至少一次心跳）
  static onPageReport(r: PageReport): void {
    try {
      const url: string = r.url !== undefined ? r.url : '';
      // fix(share-b2): tracker.html 是直播间的**隐藏统计窗口**，它的 kind=other 会
      // 与直播窗交替上报、把直播页状态冲掉（实测日志 2026-10-18）。直接丢弃。
      if (url.indexOf('tracker.html') >= 0) {
        return;
      }
      const info: PageInfo = {
        url: url,
        kind: r.kind !== undefined ? r.kind : 'other',
        id: r.id !== undefined ? r.id : '',
        img: r.img !== undefined ? r.img : '',
        title: r.title !== undefined ? r.title : ''
      };
      const isMain: boolean = url.indexOf('index.html') >= 0;
      const key: string = r.iid !== undefined && r.iid.length > 0 ? r.iid : ('url:' + url);
      // feat(share-b2-fast): 关窗**快速通道**——页面卸载时自己喊一声 kind='gone'
      // （点 × / Ctrl+W / terminateSelf / Alt+F4 都会触发 pagehide），这里立刻删桶，
      // 不用再等 15s 心跳超时。心跳只兜"进程被强杀、来不及报丧"的情况。
      if (info.kind === 'gone') {
        const removed: PageEntry | undefined = ShareMetaService.removePage(key);
        LogUtil.info(TAG, `page gone wid=${key} wasMain=` + (removed !== undefined && removed.isMain));
        // 主窗走了 = 之前注册的碰一碰监听要撤掉（新页面若还可分享会重新注册）
        if (removed !== undefined && removed.isMain && ShareMetaService.isShareableKind(removed.page.kind)) {
          try {
            ShareMetaService.shareableListener(false);
          } catch (eL0) {
          }
        }
        return;
      }
      const hidden: boolean = r.vis === 1;
      // feat(share-window): ArkTS 窗口 id（preload 从 URL 的 __arkwid 读出）。
      // 缺失时给 -1，pickPage 会退回旧的"最新窗口"逻辑，不至于整个功能挂掉。
      let arkWid: number = -1;
      if (r.awid !== undefined && r.awid.length > 0) {
        const parsed: number = parseInt(r.awid, 10);
        if (!isNaN(parsed) && parsed > 0) {
          arkWid = parsed;
        }
      }
      const existed: PageEntry | undefined = ShareMetaService.findPageEntry(key);
      const wasMainShareable: boolean = existed !== undefined && existed.isMain &&
        ShareMetaService.isShareableKind(existed.page.kind);
      // feat(share-rect): 页面自报的窗口几何（物理像素）。缺失时沿用该 iid 的旧值，
      // 免得老 preload / 取不到 screenX 的页面把已知矩形抹掉。
      let rect: PageRect | undefined = undefined;
      if (r.sx !== undefined && r.sy !== undefined && r.ow !== undefined && r.oh !== undefined &&
        r.sx >= 0 && r.sy >= 0 && r.ow > 0 && r.oh > 0) {
        rect = { left: r.sx, top: r.sy, width: r.ow, height: r.oh };
      } else if (existed !== undefined) {
        rect = existed.rect;
      }
      ShareMetaService.upsertPage(key, info, isMain, hidden, arkWid, rect);
      // 主窗可分享性变化 → 通知注册方（避免每次心跳都回调）
      if (isMain) {
        const nowShareable: boolean = ShareMetaService.isShareableKind(info.kind) &&
          ShareMetaService.hasIdOrUrl(info);
        if (wasMainShareable !== nowShareable) {
          try {
            ShareMetaService.shareableListener(nowShareable);
          } catch (eL) {
          }
        }
      }
      // 诊断：页面切换只在变化时打一条（心跳不刷屏）
      if (existed === undefined || existed.page.kind !== info.kind || existed.page.id !== info.id ||
        existed.page.url !== info.url || existed.page.img !== info.img) {
        LogUtil.info(TAG, `page ${isMain ? 'main' : 'sub'} kind=${info.kind} id=${info.id}` +
          ` img=${info.img.length > 0 ? '1' : '0'} awid=${arkWid} iid=${key}` +
          ` rect=${rect !== undefined ? (rect.left + ',' + rect.top + ',' + rect.width + 'x' + rect.height) : 'none'}` +
          ` vis=${hidden ? 1 : 0} url=${info.url.substring(0, 80)}`);
      }
      // 预热元数据（网络/下载都在这里做，不进 3s 回调）
      ShareMetaService.prefetch(info);
    } catch (e) {
      LogUtil.warn(TAG, 'onPageReport failed: ' + JSON.stringify(e));
    }
  }

  // 媒体桥状态入口（播放页有 video 时会走这里，带 cover；比页面轮询更快更准）
  static onMediaStatus(url: string, title: string, cover: string, iid: string): void {
    if (url.length === 0) {
      return;
    }
    // 只认真正的播放页：主窗首页的预览 video 也走媒体桥，但那不是"正在看的视频"
    if (url.indexOf('player.html') < 0) {
      return;
    }
    const info: PageInfo = {
      url: url,
      kind: 'video',
      id: ShareMetaService.extractBvid(url),
      img: '',
      title: title
    };
    const key: string = iid.length > 0 ? iid : ('video:' + info.id);
    // fix(share-b1): 媒体桥每 5s 上报一次播放状态，会把同一窗口的页面类型**覆盖回 video**；
    // 而用户点开评论大图时页面轮询已把该窗口标成 image —— 于是"刚点开就碰"又变回视频。
    // 规则：页面轮询给出的更具体类型（image/space/live/season/...）优先，媒体桥只续命不覆盖。
    const existed: PageEntry | undefined = ShareMetaService.findPageEntry(key);
    if (existed !== undefined && existed.page.kind !== 'video' && existed.page.kind !== 'other') {
      existed.ts = Date.now();
      return;
    }
    // 媒体桥不带 awid / 几何（它走 /media/status），沿用该 iid 已有的值，别抹掉
    ShareMetaService.upsertPage(key, info, false,
      existed !== undefined ? existed.hidden : false,
      existed !== undefined ? existed.arkWid : -1,
      existed !== undefined ? existed.rect : undefined);
    ShareMetaService.prefetch(info);
  }

  private static findPageEntry(key: string): PageEntry | undefined {
    for (let i = 0; i < ShareMetaService.pages.length; i++) {
      if (ShareMetaService.pages[i].key === key) {
        return ShareMetaService.pages[i];
      }
    }
    return undefined;
  }

  // 删掉某个窗口的页面状态（关窗时由 preload 的 kind='gone' 触发）
  private static removePage(key: string): PageEntry | undefined {
    for (let i = 0; i < ShareMetaService.pages.length; i++) {
      if (ShareMetaService.pages[i].key === key) {
        const e: PageEntry = ShareMetaService.pages[i];
        ShareMetaService.pages.splice(i, 1);
        return e;
      }
    }
    return undefined;
  }

  private static upsertPage(key: string, page: PageInfo, isMain: boolean, hidden: boolean,
    arkWid: number, rect: PageRect | undefined): void {
    const now: number = Date.now();
    const e: PageEntry | undefined = ShareMetaService.findPageEntry(key);
    if (e !== undefined) {
      e.page = page;
      e.ts = now;
      e.hidden = hidden;
      // 主窗标记只由 index.html 决定（媒体桥也会写同一个窗口的条目）
      e.isMain = isMain || e.isMain;
      // awid 可能迟到（首帧心跳早于 URL 注入/解析），只在有新值时覆盖，别把已知值抹成 -1
      if (arkWid > 0) {
        e.arkWid = arkWid;
      }
      if (rect !== undefined) {
        e.rect = rect;
      }
      return;
    }
    ShareMetaService.pages.push({ key: key, page: page, ts: now, isMain: isMain, hidden: hidden,
      arkWid: arkWid, rect: rect });
    // 清掉过老的窗口条目，避免无限增长
    if (ShareMetaService.pages.length > 12) {
      const alive: PageEntry[] = [];
      for (let i = 0; i < ShareMetaService.pages.length; i++) {
        if (now - ShareMetaService.pages[i].ts <= ALIVE_MS * 3) {
          alive.push(ShareMetaService.pages[i]);
        }
      }
      ShareMetaService.pages = alive;
    }
  }

  private static findCard(key: string): ShareCard | undefined {
    for (let i = 0; i < ShareMetaService.cards.length; i++) {
      if (ShareMetaService.cards[i].key === key) {
        return ShareMetaService.cards[i].card;
      }
    }
    return undefined;
  }

  private static putCard(key: string, card: ShareCard): void {
    let replaced = false;
    for (let i = 0; i < ShareMetaService.cards.length; i++) {
      if (ShareMetaService.cards[i].key === key) {
        ShareMetaService.cards[i] = { key: key, card: card };
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      ShareMetaService.cards.push({ key: key, card: card });
    }
    if (ShareMetaService.cards.length > 12) {
      ShareMetaService.cards.splice(0, ShareMetaService.cards.length - 12);
    }
    // feat(avcover): 视频/直播卡（含封面）就绪 → 通知媒体适配器补投播控元数据。
    // 典型时序：打开播放页 → 媒体桥 0.2s 先到（无封面）→ view 接口 + 封面下载 1~2s 后到，
    // 没有这个回调，播控中心就会一直停在"无封面"直到下一次状态上报。
    if (card.ready && (key.indexOf('video:') === 0 || key.indexOf('live:') === 0)) {
      try {
        ShareMetaService.coverListener(key);
      } catch (eCb) {
      }
    }
  }

  private static isShareableKind(kind: string): boolean {
    return kind === 'space' || kind === 'live' || kind === 'image' || kind === 'video' ||
      kind === 'season' || kind === 'read' || kind === 'search' || kind === 'dynamic';
  }

  private static hasIdOrUrl(p: PageInfo): boolean {
    if (p.kind === 'image') {
      return p.img.length > 0;
    }
    if (p.kind === 'dynamic') {
      return true;   // 动态聚合页无 id 也可分享（站内首页）
    }
    return p.id.length > 0;
  }

  // fix(share-prefetch-throttle v1): 每个内容 key 的最近一次预热尝试时间（见 prefetch 注释）
  private static prefetchAt: Map<string, number> = new Map<string, number>();
  private static readonly PREFETCH_MIN_GAP_MS: number = 30000;

  private static prefetchThrottled(key: string): boolean {
    const now: number = Date.now();
    const last: number | undefined = ShareMetaService.prefetchAt.get(key);
    if (last !== undefined && now - last < ShareMetaService.PREFETCH_MIN_GAP_MS) {
      return true;
    }
    ShareMetaService.prefetchAt.set(key, now);
    if (ShareMetaService.prefetchAt.size > 200) {
      // Map 保序：淘汰最老的 key（只影响节流记录，不影响任何卡片缓存）
      const old: string[] = [];
      ShareMetaService.prefetchAt.forEach((t: number, k: string) => {
        if (old.length < ShareMetaService.prefetchAt.size - 200) {
          old.push(k);
        }
      });
      for (let i = 0; i < old.length; i++) {
        ShareMetaService.prefetchAt.delete(old[i]);
      }
    }
    return false;
  }

  private static prefetch(info: PageInfo): void {
    try {
      // fix(share-prefetch-throttle v1, 2026-11-27): 同一页面内容的预热最多 30s 一次。
      // 背景（11-05 审计 P1 + 20:51 日志）：preload 每 1s 轮询、每 5s 至少一次心跳都会调到这里；
      // 接口失败时原实现每 5s 重试一次（网络差时无限重试 + 反复超时）。成功的请求本来就会被
      // putCard 缓存（prepareXxx 开头命中 cached.ready 立即返回），所以统一节流不会损失功能。
      const pk: string = info.kind + ':' +
        (info.id.length > 0 ? info.id : (info.img.length > 0 ? info.img : info.url));
      if (ShareMetaService.prefetchThrottled(pk)) {
        return;
      }
      if (info.kind === 'space' && info.id.length > 0) {
        ShareMetaService.prepareSpace(info.id);
      } else if (info.kind === 'live' && info.id.length > 0) {
        ShareMetaService.prepareLive(info.id);
      } else if (info.kind === 'video' && info.id.length > 0) {
        ShareMetaService.prepareVideo(info.id);
      } else if (info.kind === 'image' && info.img.length > 0) {
        ShareMetaService.prepareImage(info.img);
      } else if (info.kind === 'season' && info.id.length > 0) {
        ShareMetaService.prepareSeason(info.id);
      } else if (info.kind === 'read') {
        ShareMetaService.preparePlainLink('read', info.id, info.title, info.url);
      } else if (info.kind === 'search') {
        ShareMetaService.preparePlainLink('search', info.id, info.title, info.url);
      } else if (info.kind === 'dynamic') {
        ShareMetaService.preparePlainLink('dynamic', info.id, info.title, info.url);
      }
    } catch (e) {
      LogUtil.warn(TAG, 'prefetch failed: ' + JSON.stringify(e));
    }
  }

  // 当前窗口是否"有内容可分享"（主窗只在这些页面注册碰一碰）
  static hasShareable(isMain: boolean): boolean {
    const page: PageInfo = ShareMetaService.pickPage(isMain, -1);
    if (!ShareMetaService.isShareableKind(page.kind)) {
      return false;
    }
    return ShareMetaService.hasIdOrUrl(page);
  }

  // feat(tray-state): 有没有"正在显示的播放窗 / 直播窗"。
  // 用途：托盘右键菜单里「播放 / 暂停」「小窗播放」「静音」三项要跟着窗口开关出现/消失。
  //
  // 为什么只能"出现/消失"而不是置灰：鸿蒙 StatusBarMenuItem 只有
  // title / menuAction / subMenu / options 四个字段，**没有 disabled**。
  //
  // 判定口径与碰一碰一致：非主窗 + 页面自己没报隐藏 + 心跳没过期 + url 是播放页/直播页。
  // 用 url 而不是 kind：主窗里 hover 预览、直播卡片也会报 kind=live，
  // 只有 url 能区分"独立窗口"和"主窗里的卡片"。
  static hasPlayerWindow(): boolean {
    const now: number = Date.now();
    for (let i = 0; i < ShareMetaService.pages.length; i++) {
      const e: PageEntry = ShareMetaService.pages[i];
      if (e.isMain || e.hidden) {
        continue;
      }
      if (now - e.ts > ALIVE_MS * 3) {
        continue;
      }
      const url: string = e.page.url !== undefined && e.page.url !== null ? e.page.url : '';
      if (url.indexOf('player.html') >= 0 || url.indexOf('live.bilibili.com') >= 0) {
        return true;
      }
    }
    return false;
  }

  // 回调中取卡片（只读缓存，零网络零 IO）
  static cardFor(isMain: boolean, windowId: number): ShareCard | undefined {
    const page: PageInfo = ShareMetaService.pickPage(isMain, windowId);
    const key: string = ShareMetaService.cardKeyOf(page);
    if (key.length > 0) {
      const c: ShareCard | undefined = ShareMetaService.findCard(key);
      if (c !== undefined && c.ready) {
        return c;
      }
    }
    // 视频兜底：老 URL 无 bvid 时，只要缓存里已有视频卡就直接用
    if (page.kind === 'video' && page.id.length === 0) {
      for (let i = ShareMetaService.cards.length - 1; i >= 0; i--) {
        const c: ShareCard = ShareMetaService.cards[i].card;
        if (c.ready && c.key.indexOf('video:') === 0) {
          return c;
        }
      }
    }
    return undefined;
  }

  private static cardKeyOf(p: PageInfo): string {
    if (p.kind === 'image') {
      return p.img.length > 0 ? ('image:' + p.img) : '';
    }
    if (p.kind === 'dynamic') {
      return p.id.length > 0 ? ('dynamic:' + p.id) : 'dynamic:feed';
    }
    if (p.id.length === 0) {
      return '';
    }
    return p.kind + ':' + p.id;
  }

  // 取当前被碰窗口对应的页面（主窗按 isMain；非主窗取"活着的最新可分享窗口"）
  // feat(share-b2-fast): **不可见的窗口直接出局**——碰一碰的语义是"碰哪个传哪个"，
  // 最小化/切后台的窗口根本碰不到；把它留在候选里只会让"碰 A 传出 B"。
  // 只有"可见且可分享"才参选，可见但不可分享（other）留作兜底（取到也没卡片，会自然降级）。
  // 按 ArkTS 窗口 id 找该窗口最近一次上报的页面（同窗口重载会生成新 iid，取最新一条）
  private static findByArkWid(windowId: number, now: number): PageEntry | undefined {
    let best: PageEntry | undefined = undefined;
    for (let i = 0; i < ShareMetaService.pages.length; i++) {
      const e: PageEntry = ShareMetaService.pages[i];
      if (e.arkWid !== windowId) {
        continue;
      }
      // 只排除"很久没心跳"的僵尸条目；hidden 不看——能碰到说明它其实就在眼前，
      // vis 上报天然滞后半拍，用 hidden 否决精确匹配反而会误伤。
      if (now - e.ts > ALIVE_MS * 3) {
        continue;
      }
      if (best === undefined || e.ts > best.ts) {
        best = e;
      }
    }
    return best;
  }

  // 诊断用：把当前所有"活着且带几何"的非主窗页面打印成一行（kind:id@left,top,WxH）
  private static dumpRects(now: number): string {
    let out: string = '';
    for (let i = 0; i < ShareMetaService.pages.length; i++) {
      const e: PageEntry = ShareMetaService.pages[i];
      if (e.isMain || e.rect === undefined || now - e.ts > ALIVE_MS) {
        continue;
      }
      const r: PageRect = e.rect;
      if (out.length > 0) {
        out += ' | ';
      }
      out += `${e.page.kind}:${e.page.id}@${r.left},${r.top},${r.width}x${r.height}`;
    }
    return out;
  }

  // feat(share-rect): 按**窗口矩形**找该窗口正在显示的页面。
  // 为什么用几何而不是 windowId：网页拿不到 ArkTS 窗口 id（URL 注入实测无效，awid 恒 -1），
  // 但两边都能拿到几何 —— renderer 的 window.screenX/screenY（×dpr）与系统的 windowRect
  // 同尺度，且无装饰窗口下左上角重合。同时开播放页 + 直播页时，两者位置不同即可区分。
  private static findByRect(winRect: PageRect, now: number): PageEntry | undefined {
    let best: PageEntry | undefined = undefined;
    let bestScore: number = -1;
    for (let i = 0; i < ShareMetaService.pages.length; i++) {
      const e: PageEntry = ShareMetaService.pages[i];
      if (e.isMain) {
        continue;
      }
      if (now - e.ts > ALIVE_MS) {
        continue;
      }
      if (e.rect === undefined) {
        continue;
      }
      const dx: number = Math.abs(e.rect.left - winRect.left);
      const dy: number = Math.abs(e.rect.top - winRect.top);
      if (dx > RECT_TOL || dy > RECT_TOL) {
        continue;
      }
      const dw: number = Math.abs(e.rect.width - winRect.width);
      const dh: number = Math.abs(e.rect.height - winRect.height);
      if (dw > RECT_TOL * 3 || dh > RECT_TOL * 3) {
        continue;
      }
      // 位置差权重最高（重叠窗口的位置通常不同，尺寸可能一样）
      const score: number = dx + dy + dw * 0.5 + dh * 0.5;
      if (bestScore < 0 || score < bestScore) {
        bestScore = score;
        best = e;
      }
    }
    return best;
  }

  // 取"被碰窗口"对应的页面 —— 碰哪传哪的唯一入口。
  // 匹配顺序：① arkWid 精确（若将来注入生效）→ ② 窗口矩形几何匹配 → ③ 唯一窗口兜底。
  // ⚠️ 多窗口并存且①②都失败时**返回 blank（不传）**：猜错比不传更糟——
  //    猜错会把 A 窗的内容发到 B 窗，正是主人反复报的"传错"。
  private static pickPage(isMain: boolean, windowId: number): PageInfo {
    const now: number = Date.now();
    if (windowId > 0) {
      const exact: PageEntry | undefined = ShareMetaService.findByArkWid(windowId, now);
      if (exact !== undefined) {
        return exact.page;
      }
      // 只有非主窗才走几何匹配：主窗恒为 isMain 过滤，几何对它没有意义
      // （实测 17:32:36 主窗碰一碰时会打一条误导性的 "no page matched"）。
      const winRect: PageRect | undefined = isMain ? undefined : ShareMetaService.winRects.get(windowId);
      if (winRect !== undefined) {
        const byRect: PageEntry | undefined = ShareMetaService.findByRect(winRect, now);
        if (byRect !== undefined) {
          LogUtil.info(TAG, `pick win=${windowId} rect=${winRect.left},${winRect.top},` +
            `${winRect.width}x${winRect.height} -> ${byRect.page.kind}:${byRect.page.id}`);
          return byRect.page;
        }
        // 匹配失败时把两边的数字都打出来——几何是唯一映射依据，对不上必须能看到差多少
        // （典型原因：renderer 的 screenX 已是物理像素却又乘了 dpr，导致整体翻倍）。
        LogUtil.warn(TAG, `pick win=${windowId} rect=${winRect.left},${winRect.top},` +
          `${winRect.width}x${winRect.height} -> no page matched; pages=[${ShareMetaService.dumpRects(now)}]`);
      }
    }
    let bestVisible: PageEntry | undefined = undefined;
    let bestVisibleShare: PageEntry | undefined = undefined;
    let shareCount: number = 0;
    for (let i = 0; i < ShareMetaService.pages.length; i++) {
      const e: PageEntry = ShareMetaService.pages[i];
      if (isMain) {
        if (!e.isMain) {
          continue;
        }
      } else {
        if (e.isMain) {
          continue;
        }
        // fix(share-b2): 窗口关闭后不再有心跳 → 其页面状态自动失效（兜底；正常靠 kind=gone 秒删）
        if (now - e.ts > ALIVE_MS) {
          continue;
        }
      }
      // 页面自己说"我不可见"（最小化/切后台）→ 不参与
      if (e.hidden) {
        continue;
      }
      if (bestVisible === undefined || e.ts > bestVisible.ts) {
        bestVisible = e;
      }
      if (ShareMetaService.isShareableKind(e.page.kind)) {
        shareCount++;
        if (bestVisibleShare === undefined || e.ts > bestVisibleShare.ts) {
          bestVisibleShare = e;
        }
      }
    }
    // feat(share-rect): 非主窗有多个可分享窗口却没有映射 → 拒绝猜
    if (!isMain && windowId > 0 && shareCount > 1) {
      LogUtil.warn(TAG, `pick win=${windowId}: ${shareCount} shareable windows, no mapping -> ` +
        'refuse to guess (would send wrong content)');
      return blankPage();
    }
    const pick: PageEntry | undefined = bestVisibleShare !== undefined ? bestVisibleShare : bestVisible;
    return pick !== undefined ? pick.page : blankPage();
  }

  // 接口失败 / 缩略图未就绪时的降级卡：只带长链与标题，至少"能传出去"。
  static fallbackCardFor(isMain: boolean, windowId: number): ShareCard | undefined {
    const page: PageInfo = ShareMetaService.pickPage(isMain, windowId);
    const longLink: string = ShareMetaService.canonicalLink(page);
    if (longLink.length === 0) {
      return undefined;
    }
    let title: string = page.title.length > 0 ? page.title : '哔哩哔哩';
    let desc: string = '哔哩哔哩';
    if (page.kind === 'space') {
      title = page.title.length > 0 ? page.title : ('UP主 ' + page.id);
      desc = '哔哩哔哩个人空间';
    } else if (page.kind === 'live') {
      title = page.title.length > 0 ? page.title : ('直播间 ' + page.id);
      desc = '哔哩哔哩直播';
    } else if (page.kind === 'season') {
      desc = '哔哩哔哩番剧';
    } else if (page.kind === 'read') {
      desc = '哔哩哔哩专栏';
    } else if (page.kind === 'search') {
      title = '搜索：' + page.id;
      desc = '哔哩哔哩搜索';
    } else if (page.kind === 'dynamic') {
      title = page.title.length > 0 ? page.title : '哔哩哔哩动态';
      desc = '哔哩哔哩动态';
    } else if (page.kind === 'image') {
      title = '哔哩哔哩图片';
      desc = '图片';
    }
    return {
      ready: true, isImage: false, link: longLink, uri: '', title: title, description: desc,
      thumbUri: '', key: page.kind + '-fallback:' + page.id
    };
  }

  // 站内规范长链（用于短链接口与降级卡）
  private static canonicalLink(p: PageInfo): string {
    // 图片：本体还没下载完时退化成"图片直链"（hdslb CDN 公网可直开，实测免 Referer），
    // 至少不会把上一支视频发出去。
    if (p.kind === 'image' && p.img.length > 0) {
      return p.img;
    }
    if (p.kind === 'space' && p.id.length > 0) {
      return 'https://space.bilibili.com/' + p.id;
    }
    if (p.kind === 'live' && p.id.length > 0) {
      return 'https://live.bilibili.com/' + p.id;
    }
    if (p.kind === 'season' && p.id.length > 0) {
      if (p.id.indexOf('ep') === 0) {
        return 'https://www.bilibili.com/bangumi/play/ep' + p.id.substring(2);
      }
      return 'https://www.bilibili.com/bangumi/play/ss' + p.id;
    }
    if (p.kind === 'read') {
      if (p.id.length > 0) {
        return 'https://www.bilibili.com/read/cv' + p.id;
      }
      if (p.url.indexOf('read.bilibili.com') >= 0) {
        return p.url;
      }
      return '';
    }
    if (p.kind === 'search') {
      if (p.id.length > 0) {
        return 'https://search.bilibili.com/all?keyword=' + encodeURIComponent(p.id);
      }
      return 'https://search.bilibili.com/';
    }
    if (p.kind === 'dynamic') {
      if (p.id.length > 0) {
        return 'https://www.bilibili.com/opus/' + p.id;
      }
      return 'https://t.bilibili.com/';
    }
    if (p.kind === 'video' && p.id.length > 0) {
      return 'https://b23.tv/' + p.id;
    }
    return '';
  }

  // 最后一层兜底给 ContinuationShareAdapter 用：当前页面能给的站内链接
  static currentLink(isMain: boolean, windowId: number): string {
    const page: PageInfo = ShareMetaService.pickPage(isMain, windowId);
    return ShareMetaService.canonicalLink(page);
  }

  static currentKind(isMain: boolean, windowId: number): string {
    return ShareMetaService.pickPage(isMain, windowId).kind;
  }

  static fallbackTitle(isMain: boolean, windowId: number): string {
    return ShareMetaService.pickPage(isMain, windowId).title;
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

  // ---------- 元数据准备 ----------

  private static async prepareVideo(bvid: string): Promise<void> {
    const key = 'video:' + bvid;
    const cached: ShareCard | undefined = ShareMetaService.findCard(key);
    if (cached !== undefined && cached.ready) {
      return;
    }
    if (ShareMetaService.preparing.has(key)) {
      return;
    }
    ShareMetaService.preparing.add(key);
    try {
      const url = 'https://api.bilibili.com/x/web-interface/view?bvid=' + bvid;
      const text = await ShareMetaService.getText(url);
      if (text.length === 0) {
        return;
      }
      const resp = JSON.parse(text) as ViewResp;
      if (resp.code !== 0 || resp.data === undefined) {
        LogUtil.warn(TAG, 'view api code=' + resp.code);
        return;
      }
      const d = resp.data;
      const title = d.title !== undefined ? d.title : '';
      const owner = d.owner !== undefined && d.owner.name !== undefined ? d.owner.name : '';
      const view = d.stat !== undefined && d.stat.view !== undefined ? d.stat.view : 0;
      const pic = d.pic !== undefined ? d.pic : '';
      let desc = '来自哔哩哔哩';
      if (owner.length > 0) {
        desc = owner + ' · ' + ShareMetaService.fmtCount(view) + '播放';
      }
      // 视频短链：b23.tv/<BV> 直接 302（已实测，无需接口）
      const link = 'https://b23.tv/' + bvid;
      let thumb = '';
      if (pic.length > 0) {
        thumb = await ShareMetaService.downloadThumb(pic, bvid, 960, 540);
      }
      const card: ShareCard = {
        ready: true, isImage: false, link: link, uri: '', title: title, description: desc,
        thumbUri: thumb, key: key
      };
      ShareMetaService.putCard(key, card);
      LogUtil.info(TAG, 'video card ready: ' + title + ' | ' + desc + ' | thumb=' + (thumb.length > 0 ? 'yes' : 'no'));
    } catch (e) {
      LogUtil.warn(TAG, 'prepareVideo failed: ' + JSON.stringify(e));
    } finally {
      ShareMetaService.preparing.delete(key);
    }
  }

  private static async prepareSpace(mid: string): Promise<void> {
    const key = 'space:' + mid;
    const cached: ShareCard | undefined = ShareMetaService.findCard(key);
    if (cached !== undefined && cached.ready) {
      return;
    }
    if (ShareMetaService.preparing.has(key)) {
      return;
    }
    ShareMetaService.preparing.add(key);
    try {
      const url = 'https://api.bilibili.com/x/web-interface/card?mid=' + mid;
      const text = await ShareMetaService.getText(url);
      if (text.length === 0) {
        return;
      }
      const resp = JSON.parse(text) as UpCardResp;
      if (resp.code !== 0 || resp.data === undefined || resp.data.card === undefined) {
        LogUtil.warn(TAG, 'card api code=' + resp.code);
        return;
      }
      const d = resp.data;
      const c = d.card;
      const name = c !== undefined && c.name !== undefined ? c.name : ('UP主 ' + mid);
      const face = c !== undefined && c.face !== undefined ? c.face : '';
      const fans = c !== undefined && c.fans !== undefined ? c.fans : 0;
      const archive = d.archive_count !== undefined ? d.archive_count : 0;
      const likes = d.like_num !== undefined ? d.like_num : 0;
      const desc = ShareMetaService.fmtCount(fans) + '粉丝 · ' + archive + '投稿 · ' +
        ShareMetaService.fmtCount(likes) + '获赞';
      let link = 'https://space.bilibili.com/' + mid;
      const shortUrl = await ShareMetaService.shortLink(key, 'main.space-total.more.0.click', mid);
      if (shortUrl.length > 0) {
        link = shortUrl;
      }
      let thumb = '';
      if (face.length > 0) {
        thumb = await ShareMetaService.downloadThumb(face, 'up' + mid, 480, 480);
      }
      const card: ShareCard = {
        ready: true, isImage: false, link: link, uri: '', title: name, description: desc,
        thumbUri: thumb, key: key
      };
      ShareMetaService.putCard(key, card);
      LogUtil.info(TAG, 'space card ready: ' + name + ' | ' + desc + ' | ' + link +
        ' | thumb=' + (thumb.length > 0 ? 'yes' : 'no'));
    } catch (e) {
      LogUtil.warn(TAG, 'prepareSpace failed: ' + JSON.stringify(e));
    } finally {
      ShareMetaService.preparing.delete(key);
    }
  }

  private static async prepareLive(roomId: string): Promise<void> {
    const key = 'live:' + roomId;
    const cached: ShareCard | undefined = ShareMetaService.findCard(key);
    if (cached !== undefined && cached.ready) {
      return;
    }
    if (ShareMetaService.preparing.has(key)) {
      return;
    }
    ShareMetaService.preparing.add(key);
    try {
      const url = 'https://api.live.bilibili.com/room/v1/Room/get_info?room_id=' + roomId;
      const text = await ShareMetaService.getText(url);
      if (text.length === 0) {
        return;
      }
      const resp = JSON.parse(text) as LiveResp;
      if (resp.code !== 0 || resp.data === undefined) {
        LogUtil.warn(TAG, 'live api code=' + resp.code);
        return;
      }
      const d = resp.data;
      const title = d.title !== undefined && d.title.length > 0 ? d.title : ('直播间 ' + roomId);
      const area = d.area_name !== undefined ? d.area_name : '';
      let cover = d.user_cover !== undefined ? d.user_cover : '';
      if (cover.length === 0 && d.keyframe !== undefined) {
        cover = d.keyframe;
      }
      const desc = area.length > 0 ? ('直播 · ' + area) : '哔哩哔哩直播';
      let link = 'https://live.bilibili.com/' + roomId;
      const longUrl = 'https://live.bilibili.com/' + roomId;
      const shortUrl = await ShareMetaService.shortLink(key, 'public.webview.0.0.pv', longUrl);
      if (shortUrl.length > 0) {
        link = shortUrl;
      }
      let thumb = '';
      if (cover.length > 0) {
        thumb = await ShareMetaService.downloadThumb(cover, 'live' + roomId, 960, 540);
      }
      const card: ShareCard = {
        ready: true, isImage: false, link: link, uri: '', title: title, description: desc,
        thumbUri: thumb, key: key
      };
      ShareMetaService.putCard(key, card);
      LogUtil.info(TAG, 'live card ready: ' + title + ' | ' + link + ' | thumb=' +
        (thumb.length > 0 ? 'yes' : 'no'));
    } catch (e) {
      LogUtil.warn(TAG, 'prepareLive failed: ' + JSON.stringify(e));
    } finally {
      ShareMetaService.preparing.delete(key);
    }
  }

  // 番剧 / 影视：id 为 season_id，或 'ep<ep_id>'
  private static async prepareSeason(seasonOrEp: string): Promise<void> {
    const key = 'season:' + seasonOrEp;
    const cached: ShareCard | undefined = ShareMetaService.findCard(key);
    if (cached !== undefined && cached.ready) {
      return;
    }
    if (ShareMetaService.preparing.has(key)) {
      return;
    }
    ShareMetaService.preparing.add(key);
    try {
      const isEp: boolean = seasonOrEp.indexOf('ep') === 0;
      const param: string = isEp ? ('ep_id=' + seasonOrEp.substring(2)) : ('season_id=' + seasonOrEp);
      const url = 'https://api.bilibili.com/pgc/view/web/season?' + param;
      const text = await ShareMetaService.getText(url);
      if (text.length === 0) {
        return;
      }
      const resp = JSON.parse(text) as SeasonResp;
      if (resp.code !== 0 || resp.result === undefined) {
        LogUtil.warn(TAG, 'season api code=' + resp.code);
        return;
      }
      const d = resp.result;
      const title: string = d.title !== undefined ? d.title : '';
      const cover: string = d.cover !== undefined ? d.cover : '';
      let area: string = '';
      if (d.areas !== undefined && d.areas.length > 0 && d.areas[0].name !== undefined) {
        area = d.areas[0].name;
      }
      let epDesc: string = '';
      if (d.new_ep !== undefined && d.new_ep.desc !== undefined) {
        epDesc = d.new_ep.desc;
      }
      const views: number = d.stat !== undefined && d.stat.views !== undefined ? d.stat.views : 0;
      let desc: string = '哔哩哔哩番剧';
      if (epDesc.length > 0) {
        desc = epDesc + ' · ' + ShareMetaService.fmtCount(views) + '播放';
      } else if (area.length > 0) {
        desc = area + ' · ' + ShareMetaService.fmtCount(views) + '播放';
      }
      const sid: string = d.season_id !== undefined ? String(d.season_id) : '';
      let longLink: string = '';
      if (isEp) {
        longLink = 'https://www.bilibili.com/bangumi/play/ep' + seasonOrEp.substring(2);
      } else if (sid.length > 0) {
        longLink = 'https://www.bilibili.com/bangumi/play/ss' + sid;
      }
      let link: string = longLink;
      if (longLink.length > 0) {
        const shortUrl = await ShareMetaService.shortLink(key, 'public.webview.0.0.pv', longLink);
        if (shortUrl.length > 0) {
          link = shortUrl;
        }
      }
      let thumb = '';
      if (cover.length > 0) {
        thumb = await ShareMetaService.downloadThumb(cover, 'ss' + (sid.length > 0 ? sid : seasonOrEp), 960, 540);
      }
      if (link.length === 0) {
        return;
      }
      const card: ShareCard = {
        ready: true, isImage: false, link: link, uri: '', title: title, description: desc,
        thumbUri: thumb, key: key
      };
      ShareMetaService.putCard(key, card);
      LogUtil.info(TAG, 'season card ready: ' + title + ' | ' + desc + ' | ' + link +
        ' | thumb=' + (thumb.length > 0 ? 'yes' : 'no'));
    } catch (e) {
      LogUtil.warn(TAG, 'prepareSeason failed: ' + JSON.stringify(e));
    } finally {
      ShareMetaService.preparing.delete(key);
    }
  }

  // 专栏 / 搜索 / 动态：无公开免签元数据接口 → 只用页面标题 + b23 短链合成链接卡
  private static async preparePlainLink(kind: string, id: string, pageTitle: string,
    pageUrl: string): Promise<void> {
    const key: string = kind + ':' + (id.length > 0 ? id : 'feed');
    const cached: ShareCard | undefined = ShareMetaService.findCard(key);
    if (cached !== undefined && cached.ready) {
      return;
    }
    if (ShareMetaService.preparing.has(key)) {
      return;
    }
    ShareMetaService.preparing.add(key);
    try {
      const page: PageInfo = { url: pageUrl, kind: kind, id: id, img: '', title: pageTitle };
      const longLink: string = ShareMetaService.canonicalLink(page);
      if (longLink.length === 0) {
        return;
      }
      let title: string = pageTitle;
      let desc: string = '哔哩哔哩';
      if (kind === 'search') {
        title = id.length > 0 ? ('搜索：' + id) : '哔哩哔哩搜索';
        desc = '哔哩哔哩搜索';
      } else if (kind === 'read') {
        title = pageTitle.length > 0 ? pageTitle : '哔哩哔哩专栏';
        desc = '哔哩哔哩专栏';
      } else if (kind === 'dynamic') {
        title = pageTitle.length > 0 ? pageTitle : '哔哩哔哩动态';
        desc = '哔哩哔哩动态';
      }
      let link: string = longLink;
      const shortUrl = await ShareMetaService.shortLink(key, 'public.webview.0.0.pv', longLink);
      if (shortUrl.length > 0) {
        link = shortUrl;
      }
      const card: ShareCard = {
        ready: true, isImage: false, link: link, uri: '', title: title, description: desc,
        thumbUri: '', key: key
      };
      ShareMetaService.putCard(key, card);
      LogUtil.info(TAG, kind + ' card ready: ' + title + ' | ' + link);
    } catch (e) {
      LogUtil.warn(TAG, 'preparePlainLink failed: ' + JSON.stringify(e));
    } finally {
      ShareMetaService.preparing.delete(key);
    }
  }

  // 评论区图片放大（全屏）→ 以 IMAGE 分享图片本体
  private static async prepareImage(imgUrl: string): Promise<void> {
    const key = 'image:' + imgUrl;
    const cached: ShareCard | undefined = ShareMetaService.findCard(key);
    if (cached !== undefined && cached.ready) {
      return;
    }
    if (ShareMetaService.preparing.has(key)) {
      return;
    }
    ShareMetaService.preparing.add(key);
    try {
      const uri = await ShareMetaService.downloadThumb(imgUrl, 'img' + ShareMetaService.hashKey(imgUrl), 1920, 1920);
      if (uri.length === 0) {
        return;
      }
      const card: ShareCard = {
        ready: true, isImage: true, link: '', uri: uri, title: '哔哩哔哩图片', description: '',
        thumbUri: uri, key: key
      };
      ShareMetaService.putCard(key, card);
      LogUtil.info(TAG, 'image card ready: ' + imgUrl.substring(0, 100));
    } catch (e) {
      LogUtil.warn(TAG, 'prepareImage failed: ' + JSON.stringify(e));
    } finally {
      ShareMetaService.preparing.delete(key);
    }
  }

  // ---------- 网络 / 文件 ----------

  private static async getText(url: string): Promise<string> {
    let req: http.HttpRequest | undefined = undefined;
    try {
      req = http.createHttp();
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 6000,
        readTimeout: 6000,
        header: { 'User-Agent': 'Mozilla/5.0 (HarmonyOS) bilibili-electron' }
      };
      const resp: http.HttpResponse = await req.request(url, options);
      if (resp.responseCode !== 200 || resp.result === undefined) {
        LogUtil.warn(TAG, 'http ' + resp.responseCode + ' for ' + url.substring(0, 80));
        return '';
      }
      return resp.result as string;
    } catch (e) {
      LogUtil.warn(TAG, 'getText error: ' + JSON.stringify(e));
      return '';
    } finally {
      if (req !== undefined) {
        try {
          req.destroy();
        } catch (eD) {
        }
      }
    }
  }

  private static async getBuffer(url: string): Promise<ArrayBuffer | undefined> {
    let req: http.HttpRequest | undefined = undefined;
    try {
      req = http.createHttp();
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 6000,
        readTimeout: 10000,
        header: { 'User-Agent': 'Mozilla/5.0 (HarmonyOS) bilibili-electron' }
      };
      const resp: http.HttpResponse = await req.request(url, options);
      if (resp.responseCode !== 200 || resp.result === undefined) {
        return undefined;
      }
      return resp.result as ArrayBuffer;
    } catch (e) {
      LogUtil.warn(TAG, 'getBuffer error: ' + JSON.stringify(e));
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

  // b23 短链：POST x/share/click（失败返回空串，调用方退回长链）
  private static async shortLink(cacheKey: string, shareId: string, oid: string): Promise<string> {
    const cached = ShareMetaService.shortLinks.get(cacheKey);
    if (cached !== undefined && cached.length > 0) {
      return cached;
    }
    let req: http.HttpRequest | undefined = undefined;
    try {
      const body = 'build=' + SHARE_BUILD + '&buvid=' + SHARE_BUVID +
        '&platform=android&share_channel=COPY&share_mode=3' +
        '&share_id=' + encodeURIComponent(shareId) + '&oid=' + encodeURIComponent(oid);
      req = http.createHttp();
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': 'application/x-www-form-urlencoded' },
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 6000,
        readTimeout: 6000
      };
      const resp: http.HttpResponse = await req.request('https://api.bilibili.com/x/share/click', options);
      if (resp.responseCode !== 200 || resp.result === undefined) {
        return '';
      }
      const text = resp.result as string;
      const parsed = JSON.parse(text) as ShareClickResp;
      if (parsed.code !== 0 || parsed.data === undefined || parsed.data.content === undefined) {
        LogUtil.warn(TAG, 'shortLink code=' + parsed.code);
        return '';
      }
      const m = /https:\/\/b23\.tv\/[0-9A-Za-z]+/.exec(parsed.data.content);
      if (m === null) {
        LogUtil.warn(TAG, 'shortLink no match: ' + parsed.data.content.substring(0, 80));
        return '';
      }
      ShareMetaService.shortLinks.set(cacheKey, m[0]);
      // fix(share-shortlink-cap v1): 超上限时淘汰最老的缓存项（仅内存映射，通知/短链本身不受影响）
      if (ShareMetaService.shortLinks.size > ShareMetaService.SHORT_LINK_MAX) {
        const excess: number = ShareMetaService.shortLinks.size - ShareMetaService.SHORT_LINK_MAX;
        const oldKeys: string[] = [];
        ShareMetaService.shortLinks.forEach((url: string, key: string) => {
          if (oldKeys.length < excess) {
            oldKeys.push(key);
          }
        });
        for (let oi = 0; oi < oldKeys.length; oi++) {
          ShareMetaService.shortLinks.delete(oldKeys[oi]);
        }
      }
      LogUtil.info(TAG, 'shortLink ' + cacheKey + ' -> ' + m[0]);
      return m[0];
    } catch (e) {
      LogUtil.warn(TAG, 'shortLink error: ' + JSON.stringify(e));
      return '';
    } finally {
      if (req !== undefined) {
        try {
          req.destroy();
        } catch (eD) {
        }
      }
    }
  }

  // 下载 + 等比缩放 + JPEG 压缩 + 落盘，返回本地文件 uri（失败返回空串）
  private static async downloadThumb(url: string, tag: string, maxW: number, maxH: number): Promise<string> {
    const ctx = ShareMetaService.ctx;
    if (ctx === undefined) {
      return '';
    }
    let httpUrl = url;
    if (httpUrl.indexOf('//') === 0) {
      httpUrl = 'https:' + httpUrl;
    } else if (httpUrl.indexOf('http://') === 0) {
      httpUrl = 'https://' + httpUrl.substring(7);
    }
    const buf = await ShareMetaService.getBuffer(httpUrl);
    if (buf === undefined || buf.byteLength === 0) {
      return '';
    }
    let src: image.ImageSource | undefined = undefined;
    let pm: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      src = image.createImageSource(buf);
      const info: image.ImageInfo = await src.getImageInfo();
      const sw = info.size.width;
      const sh = info.size.height;
      if (sw <= 0 || sh <= 0) {
        return '';
      }
      let tw = sw;
      let th = sh;
      if (sw > maxW || sh > maxH) {
        const scale = Math.min(maxW / sw, maxH / sh);
        tw = Math.round(sw * scale);
        th = Math.round(sh * scale);
      }
      const dec: image.DecodingOptions = {
        desiredSize: { width: tw, height: th },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      };
      pm = await src.createPixelMap(dec);
      packer = image.createImagePacker();
      let quality = 85;
      let out: ArrayBuffer = await packer.packToData(pm, { format: 'image/jpeg', quality: quality });
      while (out.byteLength > 700 * 1024 && quality > 40) {
        quality = quality - 15;
        out = await packer.packToData(pm, { format: 'image/jpeg', quality: quality });
      }
      const safeTag = ShareMetaService.safeName(tag);
      const path = ctx.filesDir + '/share_' + safeTag + '.jpg';
      const file = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, out);
      } finally {
        fileIo.closeSync(file);
      }
      const uri = fileUri.getUriFromPath(path);
      LogUtil.info(TAG, 'thumb saved: ' + path + ' (' + Math.round(out.byteLength / 1024) + 'KB, q=' +
        quality + ', ' + tw + 'x' + th + ')');
      // fix(share-thumb-cleanup v1): 每次新图落盘后顺手清理，保持目录有界（见 THUMB_KEEP 注释）
      ShareMetaService.cleanupThumbs();
      return uri;
    } catch (e) {
      LogUtil.warn(TAG, 'downloadThumb failed: ' + JSON.stringify(e));
      return '';
    } finally {
      try {
        if (packer !== undefined) {
          await packer.release();
        }
      } catch (eP) {
      }
      try {
        if (pm !== undefined) {
          await pm.release();
        }
      } catch (eM) {
      }
      try {
        if (src !== undefined) {
          await src.release();
        }
      } catch (eS) {
      }
    }
  }

  private static safeName(s: string): string {
    let out = '';
    for (let i = 0; i < s.length && i < 40; i++) {
      const c = s.charAt(i);
      if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c === '_' || c === '-') {
        out += c;
      } else {
        out += '_';
      }
    }
    return out.length > 0 ? out : 'x';
  }

  private static hashKey(s: string): string {
    let h = 0;
    for (let i = 0; i < s.length; i++) {
      h = (h * 31 + s.charCodeAt(i)) % 1000000007;
    }
    return String(h);
  }

  // 233.4万 / 1.1亿 —— 对齐官方卡片文案
  private static fmtCount(n: number): string {
    if (n >= 100000000) {
      return (n / 100000000).toFixed(1) + '亿';
    }
    if (n >= 10000) {
      return (n / 10000).toFixed(1) + '万';
    }
    return String(n);
  }
}
