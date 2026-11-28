// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { injectable, inject } from 'inversify';
import { image } from '@kit.ImageKit';
import { JSON } from '@kit.ArkTS';
import { statusBarManager } from '@kit.StatusBarExtensionKit';
import common from '@ohos.app.ability.common';
// fix(tray-size v1): 用屏幕密度把 24vp 换算成像素（系统只接受 ≤24vp 的托盘图标）
import display from '@ohos.display';

import { BaseAdapter } from '../common/BaseAdapter';
import LogUtil from '../utils/LogUtil';
import LogMethod from '../common/LogDecorator';
import emitter from '@ohos.events.emitter';
import { ContextAdapter } from './ContextAdapter';

const TAG: string = 'statusBar';
const TRAY_IMAGE_EDITABLE: boolean = false;
const TRAY_IMAGE_PIXEL_FORMAT: number = 4;
// Electron MenuItem.type：0 = normal，3 = separator（实测日志 `"type":3,"label":""`）
const MENU_TYPE_SEPARATOR: number = 3;
// 播放相关菜单项的 label 前缀（用于动态增删；文案改了要同步这里）
const MENU_LABEL_PLAY: string = '播放';
const MENU_LABEL_MINI: string = '小窗';
const MENU_LABEL_MUTE: string = '静音';
const MENU_LABEL_UNMUTE: string = '取消静音';

interface MenuItem {
  title?: string,
  subTitle?: string,
  menuAction?: statusBarManager.StatusBarMenuAction,
  subMenu?: MenuItem[]
};

interface MenuRawData {
  acceleratorWorksWhenHidden?: boolean,
  checked?: boolean,
  commandId?: number,
  enabled?: boolean,
  label?: string,
  registerAccelerator?: boolean,
  role?: string,
  sublabel?: string,
  submenu?: MenuRawData[],
  toolTip?: string,
  type?: number,
  visible?: boolean
}

@injectable()
export class StatusBarManagerAdapter extends BaseAdapter {
  private TOOLTIPS: string = '';
  private TITLE: string = '';
  private isCreated: boolean = false;
  private quickOperationHeight: number = 100;
  private leftClickCallback: Function | undefined;
  private rightMenuCallback: Function | undefined;
  private ctxAdapter: ContextAdapter;
  // feat(tray-hd): 托盘图标改用应用自带的高清 PNG（96×96，由 resources/icons/bilibili_white|black.png
  // 规整而来，工具见 tools/png2tray.py）。为什么不用客户端那张：Electron 的 WinTemplate.png
  // 只有 16px（@2x 32px），系统按 24vp 显示会明显发糊；而 statusBarManager 只吃 PixelMap，
  // 所以矢量图必须事先烘成位图。
  private trayIconWhite: image.PixelMap | undefined = undefined;
  private trayIconBlack: image.PixelMap | undefined = undefined;
  // fix(tray-group/tray-state): 保留客户端最近一次给的菜单原文——
  // ① 分组要在每次 updateStatusBarMenu 前重新切；② 播放窗开关时要按 state 重建。
  private lastMenuRaw: MenuRawData[] | undefined = undefined;
  private lastHasPlayer: boolean | undefined = undefined;
  // fix(tray-menu-dedupe v1, 2026-11-27): 菜单内容签名——内容没变就不调系统接口。
  // 为什么：22:04 日志里「菜单刷新 11 次 = 图标超限报错 11 次」严格 1:1，每次 updateStatusBarMenu
  // 系统都会重校验一次状态栏图标；能省一次系统调用就少一次报错/一次 IPC。
  private lastMenuSig: string = '';

  constructor(
    @inject(ContextAdapter) ctxAdapter: ContextAdapter
  ) {
    super();
    this.ctxAdapter = ctxAdapter;
  }

  // feat(tray-mono): 系统状态栏（托盘）图标要求**单色**——同一形状出黑白两套，系统按深浅色主题挑。
  // B 站客户端走 Electron Tray，只塞一张 16/32px 的**彩色** PNG（WinTemplate.png 是粉+白），
  // 系统不会自动染色 → 托盘一直是彩色的（与华为设计规范不符）。
  // 这里只取它的 **alpha 当形状遮罩**，把 RGB 一律刷成白/黑，得到两张纯色图标。
  // 像素格式是 BGRA_8888（见 TRAY_IMAGE_PIXEL_FORMAT）：前 3 字节 BGR，第 4 字节 alpha。
  private monoBuffer(src: ArrayBuffer, tone: number): ArrayBuffer {
    const from: Uint8Array = new Uint8Array(src);
    const dst: Uint8Array = new Uint8Array(from.length);
    dst.set(from);
    for (let i = 0; i + 3 < dst.length; i += 4) {
      dst[i] = tone;
      dst[i + 1] = tone;
      dst[i + 2] = tone;
    }
    return dst.buffer as ArrayBuffer;
  }

