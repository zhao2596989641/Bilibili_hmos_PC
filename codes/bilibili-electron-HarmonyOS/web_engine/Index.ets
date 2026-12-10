export { WebAbilityStage } from './src/main/ets/application/WebAbilityStage';
export { WebAbility } from './src/main/ets/ability/WebAbility';
// feat(share): 应用接续侧复用链接构造(EntryAbility.onContinue 用)
export { ContinuationShareAdapter } from './src/main/ets/adapter/ContinuationShareAdapter';
// feat(quickbar-task): 快捷栏（Dock）图标右键菜单 = Jump List；EntryAbility 注册与收点击动作
export { QuickBarTasks, QB_PARAM_ACTION } from './src/main/ets/adapter/QuickBarTasks';
export { WebEmbeddedAbility } from './src/main/ets/ability/WebEmbeddedAbility';
export { WebWindow } from './src/main/ets/components/WebWindow';
export { WebSubWindow } from './src/main/ets/components/WebSubWindow';
export { WebEmbeddedWindow } from './src/main/ets/components/WebEmbeddedWindow';
export { WebWindowNode } from './src/main/ets/components/WebWindowNode';
export { ILoginInfo } from './src/main/ets/interface/CommonInterface';
export { ILogin } from './src/main/ets/interface/CommonInterface';
// fix(so-migrate v3, 2026-12-10): 新运行时要求同层渲染(NodeHandle)路径
export { WebNodeHandleWindow } from './src/main/ets/components/WebNodeHandleWindow';
export { WebNodeHandleSubWindow } from './src/main/ets/components/WebNodeHandleSubWindow';
