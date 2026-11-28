// feat(shortcut): Dock（快捷栏）图标右键菜单 —— **改用官方推荐的 shortcuts 静态快捷方式**。
//
// 为什么换掉 quickBarManager.addQuickTask（2026-11-06 官方答复 + 实机验证）：
//   quickBarManager 的数据模型强制是「分组 → 任务」两级结构，分类名会渲染成小节标题，
//   而且每一项鼠标悬停时系统会画一个 ×（用户可移除入口）—— 这两点三方应用都去不掉。
//   华为自家 App（我的华为 / 应用市场 / QQ音乐）的菜单平铺、无标题、无 ×，
//   是因为它们走系统内置静态菜单，根本不经过这套动态任务模型。
//   官方给三方应用的"平铺式应用图标快捷菜单"是 **shortcuts**：
//     配置在 electron/src/main/resources/base/profile/shortcuts_config.json，
//     右键 Dock 图标时与系统项以一致样式平铺展示，无分组标题、无删除按钮。
//   约束：最多展示 4 个；图标建议不配（纯文本更接近系统观感）。
//
// 本文件现在只剩两件事：
//   ① 启动时**清理**旧版本用 addQuickTask 注册的分组（否则会和新 shortcuts 同时出现，变成两套菜单）；
//   ② 把快捷方式带过来的 want.parameters 转成实际动作（页面跳转 / 播放暂停）。
//
// ⚠️ ArkTS 硬规则（2026-11-06 首次编译踩过）：quickBarManager 是 namespace，
//    不能 `as ESObject`（arkts-no-ns-as-obj）；对象字面量必须有显式声明的 interface。

import { quickBarManager } from '@kit.DeskTopExtensionKit';
import common from '@ohos.app.ability.common';
import LogUtil from '../utils/LogUtil';
import Inject from '../common/InjectModule';
import { MediaSessionAdapter } from './MediaSessionAdapter';

const TAG: string = 'quickBarTask';

// Want 参数键 / 动作值：EntryAbility 按这个解析（shortcuts_config.json 里 parameters 用同名 key）
export const QB_PARAM_ACTION: string = 'qbAction';
export const QB_ACTION_TOGGLE_PLAY: string = 'togglePlay';

// 页面跳转动作前缀：nav:<hash>，由 preload 的 execCommand 消费
const NAV_PREFIX: string = 'nav:';

// fix(quickbar-cleanup-all): 旧版 addQuickTask 建的分组**全部**清掉。
//   原来只按名字删 ['浏览','收藏与历史']，实测主人 Dock 右键里还留着
//   「打开播放页 / 打开主窗口」两项 —— 分组名和当年写死的对不上就成漏网。
//   quickBar 的自定义分组只有本应用能加，现在已经完全不用 addQuickTask，
//   所以**存在即残留**，不必再猜名字。shortcuts（首页/动态/历史/稍后再看）走的是
//   shortcuts_config.json 的静态菜单，不在这个 API 里，删分组不会碰它们。

export class QuickBarTasks {
  private static inited: boolean = false;

  // 由 EntryAbility.onCreate 调用（那里有 UIAbilityContext）。
  // 刻意不让 MediaSessionAdapter 反过来调它，避免两模块循环依赖。
  static init(ctx: common.Context): void {
    if (QuickBarTasks.inited) {
      return;
    }
    QuickBarTasks.inited = true;
    QuickBarTasks.cleanupLegacy(ctx).then(() => {
      LogUtil.info(TAG, 'legacy quick tasks cleaned, shortcuts take over');
    }).catch((e: Error) => {
      // 能力不支持 / 系统版本不够 → 静默降级
      LogUtil.warn(TAG, 'cleanup failed: ' + JSON.stringify(e));
    });
  }

  // feat(shortcut): 删掉旧版动态注册的分组菜单。
  // getCustomCategories 在「一个分组都没有」时会抛 1020210003（Category not found），
  // 那是正常状态（首次启动 / 已清理干净），捕获后直接返回即可。
  private static async cleanupLegacy(ctx: common.Context): Promise<void> {
    let cats: quickBarManager.CustomCategory[] = [];
    try {
      const got: quickBarManager.CustomCategory[] = await quickBarManager.getCustomCategories(ctx);
      if (got !== undefined && got !== null) {
        cats = got;
      }
    } catch (eGet) {
      LogUtil.info(TAG, 'no custom category (nothing to clean)');
      return;
    }
    if (cats.length === 0) {
      LogUtil.info(TAG, 'no custom category (nothing to clean)');
      return;
    }
    for (let i = 0; i < cats.length; i++) {
      const name: string = cats[i].categoryName;
      try {
        await quickBarManager.deleteCustomCategory(ctx, cats[i].categoryId);
        LogUtil.info(TAG, 'legacy category removed: ' + name);
      } catch (eDel) {
        LogUtil.warn(TAG, 'delete legacy category failed: ' + name + ' ' + JSON.stringify(eDel));
      }
    }
  }

  // EntryAbility 收到 qbAction 后转到这里
  static handleAction(action: string): void {
    LogUtil.info(TAG, 'action received: ' + action);
    let msa: MediaSessionAdapter | undefined = undefined;
    try {
      msa = Inject.get(MediaSessionAdapter);
    } catch (e) {
      LogUtil.warn(TAG, 'adapter unavailable: ' + JSON.stringify(e));
    }
    if (action === QB_ACTION_TOGGLE_PLAY) {
      if (msa !== undefined) {
        msa.togglePlayFromQuickBar();
      }
      return;
    }
    if (action.indexOf(NAV_PREFIX) === 0) {
      const hash: string = action.substring(NAV_PREFIX.length);
      if (msa !== undefined) {
        msa.navigateToPage(hash);
      }
      return;
    }
  }
}