  // feat(tray-hd): 从模块资源里取 PNG → 解码成 PixelMap（原始 96×96）。
  // fix(tray-size v1, 2026-11-27): statusBarManager 的 white/black 只接受 **≤24vp** 的图标
  // （官方文档「建议 24vp * 24vp」）。实测 11-05 起每份日志都有
  //   E JsStatusbarManager: The size of the pixelmap exceeds the limit.
  // 紧跟在 `tray icon loaded: tray_white 96x96` 之后——96px 在本机 density=1.8 下等于
  // 53.3vp，必然超限。而 24vp 对应的像素数随密度变化（1.8 → 43.2px），所以不能写死 72/48，
  // 必须按当前屏幕密度换算；再留 1px 余量，避免系统 vp2px 取整后仍判超限。
  //
  // fix(tray-size v2, 2026-11-27): v1 用 `createPixelMap()` 后再 `scale()`，但 22:04 HAP 的日志
  // 显示菜单每次刷新仍报 1010710001（11 次菜单刷新 = 11 次报错，1:1）——说明送进系统的图标
  // 实际仍是 96×96：`createPixelMap()` 默认 `editable:false`，对不可编辑 PixelMap 调 `scale()`
  // 可能不生效/抛 501 后被静默吞掉、退回客户端 96px buffer。v2 改为**解码时直接 desiredSize**，
  // 并叠加 48px 硬上限（防御 densityPixels 异常返回大值），且把最终交给系统的尺寸打进日志。
  // fix(tray-size v2): 解码阶段直接降采样（desiredSize 是"解码后像素尺寸"，最可靠）；
  // fix(tray-size v3): 同时告诉 ImageSource 这张图是按本机密度设计的（sourceDensity = 160*density）。
  //   系统 StatusBarManager 可能按 PixelMap 的 density 换算 vp（PNG 无 pHYs 时密度信息缺失，
  //   42px 会被当成 42vp 判超限）；补上密度后 42px = 23.3vp，双保险。
  private trayDensity(): number {
    let density: number = 1.8;
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      if (d !== undefined && d.densityPixels !== undefined && d.densityPixels > 0) {
        density = d.densityPixels;
      }
    } catch (e) {
      LogUtil.warn(TAG, `tray icon get density failed, fallback 1.8: ${JSON.stringify(e)}`);
    }
    return density;
  }

  private trayIconTargetPx(): number {
    const density: number = this.trayDensity();
    // 24vp 换算成 px；硬上限 48px（任何 2in1 的 24vp 都不会超过它，防止 density 异常放大图标）
    const px: number = Math.floor(24 * density) - 1;
    return Math.min(48, Math.max(16, px));
  }

  // feat(tray-hd): 从模块资源里取 PNG → 按目标尺寸解码成 PixelMap（保证像素尺寸就是目标值）。
  // 只加载一次，之后复用（避免每次 SetImage 都解码）。
  private async loadTrayIcon(ctx: common.Context, resId: number,
    tag: string): Promise<image.PixelMap | undefined> {
    let src: image.ImageSource | undefined = undefined;
    try {
      const bytes: Uint8Array = await ctx.resourceManager.getMediaContent(resId);
      if (bytes === undefined || bytes.length === 0) {
        LogUtil.warn(TAG, `tray icon empty: ${tag}`);
        return undefined;
      }
      const ab: ArrayBuffer =
        bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      const density: number = this.trayDensity();
      // fix(tray-size v3): 告知源图密度（ppi=160*vp 系数），避免系统按 1.0 密度把像素当 vp
      src = image.createImageSource(ab, { sourceDensity: Math.round(160 * density) });
      const target: number = this.trayIconTargetPx();
      // fix(tray-size v2): 解码阶段直接降采样（desiredSize 是"解码后像素尺寸"，最可靠）
      const dec: image.DecodingOptions = {
        desiredSize: { width: target, height: target },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      };
      const pm: image.PixelMap = await src.createPixelMap(dec);
      const info: image.ImageInfo = pm.getImageInfoSync();
      if (info.size.width > target || info.size.height > target) {
        // 理论上不会走到；兜底再用 scale（先确保可编辑，避免 v1 的 no-op 陷阱）
        const ratio: number = target / Math.max(info.size.width, info.size.height);
        try {
          await pm.scale(ratio, ratio);
        } catch (eScale) {
          LogUtil.warn(TAG, `tray icon scale fallback failed (${tag}): ${JSON.stringify(eScale)}`);
        }
        const scaled: image.ImageInfo = pm.getImageInfoSync();
        LogUtil.warn(TAG, `tray icon oversize after decode: ${tag} ${info.size.width}x${info.size.height} ` +
          `-> ${scaled.size.width}x${scaled.size.height} (target ${target}px)`);
      } else {
        LogUtil.info(TAG, `tray icon decoded: ${tag} ${info.size.width}x${info.size.height} ` +
          `(target ${target}px, 24vp)`);
      }
      return pm;
    } catch (e) {
      LogUtil.warn(TAG, `tray icon load failed (${tag}): ${JSON.stringify(e)}`);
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

@LogMethod
async SetImage(
  whiteWidth: number,
  whiteHeight: number,
  whiteIconBuffer: ArrayBuffer,
  onCompleted: (ret: boolean) => void,
  callback: () => void,
  blackWidth?: number,
  blackHeight?: number,
  blackIconBuffer?: ArrayBuffer
) {
  // feat(tray-hd): 首选应用自带的高清图标（96×96，加载一次后缓存）
  let whiteTrayIcon: image.PixelMap | undefined = this.trayIconWhite;
  let blackTrayIcon: image.PixelMap | undefined = this.trayIconBlack;
  if (whiteTrayIcon === undefined || blackTrayIcon === undefined) {
    const ctx: common.Context | undefined = this.ctxAdapter.getActiveContext();
    if (ctx !== undefined) {
      if (whiteTrayIcon === undefined) {
        whiteTrayIcon = await this.loadTrayIcon(ctx, $r('app.media.tray_white').id, 'tray_white');
        this.trayIconWhite = whiteTrayIcon;
      }
      if (blackTrayIcon === undefined) {
        blackTrayIcon = await this.loadTrayIcon(ctx, $r('app.media.tray_black').id, 'tray_black');
        this.trayIconBlack = blackTrayIcon;
      }
    }
  }
  // 兜底：资源没加载出来 → 用客户端 buffer 的 alpha 现刷黑白（只有 16/32px，会糊但不至于没图标）
  if (whiteTrayIcon === undefined || blackTrayIcon === undefined) {
    whiteTrayIcon = this.convertImagePixelMap(whiteWidth, whiteHeight, this.monoBuffer(whiteIconBuffer, 255), true);
    blackTrayIcon = this.convertImagePixelMap(whiteWidth, whiteHeight, this.monoBuffer(whiteIconBuffer, 0), true);
    if (whiteTrayIcon === undefined || blackTrayIcon === undefined) {
      whiteTrayIcon = this.convertImagePixelMap(whiteWidth, whiteHeight, whiteIconBuffer);
      blackTrayIcon = whiteTrayIcon;
      LogUtil.warn(TAG, 'tray hd icon unavailable, fallback to original color icon');
    } else {
      LogUtil.warn(TAG, 'tray hd icon unavailable, fallback to mono from client buffer');
    }
  } else {
    LogUtil.info(TAG, 'tray hd icon ready (scaled to <=24vp white+black)');
  }
  if (blackWidth !== undefined && blackHeight !== undefined && blackIconBuffer !== undefined) {
    // 客户端自带黑色图标时也忽略：形状一致，但分辨率太低
    LogUtil.info(TAG, 'client provided black icon, ignored (hd resource wins)');
  }

  if (!this.isCreated) {
    try {
      statusBarManager.addToStatusBar(this.ctxAdapter.getActiveContext(), {
        icons: {
          white: whiteTrayIcon,
          black: blackTrayIcon ?? whiteTrayIcon
        },
        quickOperation: {
          title: this.TITLE,
          height: this.quickOperationHeight,
          moduleName: "electron",
          abilityName: "",
        },
        statusBarGroupMenu: [],
      }, () => {
        this.leftClickCallback = callback;
        statusBarManager.on('statusBarIconClick', () => {
          this.leftClickCallback?.();
        });
        let rightMenuClickCallback = (eventData: emitter.EventData) => {
          LogUtil.info(TAG, `rightMenuClickCallback is called. menuCode: ${eventData?.data?.menuCode}`);
          this.rightMenuCallback?.(Number(eventData?.data?.menuCode));
        }
        statusBarManager.on('rightMenuClick', rightMenuClickCallback);
        this.isCreated = true;
        onCompleted && onCompleted(true);
      });
    } catch (err) {
      LogUtil.error(TAG, `addToStatusBar failed. err: ${JSON.stringify(err)}`);
      onCompleted && onCompleted(false);
    }
  } else {
    try {
      statusBarManager.updateStatusBarIcon(this.ctxAdapter.getActiveContext(), {
        white: whiteTrayIcon,
        black: blackTrayIcon ?? whiteTrayIcon
      }, () => {
        onCompleted && onCompleted(true);
      });
    } catch(err) {
      LogUtil.error(TAG, `updateStatusBarIcon failed. err: ${JSON.stringify(err)}`);
      onCompleted && onCompleted(false);
    }
  }
}

  @LogMethod
  SetToolTips(tooltips: string) {
    // 2026-11-06 主人决定：**不做 hover 提示**，保持系统默认（悬浮显示应用名）。
    // 但入参可能是 undefined，必须防住——上一版直接 `this.TOOLTIPS = tooltips` 后读 `.length`，
    // 实测抛出 `TypeError: Cannot read property length of undefined`，把整个 setToolTip 调用打断。
    this.TOOLTIPS = (tooltips === undefined || tooltips === null) ? '' : tooltips;
  }

  @LogMethod
  SetContextMenu(menu_model: string, onCompleted: (ret: boolean) => void, callback: (id: Number) => void) {
    LogUtil.debug(TAG, `JS SetContextMenu:: ${menu_model}`);
    try {
      let menu_json: MenuRawData[] = JSON.parse(menu_model) as MenuRawData[];
      this.lastMenuRaw = menu_json;
      const groups: statusBarManager.StatusBarGroupMenu[] = this.buildGroupMenus(menu_json);
      if (groups.length === 0) {
        LogUtil.warn(TAG, 'menu is empty after grouping, skip update');
        onCompleted && onCompleted(false);
        return;
      }
      // fix(tray-menu-dedupe v1): 同样的菜单不重复下发（Electron 侧因 hover/主题等原因会重发）
      const sig: string = this.menuSignature(groups);
      if (sig === this.lastMenuSig) {
        LogUtil.debug(TAG, 'menu unchanged, skip updateStatusBarMenu');
        this.rightMenuCallback = callback;
        onCompleted && onCompleted(true);
        return;
      }
      try {
        LogUtil.info(TAG, `updateStatusBarMenu: ${groups.length} group(s), sizes=` +
          groups.map((g: statusBarManager.StatusBarGroupMenu) => String(g.length)).join('/'));
        statusBarManager.updateStatusBarMenu(this.ctxAdapter.getActiveContext(), groups, () => {onCompleted && onCompleted(true)});
        this.lastMenuSig = sig;
      } catch (err){
        LogUtil.info(TAG, `updateStatusBarMenu failed. err: ${JSON.stringify(err)}`);
        onCompleted && onCompleted(false);
      }
      this.rightMenuCallback = callback;
      // fix(tray-menu-dedupe v1): 新菜单原文到达后，上一轮的"播放态"结论作废——
      // 否则 lastHasPlayer 仍等于当前值时会 early-return，播放类项可能停留在错误可见性。
      // 立即用已知状态重放一次（不依赖下一次 5s 心跳）。
      const knownState: boolean | undefined = this.lastHasPlayer;
      if (knownState !== undefined) {
        this.lastHasPlayer = undefined;
        this.updateMenuForPlayerState(knownState);
      }
    } catch (err) {
      LogUtil.error(TAG, 'SetContextMenu Error: ' + err);
      onCompleted && onCompleted(false);
    }
  }

  // fix(tray-menu-dedupe v1): 菜单内容签名（标题 + 是否可用）；不含点击函数（本来就不可序列化）。
  // updateMenuForPlayerState 的「播放类项出现/消失」会改变签名，因此仍会正常下发。
  private menuSignature(groups: statusBarManager.StatusBarGroupMenu[]): string {
    try {
      return JSON.stringify(groups.map((g: statusBarManager.StatusBarGroupMenu) =>
        g.map((it: statusBarManager.StatusBarMenuItem) => [it.title, it.subMenu === undefined ? 0 : it.subMenu.length])));
    } catch (e) {
      return '';
    }
  }

  @LogMethod
  async RemoveFromStatusBar(onCompleted: (ret: boolean) => void) {
    try {
      try {
        statusBarManager.removeFromStatusBar(this.ctxAdapter.getActiveContext(), () => {
          this.isCreated = false;
          onCompleted && onCompleted(true);
        });
      } catch (err) {
        LogUtil.info(TAG, `removeFromStatusBar failed. err: ${JSON.stringify(err)}`);
        onCompleted && onCompleted(false);
      }
    } catch (err) {
      LogUtil.error(TAG, 'RemoveFromStatusBar Error: ' + err);
      onCompleted && onCompleted(false);
    } finally {
      statusBarManager.off('statusBarIconClick');
      statusBarManager.off('rightMenuClick');
      // fix(tray-menu-dedupe v1): 移除后系统菜单已清空，签名必须失效，否则下次 SetContextMenu 会误跳过
      this.lastMenuSig = '';
    }
  }

  private recurse(items: MenuItem[] | undefined, isTopLevel: boolean = true): undefined | MenuItem[] {
    if (items === undefined) {
      return items;
    }
    items.map((item: MenuItem) => {
      if (!isTopLevel) {
        item.subTitle = item.title;
        item.title = undefined;
      }
      this.recurse(item.subMenu, false);
    });
    return items;
  }

  private processData(rawData: statusBarManager.StatusBarMenuItem[]) : MenuItem[] {
    let modifiedData: MenuItem[]  = JSON.parse(JSON.stringify(rawData)) as MenuItem[];
    return this.recurse(modifiedData) as MenuItem[];
  }


  private transformMenuItem(jsonItem: MenuRawData): statusBarManager.StatusBarMenuItem | statusBarManager.StatusBarSubMenuItem {
    const menuAction: statusBarManager.StatusBarMenuAction = {
      abilityName: 'StatusBarEntryAbility',
      // fix(tray-module v1, 2026-11-27): 原值是 'entry'，但本工程没有 entry 模块——
      // StatusBarEntryAbility 属于 electron 模块（build-profile: electron / web_engine）。
      // 现在 notifyOnly=true 只发 rightMenuClick 事件，所以没暴露；一旦以后改成拉起 Ability
      // 就会因模块名错误而点不动，这里按实际模块名修正。
      moduleName: 'electron',
      notifyOnly: true,
      menuCode: jsonItem.commandId?.toString()
    };

    const menuItem: statusBarManager.StatusBarMenuItem = {
      title: jsonItem.label as string,
      menuAction: menuAction
    };

    if (jsonItem.submenu && jsonItem.submenu.length > 0) {
      menuItem.subMenu = jsonItem.submenu.map((subItem) => this.transformMenuItem(subItem) as statusBarManager.StatusBarSubMenuItem);
    }

    return menuItem;
  }

  private transformJsonToMenus(jsonData: MenuRawData[]): statusBarManager.StatusBarMenuItem[] {
    return jsonData.map(item => this.transformMenuItem(item) as statusBarManager.StatusBarMenuItem);
  }

  // fix(tray-group): 按 Electron 的 separator 切分成**多个分组**。
  // 鸿蒙的 StatusBarGroupMenu 官方定义是「菜单项数组的数组」——每个子数组是一个分组，
  // **组间由系统自动画细横线**（QQ 音乐就是这么分三段）。
  // 客户端给的是一整条数组、组间用 `{type:3}` 占位；原实现把这个占位也转成菜单项
  // （title=undefined、只有 menuAction）→ 系统渲染成**一个空行**。
  // 2026-11-06 实机截图确认：菜单里出现 3 个空白条目，而不是横线。改成切组后就是真横线。
  private buildGroupMenus(jsonData: MenuRawData[]): statusBarManager.StatusBarGroupMenu[] {
    const groups: statusBarManager.StatusBarGroupMenu[] = [];
    let cur: statusBarManager.StatusBarMenuItem[] = [];
    for (let i = 0; i < jsonData.length; i++) {
      const raw: MenuRawData = jsonData[i];
      if (raw.type === MENU_TYPE_SEPARATOR) {
        if (cur.length > 0) {
          // 保留原有的 subMenu 后处理（title→subTitle），我们的菜单目前是平铺，
          // 但客户端以后加子菜单时不会突然坏掉。
          groups.push(this.processData(cur) as statusBarManager.StatusBarMenuItem[]);
          cur = [];
        }
        continue;
      }
      // fix(tray-state): 鸿蒙 StatusBarMenuItem 只有 title / menuAction / subMenu / options
      // 四个字段，**没有 disabled**，所以"置灰"只能用"不出现"等价实现。
      // libelectron 传来的 enabled=false 一律跳过（Electron 语义就是不可点）。
      if (raw.enabled === false) {
        continue;
      }
      cur.push(this.transformMenuItem(raw) as statusBarManager.StatusBarMenuItem);
    }
    if (cur.length > 0) {
      groups.push(this.processData(cur) as statusBarManager.StatusBarMenuItem[]);
    }
    return groups;
  }

  // fix(tray-state): 按「当前有没有播放窗/直播窗」重建托盘菜单。
  //
  // 为什么不是"置灰"：官方 StatusBarMenuItem 没有 disabled 字段（只有 title/menuAction/
  // subMenu/options，6.1.1 才加了 options 用来放图标），所以只能"不可用时整项移除、
  // 可用时再放回来"。副作用是菜单高度会变（少两行），但点了不会有假响应。
  //
  // 识别播放相关项靠 label 前缀（这几项是我们自己在 app.js 里写的，文案可控）：
  //   「播放 / 暂停」「小窗播放」「静音」/「取消静音」
  // todo: 若以后文案改了要同步这里，或者改用 commandId（但 commandId 是 libelectron
  //   按数组下标自动分配的，加删菜单项就会变，反而不可靠）。
  updateMenuForPlayerState(hasPlayer: boolean): void {
    if (this.lastMenuRaw === undefined || this.lastMenuRaw.length === 0) {
      return;
    }
    if (this.lastHasPlayer === hasPlayer) {
      return;
    }
    this.lastHasPlayer = hasPlayer;
    const patched: MenuRawData[] = [];
    for (let i = 0; i < this.lastMenuRaw.length; i++) {
      const raw: MenuRawData = this.lastMenuRaw[i];
      if (raw.type !== MENU_TYPE_SEPARATOR && StatusBarManagerAdapter.isPlayerMenuLabel(raw.label)) {
        raw.enabled = hasPlayer;
      }
      patched.push(raw);
    }
    const groups: statusBarManager.StatusBarGroupMenu[] = this.buildGroupMenus(patched);
    if (groups.length === 0) {
      return;
    }
    const sig: string = this.menuSignature(groups);
    if (sig === this.lastMenuSig) {
      return;
    }
    try {
      // 保持上次构建（fa9762bc）的写法不动 —— 实测菜单项确实能消失，主人要求先别改。
      statusBarManager.updateStatusBarMenu(this.ctxAdapter.getActiveContext(), groups, () => {});
      this.lastMenuSig = sig;
      LogUtil.info(TAG, 'menu refreshed for player state: hasPlayer=' + hasPlayer +
        ', groups=' + groups.length);
    } catch (err) {
      LogUtil.warn(TAG, 'refresh menu failed: ' + JSON.stringify(err));
    }
  }

  private static isPlayerMenuLabel(label: string | undefined): boolean {
    if (label === undefined || label === null || label.length === 0) {
      return false;
    }
    return label.indexOf(MENU_LABEL_PLAY) === 0 ||
      label.indexOf(MENU_LABEL_MINI) === 0 ||
      label.indexOf(MENU_LABEL_MUTE) === 0 ||
      label.indexOf(MENU_LABEL_UNMUTE) === 0;
  }

  private convertImagePixelMap(width: number, height: number, buff: ArrayBuffer,
    unpremul: boolean = false): image.PixelMap | undefined {
    if (width === 0 || height === 0) {
      LogUtil.warn(TAG, 'image is empty, no conversion required');
      return undefined;
    }
    let opts: image.InitializationOptions = {
      editable: TRAY_IMAGE_EDITABLE,
      pixelFormat: TRAY_IMAGE_PIXEL_FORMAT,
      size: {
        height: height,
        width: width
      }
    }
    if (unpremul) {
      // feat(tray-mono): 单色图是我们自己刷的**直通色**（RGB 不预乘 alpha），
      // 显式声明 UNPREMUL，否则半透明边缘会被再乘一次、描边发灰。
      opts.alphaType = image.AlphaType.UNPREMUL;
    }
    try {
      return image.createPixelMapSync(buff, opts);
    } catch (error) {
      LogUtil.error(TAG, 'failed convert image pixel map because: ' +  JSON.stringify(error));
      return undefined;
    }
  }
}