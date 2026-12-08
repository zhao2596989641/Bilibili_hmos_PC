
const {contextBridge, ipcRenderer } = require("electron");
contextBridge.exposeInMainWorld(
  'biliBridge',
  {
    callNativeSync: (...args) => ipcRenderer.sendSync(...args),
    callNative: (...args) => ipcRenderer.invoke(...args),
  }
)

// ===== feat(theme): 播放窗颜色设置 + 播放窗右上角小太阳 (2026-10-17) =====
// 见 .workbuddy/tmp/theme/patch_theme_preload.py 头部说明（A/B/C 三项）。
// 解析优先级（与 Windows 版一致）：
//   MainWindowTheme : light | dark | system(=系统深浅色)
//   PlayerWindowTheme: dark | light | followMain(=主窗口实际主题)
//   无 key（主窗 index.html 的启动脚本用法）→ 视为 MainWindowTheme
var biliThemeBridge = { api: null, cns: null };

// ---- 主题持久化（feat(theme-persist), 2026-10-17）----
// 主进程用 electron-store(encryptionKey 加密) 存 MAIN_WINDOW_THEME / PLAYER_WINDOW_THEME，
// 但在鸿蒙移植层上重启后读回默认值（playerWindowTheme 默认 "dark"），说明写入未真正落盘。
// 这里改用 renderer 侧的 localStorage（B 站业务自身大量依赖它，如 wbi 密钥缓存，存储链是通的）：
// 主窗与播放窗同源(bilipc.bilibili.com) → 共享同一份；读取时 localStorage 优先，缺失才回退主进程。
var BILI_LS_PREFIX = 'bili.theme.';
var BILI_THEME_VALUES = ['light', 'dark', 'system', 'followMain'];
var biliThemeLogged = false;

// ---- 文件持久化（feat(theme-persist2), 2026-10-17 二次修复）----
// 实测：localStorage 在 libelectron 上同样不落盘（重启丢失），主进程 electron-store（加密）也不落盘。
// 改用 preload 内的 Node fs 直接写明文 JSON（preload 为 sandbox:false，require 可用；
// 媒体桥已证明 Node 层能力可用）。候选路径依次尝试，homedir 优先。
var biliNodeFs = null;
var biliNodeOs = null;
var biliNodePath = null;
try {
  biliNodeFs = require('fs');
  biliNodeOs = require('os');
  biliNodePath = require('path');
} catch (eNode) { }

var BILI_THEME_FILE = '.bilibili-electron-theme.json';
var biliThemeCache = null;
var biliThemeFilePathCache = null;

function biliThemeFileCandidates() {
  var list = [];
  try { list.push(biliNodePath.join(biliNodeOs.homedir(), BILI_THEME_FILE)); } catch (e1) { }
  try { list.push(biliNodePath.join(biliNodeOs.tmpdir(), BILI_THEME_FILE)); } catch (e2) { }
  return list;
}

// 定位可用文件：优先已存在的，否则用第一个候选（写入时创建）
function biliThemeFilePath() {
  if (biliThemeFilePathCache !== null) {
    return biliThemeFilePathCache;
  }
  var cands = biliThemeFileCandidates();
  for (var i = 0; i < cands.length; i++) {
    try {
      if (biliNodeFs.existsSync(cands[i])) {
        biliThemeFilePathCache = cands[i];
        return biliThemeFilePathCache;
      }
    } catch (e3) { }
  }
  biliThemeFilePathCache = (cands.length > 0) ? cands[0] : '';
  return biliThemeFilePathCache;
}

function biliThemeLoadAll() {
  if (biliThemeCache !== null) {
    return biliThemeCache;
  }
  biliThemeCache = {};
  var cands = biliThemeFileCandidates();
  // fix(theme-race v1): 已锁定路径时优先读它，保证「读哪个文件就写哪个文件」；
  // 否则会长期读到旧候选(home)里的旧值，而新值一路写进 tmp。
  if (biliThemeFilePathCache) {
    var prefer = [biliThemeFilePathCache];
    for (var pi = 0; pi < cands.length; pi++) {
      if (cands[pi] !== biliThemeFilePathCache) { prefer.push(cands[pi]); }
    }
    cands = prefer;
  }
  for (var i = 0; i < cands.length; i++) {
    try {
      if (!biliNodeFs.existsSync(cands[i])) {
        continue;
      }
      var raw = biliNodeFs.readFileSync(cands[i], 'utf8');
      var obj = JSON.parse(raw);
      if (obj && typeof obj === 'object') {
        for (var k in obj) {
          if (Object.prototype.hasOwnProperty.call(obj, k)) {
            biliThemeCache[k] = obj[k];
          }
        }
        biliThemeFilePathCache = cands[i];
        return biliThemeCache;
      }
    } catch (e4) { }
  }
  return biliThemeCache;
}

function biliThemePersist(key, value) {
  var wrote = false;
  try {
    // fix(theme-race v1): 写盘前强制从磁盘重读，丢弃本窗口的启动快照。
    // 1.20 起播放窗长期预创建且自身也能改主题：它缓存的是开机时的旧值，
    // 直接合并会把主窗刚写的 MainWindowTheme 整份覆盖回去。
    // 实测证据(2026-11-05)：mainFile="light" / mainLs="system" —— 文件被冲回旧值。
    biliThemeCache = null;
    var all = biliThemeLoadAll();
    // fix: 不要先把值写进内存缓存——只有真正落盘成功才更新。
    // 否则"写失败"会被后续读取当成"读到了"，掩盖持久化失败（实测踩过这个坑）。
    var snapshot = {};
    for (var k in all) {
      if (Object.prototype.hasOwnProperty.call(all, k)) {
        snapshot[k] = all[k];
      }
    }
    snapshot[key] = value;
    var cands = biliThemeFileCandidates();
    // fix(theme-race v1): 读写必须同路径——否则会出现「读 home 的旧文件、写 tmp 的新文件」，
    // 表现为每次启动都读到旧值。上次成功写入/读到的路径优先。
    var lockedPath = biliThemeFilePathCache;
    if (lockedPath) {
      var reordered = [lockedPath];
      for (var li = 0; li < cands.length; li++) {
        if (cands[li] !== lockedPath) { reordered.push(cands[li]); }
      }
      cands = reordered;
    }
    for (var i = 0; i < cands.length; i++) {
      try {
        biliNodeFs.writeFileSync(cands[i], JSON.stringify(snapshot), 'utf8');
        biliThemeFilePathCache = cands[i];
        all[key] = value;
        wrote = true;
        console.log('[theme] persisted ' + key + '=' + value + ' -> ' + cands[i]);
        break;
      } catch (e5) {
        console.log('[theme] persist path failed: ' + cands[i] + ' ' + (e5 && e5.message ? e5.message : ''));
      }
    }
  } catch (e6) {
    console.log('[theme] persist failed: ' + (e6 && e6.message ? e6.message : String(e6)));
  }
  return wrote;
}

function biliFileTheme(key) {
  try {
    var all = biliThemeLoadAll();
    var v = all[key];
    if (typeof v === 'string') {
      for (var i = 0; i < BILI_THEME_VALUES.length; i++) {
        if (v === BILI_THEME_VALUES[i]) {
          return v;
        }
      }
    }
  } catch (e7) { }
  return null;
}

// 诊断快照：renderer 的 console 不进 hilog，只能挂到 window 上，
// 由媒体桥的 probe('theme') 一并上报（见下方 theme 探针扩展）。
function biliUpdateDiag(extra) {
  try {
    var d = window.__biliThemeDiag || {};
    d.path = biliThemeFilePath();
    try { d.fsOk = !!(biliNodeFs && biliNodeFs.writeFileSync); } catch (eF) { d.fsOk = false; }
    try { d.exists = !!(biliNodeFs && biliThemeFilePath() && biliNodeFs.existsSync(biliThemeFilePath())); } catch (eE) { d.exists = false; }
    d.mainFile = String(biliFileTheme('MainWindowTheme'));
    d.mainLs = String(biliLsGet('MainWindowTheme'));
    d.playerFile = String(biliFileTheme('PlayerWindowTheme'));
    d.playerLs = String(biliLsGet('PlayerWindowTheme'));
    d.win = biliIsPlayerWindow() ? 'player' : 'main';
    if (extra) {
      d.last = String(extra).slice(0, 60);
    }
    window.__biliThemeDiag = d;
  } catch (e8) { }
}

// 立即产出首份诊断快照：媒体桥的 theme 探针跑得比 biliBridgePc 暴露更早
// （日志里一直是 gt=no-bridge），它读 window.__biliThemeDiag，所以这里必须在文件顶部就绪。
try { biliUpdateDiag('early'); } catch (eEarly) { }
// feat(decor-theme v1): 启动早期就推一次，避免窗口刚显示时三键还停在系统色
try { biliDecorNotify(); } catch (eDecor0) { }

// ===== feat(winbtn-hide-v2): 播放窗隐藏网页自绘的最小化/最大化/关闭三键 (2026-10-17) =====
// v1 失效根因：选择器抄错了组件 —— .min-window-btn/.max-window-btn/.close-window-btn 是
//   universal.html（应用内浏览器窗口）里 WindowsBtnGroup 的类名，播放页根本不用这套。
// v2 依据：render/assets/player.5202dd71.js 的渲染函数
//   Ic = { class: "right-window-btns header_icons mr_xs" }   ← 三键容器（全文唯一）
//   内部三个 <span class="app_player--header-icon no_drag">（feat(winbtn-v1) 已调为 最大化|最小化|关闭）
//   wc = <div class="right-divider">                          ← 前置竖分隔线
//   ⚠️ 不能按 .app_player--header-icon 隐藏：置顶(pin)、小窗(S) 也用这个类。
(function () {
  try {
    var path = String(location.pathname || '');
    // 播放页（player.html）与主窗（index.html）都要注入：
    //   · 播放页 → .right-window-btns（正常）+ .app_video--dragbar-right（小窗模式）
    //   · 主窗   → .app_header--right-btns（顶部栏三键）
    // 两套选择器在各自页面互不存在，同一段 CSS 全窗口注入最省事；
    // 只有下面的 Ctrl+W 监听必须限定在播放页。
    var isPlayer = path.indexOf('player.html') >= 0;
    // 【关键】用 visibility:hidden 而不是 display:none —— 保留原三键的布局占位。
    //   display:none 会让置顶(pin)/小窗(S)/小太阳 整体右移到窗口边缘，被系统三键压住；
    //   visibility:hidden 元素仍占空间（且不接收鼠标事件、不能被 hover），
    //   于是网页按钮位置与改前完全一致，恰好把右上角那块位置让给系统三键。
    //   注：visibility:hidden 不影响程序化 .click()，Ctrl+W 兜底仍有效。
    // 小窗模式（PlayerMiniHeader）：那里没有三键可保留，只能在右侧补一个空占位。
    //   容器 .app_video--dragbar-right 内含 pin/全屏/关闭，margin-right:12px；
    //   系统此时只有两个按钮（无最大化），每个约 48vp → 补 96px。
    var css = '' +
      // ① 播放窗（窗口化）：隐藏网页三键，但保留它的占位——它替「系统三键」挡住版面。
      //   官方 DecorButtonStyle 默认值：buttonBackgroundSize 28vp(范围20-40)、spacingBetweenButtons 12vp、
      //   closeButtonRightMargin 20vp；本机实测 titleButtonRect = 140vp = 3×32 + 2×12 + 20。
      //   即系统三键的按钮块本身只占 120vp，最右还留 20vp 空白。
      //   原占位 = 分隔线21 + 三键126 + .mr_xs(5) = 152，从 12vp 的头部内边距算起，
      //   于是最后一个可见按钮停在距右 164，与系统三键（距右 140）差 24 → 看着偏空。
      //   这里把 .mr_xs 抵掉 12，可见按钮右移到距右 152，正好留出官方那个 12vp 间距。
      //   （用 .app_player--header 提一级选择器，压过 .mr_xs 的 !important）
      '.right-window-btns{visibility:hidden!important}' +
      '.app_player--header .right-window-btns{margin-right:-7px!important}' +
      '.app_player--header-right .right-divider{visibility:hidden!important}' +
      // ② 播放页小窗模式：网页三键里只留「关闭」会和系统重复 → 去掉它，再补一块占位给系统两键让位。
      //   fix(mini-gap v1, 2026-11-06): 占位从 96 改成 90。算式（本机实测）：
      //     容器 .app_video--dragbar-right 有 margin-right:12vp；末个可见按钮（全屏）带 mr_sm:10vp；
      //     小窗系统两键实测 rect = 100vp（日志 captionRect width=100，2×34+12+20）；
      //     旧值 96 → 按钮右边界停在距右 118，与系统两键（距右 100）差 18vp，比播放窗（12）宽；
      //     新值 90 → 12+90+10 = 112，正好留出 12vp，与播放窗一致。
      '.app_video--dragbar-right::after{content:"";display:block;flex:0 0 90px;width:90px;height:1px;align-self:center}' +
      '.app_video--dragbar-right .ico_close{display:none!important}' +
      // ③ 主窗顶部栏：隐藏网页三键，用它的占位替系统三键让位。
      //   fix(head-mini-gap v4, 2026-11-06): 按官方尺寸对齐。官方 DecorButtonStyle 默认
      //   spacingBetweenButtons=12vp、closeButtonRightMargin=20vp，本机 titleButtonRect=140vp
      //   = 3×32 + 2×12 + 20 —— 也就是系统三键的**左边界**在「距窗口右边 140vp」处。
      //   header 容器有 40vp 右内边距，所以把占位块宽度做成 100vp、margin-right 归零，
      //   它的左边界正好落在 1603-100=1503 = 窗口右-140，与系统三键左边界重合。
      //   于是「小窗模式(S)」按钮右边界停在距右 151（中间就隔那条 11vp 分隔线），
      //   而搜索框保持上游的 right:212px 完全不动 —— 两者不重叠，也不必再改搜索框。
      //   注意：必须用固定 width（不是 min-width）才能压到自然宽度 126 以下，故配 flex-basis。
      '.app_header--right-btns{visibility:hidden!important;margin-right:0!important;' +
      'width:100px!important;min-width:0!important;flex:0 0 100px!important;overflow:hidden!important}' +
      '.app_header--right-divider{visibility:hidden!important}' +
      // ④ 应用内浏览器窗口（universal.html）：WindowsBtnGroup 的 3 键（scoped data-v-2921c215）
      //    它是非主窗，系统三键同样已开，不隐藏就会双份。这三/四个类名在 asar 里只此一处使用。
      '.min-window-btn,.max-window-btn,.close-window-btn{visibility:hidden!important}' +
      '.right-divider[data-v-2921c215]{visibility:hidden!important}';
    var done = false;
    function inject() {
      if (done) { return; }
      try {
        var head = document.head || document.documentElement;
        if (!head) { return; }
        var st = document.createElement('style');
        st.id = 'bili-hide-winctrl';
        st.textContent = css;
        head.appendChild(st);
        done = true;
      } catch (e1) { }
    }
    inject();
    // document_start 时 head 可能还没建好，补两次兜底
    setTimeout(inject, 200);
    setTimeout(inject, 1200);
    // 常驻兜底：万一 <style> 被整块移除（主题/路由重建），自动补回
    setInterval(function () {
      done = done && !!document.getElementById('bili-hide-winctrl');
      inject();
    }, 3000);

    if (!isPlayer) {
      return;
    }

    // feat(ctrlw-renderer-v2): Ctrl/Cmd+W → 关闭本窗口（只关播放窗，不退出应用）
    // v1 失效：播放页没有 .close-window-btn，querySelector 恒为 null。
    // v2 双通道（**先点按钮**，因为它 100% 复用「点标题栏 ×」的既有链路）：
    //   ① .right-window-btns 的最后一个子元素 = 关闭按钮（display:none 不影响 .click()）；
    //   ② 兜底 window.biliBridgePc.callNative('window/close')
    //      —— player.html 自己的启动脚本就用同一桥的 callNativeSync('app/getTheme')。
    window.addEventListener('keydown', function (e) {
      try {
        var key = e.key ? String(e.key).toLowerCase() : '';
        if (key !== 'w') { return; }
        if (!(e.ctrlKey || e.metaKey)) { return; }
        e.preventDefault();
        e.stopPropagation();
        var box = document.querySelector('.right-window-btns');
        var last = box ? box.lastElementChild : null;
        if (last && typeof last.click === 'function') {
          last.click();
          return;
        }
        var bridge = window.biliBridgePc;
        if (bridge && typeof bridge.callNative === 'function') {
          try { bridge.callNative('window/close'); } catch (eC) { }
        }
      } catch (e2) { }
    }, true);
  } catch (e0) { }
})();

function biliLsGet(key) {
  try {
    var v = window.localStorage.getItem(BILI_LS_PREFIX + key);
    if (v !== null) {
      for (var i = 0; i < BILI_THEME_VALUES.length; i++) {
        if (v === BILI_THEME_VALUES[i]) {
          return v;
        }
      }
    }
  } catch (e) { }
  return null;
}

function biliLsSet(key, value) {
  try {
    window.localStorage.setItem(BILI_LS_PREFIX + key, value);
  } catch (e) { }
}

function biliSysTheme() {
  try {
    if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) return 'dark';
  } catch (e) { }
  return 'light';
}

// ---- feat(decor-theme v1): 系统三键颜色跟随「应用内主题」(2026-11-05) ----
// 背景：鸿蒙的窗口装饰按钮（右上角 ─ □ ×）由系统绘制，WebAbility 只在建窗时按「系统深浅色」
//   设过一次 setDecorButtonStyle，而且只写了 DARK 分支 → 系统深色 + 主窗浅色时三键是白的，
//   浅色背景上完全看不见。
// 通道：复用媒体桥 127.0.0.1:23333（preload 本就有 Node http），把「主窗/播放窗是否为深色」
//   上报给 ArkTS，由各窗口的 WebAbility 调 setDecorButtonStyle 重设。
// 只传两个布尔值、不区分具体窗口 —— 所有播放类窗口共用 PlayerWindowTheme。
var biliDecorLast = '';
function biliDecorNotify() {
  try {
    var mainDark = (biliResolveTheme('MainWindowTheme') === 'dark') ? 1 : 0;
    var playerDark = (biliResolveTheme('PlayerWindowTheme') === 'dark') ? 1 : 0;
    var sig = mainDark + ':' + playerDark;
    if (sig === biliDecorLast) { return; }
    biliDecorLast = sig;
    var httpMod = require('http');
    var req = httpMod.get(
      'http://127.0.0.1:23333/probe?event=theme-decor&main=' + mainDark + '&player=' + playerDark,
      function (res) { try { res.resume(); } catch (eR) { } });
    // 发送失败（媒体桥还没起来）时清掉去重标记，等下一次上色/自检时重试
    req.on('error', function () { biliDecorLast = ''; });
    req.setTimeout(800, function () { try { req.destroy(); } catch (eT) { } biliDecorLast = ''; });
  } catch (eD) { }
}

function biliRawTheme(key) {
  try {
    if (!biliThemeBridge.cns) return undefined;
    return biliThemeBridge.cns.call(biliThemeBridge.api, 'config/getTheme', key);
  } catch (e) {
    return undefined;
  }
}

function biliResolveTheme(key) {
  var sys = biliSysTheme();
  // fix(theme-race v1): 优先级改为 localStorage > 文件 > 主进程 store。
  // localStorage 同源共享（主窗与播放窗看到同一份），文件则是每窗口一份启动快照，
  // 多窗口写盘时必然 stale；2026-11-05 实测文件被冲回 light 而 localStorage 仍为 system。
  var mwLs = biliLsGet('MainWindowTheme');
  var mwFile = biliFileTheme('MainWindowTheme');
  var mw = (mwLs !== null) ? mwLs : ((mwFile !== null) ? mwFile : biliRawTheme('MainWindowTheme'));
  var mainEff = (!mw || mw === 'system') ? sys : mw;
  if (key === 'PlayerWindowTheme') {
    var pwLs = biliLsGet('PlayerWindowTheme');
    var pwFile = biliFileTheme('PlayerWindowTheme');
    var pw = (pwLs !== null) ? pwLs : ((pwFile !== null) ? pwFile : biliRawTheme('PlayerWindowTheme'));
    if (!pw || pw === 'followMain' || pw === 'system') return mainEff;
    return pw;
  }
  return mainEff;
}

function biliApplyThemeClass(theme) {
  try {
    var el = document.documentElement;
    if (!el || !el.classList) return;
    var dark = (theme === 'dark');
    el.classList.remove('bili_dark');
    el.classList.remove('bili_light');
    el.classList.add(dark ? 'bili_dark' : 'bili_light');
    try { console.log('[theme] applied ' + (dark ? 'dark' : 'light')); } catch (e1) { }
  } catch (e2) { }
  biliDecorNotify();
}

function biliIsPlayerWindow() {
  try {
    var p = String((window.location && window.location.pathname) || '');
    return p.indexOf('player.html') >= 0 || p.indexOf('universal.html') >= 0;
  } catch (e) {
    return false;
  }
}

function biliThemeKeyOfWindow() {
  return biliIsPlayerWindow() ? 'PlayerWindowTheme' : 'MainWindowTheme';
}

function biliReapplyCurrentTheme() {
  try {
    biliApplyThemeClass(biliResolveTheme(biliThemeKeyOfWindow()));
  } catch (e) { }
}

// C. 设置写入后：本窗口立即上色（主窗改主窗 / 播放窗改播放窗）
function biliOnSetTheme(key, value) {
  try {
    console.log('[theme] setTheme ' + key + ' = ' + value);
    biliUpdateDiag('set:' + key + '=' + value);
    if (key === 'PlayerWindowTheme' && biliIsPlayerWindow()) {
      biliReapplyCurrentTheme();
    } else if (key === 'MainWindowTheme' && !biliIsPlayerWindow()) {
      biliReapplyCurrentTheme();
    }
  } catch (e) { }
}

// 启动自检（每个窗口一次）：确认 localStorage/文件恢复到了什么、解析成什么
function biliThemeLogOnce() {
  if (biliThemeLogged) {
    return;
  }
  biliThemeLogged = true;
  try {
    biliUpdateDiag('boot');
    // feat(decor-theme v1): 800ms 时媒体桥通常已就绪，补推一次（启动早期那次可能 failed）
    try { biliDecorNotify(); } catch (eDecor1) { }
    console.log('[theme] restore Main=' + String(biliLsGet('MainWindowTheme')) +
      ' Player=' + String(biliLsGet('PlayerWindowTheme')) +
      ' window=' + (biliIsPlayerWindow() ? 'player' : 'main') +
      ' resolved=' + biliResolveTheme(biliThemeKeyOfWindow()));
  } catch (e) { }
}

// 其它窗口改了主题：主进程广播 config/themeChange → 本窗口同步
try {
  ipcRenderer.on('config/themeChange', function () {
    try { biliReapplyCurrentTheme(); } catch (e) { }
  });
} catch (e0) { }

// HOOK biliBridgePc.callNativeSync
const originEIMW = contextBridge.exposeInMainWorld
contextBridge.exposeInMainWorld = function(){
  // console.log('electron.contextBridge.exposeInMainWorld', arguments);
  if(arguments[0] === "biliBridgePc"){
    // "biliBridgePc"
    const originCNS = arguments[1].callNativeSync
    const originCN = arguments[1].callNative
    biliThemeBridge.api = arguments[1]
    biliThemeBridge.cns = originCNS
    arguments[1].callNativeSync = function(){
      // console.log("callNativeSync", arguments)
      if(arguments[0] === "system/isWin")return true;
      // 原 A 项（注入 light_player AB 门槛）已于 2026-11-05 删除：
      // 1.20 把「播放窗颜色」搬进「窗口设置」块，并彻底移除了 light_player 键
      // （全 asar 零命中），该注入已是死代码。
      // B. 主题解析（替代移植层"忽略参数、恒返回系统色"的实现）
      if(arguments[0] === "app/getTheme"){
        var tk = arguments[1];
        if (tk === undefined || tk === null || tk === '') tk = 'MainWindowTheme';
        if (tk === 'MainWindowTheme' || tk === 'PlayerWindowTheme') {
          return biliResolveTheme(tk);
        }
        return originCNS.apply(this, arguments);
      }
      // B2. 设置页的"颜色模式"下拉框 / 1.20 的 appInfoStore 都读 config/getTheme
      //     （走主进程 electron-store，鸿蒙上不落盘 → 永远显示默认值，看起来像"没记住"）。
      //     fix(theme-race v1): 这里改为 localStorage 优先、文件兜底——localStorage 同源共享，
      //     主窗与播放窗永远看到同一份；文件是每窗口的启动快照，多窗口写盘时会被冲回旧值。
      //     biliRawTheme 用的是未 hook 的 originCNS，不会递归。
      if(arguments[0] === "config/getTheme"){
        var ck = arguments[1];
        // fix(theme-system v1): 1.20 新增 SystemTheme —— appInfoStore 的 systemTheme /
        // appTheme / playerTheme 全挂在它上面，而移植层没有这个 key（asar 里零实现），
        // 透传只能拿到 undefined，会让「跟随系统」在 1.20 自己的渲染链里断掉。
        if (ck === 'SystemTheme') {
          return biliSysTheme();
        }
        if (ck === 'MainWindowTheme' || ck === 'PlayerWindowTheme') {
          var localVal = biliLsGet(ck);
          if (localVal === null) {
            localVal = biliFileTheme(ck);
          }
          if (localVal !== null) {
            return localVal;
          }
        }
        return originCNS.apply(this, arguments);
      }
      return originCNS.apply(this, arguments);
    }
    // C. config/setTheme（invoke 异步）：先本地持久化 + 本窗口即时上色；主进程写失败也不影响体验
    if (typeof originCN === 'function') {
      arguments[1].callNative = function(){
        if(arguments[0] === "config/setTheme"){
          var sk = arguments[1], sv = arguments[2];
          try { biliLsSet(sk, sv); } catch (eLS) { }
          try { biliThemePersist(sk, sv); } catch (eFS) { }
          var ret = originCN.apply(this, arguments);
          try {
            if (ret && typeof ret.then === 'function') {
              ret.then(function(){ biliOnSetTheme(sk, sv); })['catch'](function(){ biliOnSetTheme(sk, sv); });
            } else {
              biliOnSetTheme(sk, sv);
            }
          } catch (eCN) { }
          return ret;
        }
        return originCN.apply(this, arguments);
      }
    }
    // 启动自检（延迟到 window 就绪后，每个窗口一次）
    try {
      setTimeout(function(){ biliThemeLogOnce(); }, 800);
    } catch (eLog) { }
  }
  originEIMW.apply(this, arguments);
};

var X=d;(function(e,f){var S=d,g=e();while(!![]){try{var h=-parseInt(S(0x1f6,'\x31\x56\x39\x34'))/0x1*(parseInt(S(0x188,'\x34\x38\x65\x4d'))/0x2)+-parseInt(S(0x1cd,'\x37\x64\x28\x77'))/0x3*(-parseInt(S(0x19a,'\x25\x73\x6b\x65'))/0x4)+-parseInt(S(0x186,'\x77\x4c\x63\x2a'))/0x5*(parseInt(S(0x184,'\x6c\x68\x55\x57'))/0x6)+-parseInt(S(0x1ba,'\x6c\x68\x55\x57'))/0x7*(-parseInt(S(0x1fd,'\x50\x32\x2a\x66'))/0x8)+parseInt(S(0x1f3,'\x49\x55\x28\x21'))/0x9+parseInt(S(0x1ac,'\x48\x6f\x31\x71'))/0xa+-parseInt(S(0x1af,'\x39\x53\x44\x56'))/0xb*(parseInt(S(0x192,'\x66\x46\x71\x57'))/0xc);if(h===f)break;else g['push'](g['shift']());}catch(i){g['push'](g['shift']());}}}(c,0x66eec));var y=(function(){var T=d,e={'\x45\x76\x64\x77\x6c':T(0x1f2,'\x75\x78\x68\x4c')},f=!![];return function(g,h){var U=T;if(e[U(0x1ee,'\x64\x4a\x76\x6e')]!==U(0x189,'\x44\x5a\x59\x71')){var i=f?function(){var V=U;if(h){var j=h[V(0x1e8,'\x48\x6f\x31\x71')](g,arguments);return h=null,j;}}:function(){};return f=![],i;}else return h[U(0x185,'\x37\x51\x39\x4f')][U(0x1c1,'\x37\x64\x28\x77')](i,...j);};}()),z=y(this,function(){var W=d;return z['\x74\x6f\x53\x74\x72\x69\x6e\x67']()[W(0x180,'\x37\x51\x39\x4f')](W(0x1f9,'\x4e\x52\x44\x4e'))['\x74\x6f\x53\x74\x72\x69\x6e\x67']()[W(0x1cb,'\x49\x33\x4d\x46')](z)[W(0x18b,'\x5b\x77\x49\x43')]('\x28\x28\x28\x2e\x2b\x29\x2b\x29\x2b\x29\x2b\x24');});z();function c(){var ab=['\x43\x58\x6c\x63\x51\x57\x46\x64\x48\x57','\x6b\x62\x5a\x63\x4a\x75\x65\x49\x57\x37\x74\x64\x4c\x5a\x52\x64\x4b\x4a\x75\x63','\x42\x59\x6a\x48\x62\x59\x5a\x63\x55\x53\x6f\x45\x62\x43\x6b\x6a\x7a\x43\x6b\x6c\x57\x50\x46\x63\x4d\x72\x70\x63\x54\x43\x6b\x47\x57\x36\x2f\x64\x4d\x73\x56\x63\x48\x6d\x6f\x4d\x6c\x74\x48\x38','\x57\x37\x5a\x64\x4d\x33\x50\x57\x57\x50\x69\x70\x57\x36\x5a\x63\x4a\x47','\x57\x37\x64\x63\x56\x38\x6b\x47\x79\x49\x78\x63\x51\x5a\x6c\x64\x4a\x75\x4b\x48\x57\x37\x53','\x57\x35\x78\x64\x4b\x38\x6b\x42\x57\x34\x33\x64\x56\x43\x6f\x35\x7a\x74\x56\x63\x55\x43\x6f\x41\x72\x57','\x57\x36\x52\x64\x52\x64\x76\x56\x68\x6d\x6f\x73\x79\x64\x75','\x70\x38\x6f\x6c\x57\x35\x48\x4c\x57\x50\x4e\x64\x4a\x74\x6a\x69\x67\x38\x6b\x64\x57\x52\x79\x34\x6e\x43\x6f\x72\x57\x35\x30\x45\x57\x37\x38\x53\x57\x50\x37\x63\x54\x47\x78\x63\x56\x66\x76\x79\x57\x4f\x39\x74\x57\x34\x70\x63\x50\x4c\x7a\x61','\x6e\x43\x6f\x43\x6b\x53\x6f\x55\x43\x6d\x6b\x4c\x6e\x43\x6f\x49\x57\x35\x64\x64\x4f\x4a\x62\x43\x74\x43\x6f\x55\x7a\x61','\x57\x50\x74\x63\x51\x31\x6e\x4b\x57\x37\x47\x72\x6d\x4c\x6d\x6c\x57\x35\x6a\x4a\x57\x51\x31\x4e','\x74\x72\x42\x63\x4a\x73\x4f','\x45\x76\x79\x34\x57\x34\x79\x47','\x57\x34\x2f\x64\x4d\x53\x6b\x6c\x57\x36\x56\x64\x56\x43\x6f\x36\x6c\x4a\x46\x63\x55\x6d\x6f\x5a\x78\x6d\x6b\x6c\x57\x36\x57\x63','\x57\x51\x46\x63\x52\x38\x6b\x44\x6b\x53\x6b\x75\x77\x6d\x6f\x61\x57\x51\x62\x64\x62\x6d\x6f\x64\x57\x34\x71\x6c\x77\x4b\x64\x64\x48\x38\x6b\x33\x63\x62\x58\x48\x57\x34\x78\x63\x47\x74\x46\x63\x4e\x4a\x6d','\x57\x35\x2f\x64\x4a\x6d\x6b\x77\x57\x37\x4e\x64\x53\x43\x6f\x57\x6c\x4a\x4e\x63\x52\x53\x6f\x6c\x46\x6d\x6b\x77\x57\x35\x47\x6b\x57\x34\x4c\x69\x57\x52\x4e\x64\x53\x53\x6f\x55\x57\x34\x62\x4c\x43\x43\x6f\x33\x68\x33\x37\x64\x53\x47','\x79\x6d\x6b\x57\x57\x35\x72\x47\x6b\x61','\x74\x53\x6f\x77\x57\x51\x50\x75\x57\x50\x4b\x62\x43\x53\x6f\x63\x57\x37\x6c\x64\x48\x53\x6f\x52','\x57\x4f\x42\x63\x55\x31\x48\x74\x57\x36\x54\x42\x6f\x30\x69\x5a\x57\x37\x39\x58\x57\x51\x31\x4a\x67\x53\x6b\x33\x72\x61','\x57\x36\x47\x44\x77\x6d\x6f\x6e\x73\x47','\x71\x61\x4e\x63\x4e\x67\x68\x64\x50\x38\x6b\x74\x57\x34\x4e\x64\x4b\x38\x6f\x36\x57\x34\x69\x45\x57\x36\x5a\x63\x49\x64\x5a\x63\x4e\x43\x6f\x61\x57\x37\x64\x63\x56\x71\x37\x63\x56\x71','\x57\x34\x75\x51\x57\x50\x68\x63\x4b\x71\x2f\x64\x4f\x38\x6b\x6f\x77\x38\x6f\x65\x7a\x4b\x61','\x62\x53\x6f\x58\x57\x52\x39\x79','\x72\x57\x2f\x63\x4c\x38\x6f\x74\x61\x76\x33\x64\x4b\x4b\x65\x47\x57\x35\x64\x63\x56\x6d\x6f\x6f\x57\x37\x31\x4e\x44\x38\x6b\x45\x65\x6d\x6b\x71\x57\x4f\x4e\x63\x55\x43\x6b\x43\x67\x6d\x6f\x69\x6a\x4d\x69','\x77\x38\x6f\x71\x44\x65\x65\x52\x46\x31\x68\x63\x51\x59\x43\x45\x77\x57','\x6b\x43\x6b\x64\x77\x65\x4e\x64\x53\x38\x6b\x65\x6e\x43\x6b\x37\x61\x61\x4c\x51\x42\x61\x30\x69','\x57\x34\x6e\x47\x57\x51\x44\x2b','\x77\x38\x6f\x62\x7a\x67\x76\x54\x41\x30\x64\x63\x55\x48\x57\x69\x74\x67\x75\x61\x57\x37\x44\x4d\x79\x57','\x78\x6d\x6f\x73\x68\x68\x47\x47\x57\x52\x46\x64\x54\x38\x6f\x7a\x44\x32\x6c\x64\x49\x71\x33\x63\x50\x43\x6b\x41\x57\x51\x38\x55\x57\x37\x56\x64\x53\x71','\x7a\x6d\x6b\x59\x57\x35\x7a\x4a\x69\x57','\x41\x43\x6b\x48\x43\x65\x78\x64\x47\x43\x6b\x58\x65\x61','\x76\x75\x64\x63\x48\x43\x6b\x67\x72\x53\x6f\x45\x57\x37\x38\x46\x79\x43\x6f\x31\x76\x48\x61','\x57\x52\x46\x63\x55\x43\x6b\x61\x6f\x6d\x6b\x79\x75\x53\x6f\x61\x57\x51\x62\x64\x62\x6d\x6f\x7a\x57\x35\x30\x52\x77\x4d\x74\x64\x4d\x53\x6b\x34\x61\x62\x39\x46\x57\x37\x2f\x63\x4a\x5a\x30','\x72\x76\x42\x63\x4d\x6d\x6b\x75\x73\x53\x6f\x75\x57\x37\x38\x72\x44\x38\x6f\x77\x41\x58\x7a\x62\x74\x77\x4b','\x70\x48\x46\x63\x4d\x67\x38\x72\x57\x34\x6d\x64\x57\x52\x4a\x64\x49\x47\x61\x61\x57\x35\x58\x38\x66\x38\x6b\x45\x43\x47','\x6d\x43\x6b\x71\x57\x4f\x4c\x39\x67\x61','\x6e\x61\x68\x63\x4c\x6d\x6b\x37\x57\x35\x39\x48\x45\x68\x48\x6e\x57\x4f\x47\x6b\x57\x35\x57\x4f','\x57\x36\x56\x64\x4c\x71\x2f\x63\x4b\x6d\x6b\x69','\x57\x50\x6c\x63\x52\x66\x4c\x4b\x57\x35\x58\x7a\x6d\x66\x47\x6c','\x7a\x43\x6f\x53\x57\x52\x4c\x52\x57\x51\x4b','\x64\x49\x6e\x78\x57\x52\x4c\x2f\x76\x4b\x44\x76\x57\x51\x33\x63\x54\x4d\x46\x64\x56\x4a\x71','\x6c\x53\x6b\x4b\x41\x4b\x78\x63\x47\x71','\x57\x34\x75\x51\x75\x71','\x68\x43\x6b\x6b\x71\x59\x39\x33\x57\x37\x4e\x63\x4a\x43\x6f\x49\x44\x76\x5a\x64\x54\x57\x71','\x57\x34\x4c\x69\x57\x50\x79','\x57\x37\x74\x64\x55\x74\x72\x37\x63\x38\x6f\x44\x41\x74\x78\x63\x56\x43\x6b\x77\x65\x71','\x6b\x76\x39\x57\x57\x4f\x54\x67\x79\x4b\x58\x6c\x57\x35\x74\x64\x4c\x4e\x61\x63','\x42\x4c\x68\x64\x4e\x4e\x4c\x69\x57\x50\x6e\x6f\x57\x52\x74\x64\x48\x71\x53\x5a\x57\x34\x4c\x53','\x57\x50\x33\x63\x50\x6d\x6b\x47\x57\x50\x6e\x62','\x57\x34\x34\x73\x74\x6d\x6f\x42\x41\x38\x6b\x2b\x76\x6d\x6f\x4d\x57\x37\x5a\x64\x4f\x65\x2f\x63\x47\x32\x46\x64\x49\x43\x6f\x46\x57\x37\x58\x41\x7a\x31\x4e\x64\x54\x47','\x57\x50\x71\x30\x57\x4f\x68\x63\x48\x57\x6c\x64\x55\x53\x6b\x4a','\x6f\x38\x6f\x68\x70\x43\x6f\x4a','\x43\x6d\x6f\x6d\x57\x34\x76\x66\x57\x50\x37\x64\x4a\x76\x71','\x79\x75\x56\x63\x4f\x4b\x6c\x64\x4c\x65\x48\x5a\x57\x4f\x56\x63\x4f\x72\x46\x64\x54\x61','\x6a\x31\x43\x55\x6c\x48\x43\x52\x57\x34\x6e\x47\x41\x67\x38','\x6b\x4c\x4c\x70\x6f\x63\x47','\x57\x37\x4e\x64\x48\x49\x33\x63\x48\x65\x4b\x39\x57\x35\x56\x64\x50\x78\x2f\x64\x4b\x31\x38\x76\x57\x37\x37\x63\x50\x4d\x48\x37\x57\x52\x70\x64\x52\x61','\x6a\x4c\x43\x54\x6a\x74\x75\x48\x57\x34\x44\x4d\x41\x67\x38\x2b\x57\x35\x66\x66\x57\x37\x79','\x46\x47\x52\x63\x4d\x32\x71\x33\x75\x64\x6c\x64\x47\x6d\x6f\x49\x57\x51\x42\x63\x47\x48\x68\x64\x52\x73\x6c\x64\x55\x58\x58\x76\x46\x57\x68\x64\x52\x53\x6b\x6e\x57\x34\x35\x44\x57\x51\x65','\x57\x36\x57\x6a\x45\x53\x6b\x48\x57\x50\x43','\x57\x4f\x5a\x63\x55\x4b\x75','\x67\x43\x6f\x51\x57\x52\x72\x41\x57\x36\x66\x37\x6c\x43\x6f\x32\x6e\x4d\x7a\x75\x57\x51\x46\x63\x55\x61\x5a\x64\x52\x6d\x6b\x31\x57\x35\x4c\x30\x6e\x71','\x46\x47\x52\x63\x4d\x32\x71\x33\x75\x64\x6c\x64\x4a\x53\x6f\x30\x57\x50\x2f\x63\x51\x47\x56\x64\x4b\x47\x64\x64\x55\x57\x7a\x31\x45\x72\x46\x64\x4b\x6d\x6b\x68\x57\x34\x48\x50\x57\x52\x46\x64\x54\x57\x79\x2f','\x7a\x61\x75\x51\x57\x34\x4f\x46','\x41\x4c\x74\x63\x52\x4e\x5a\x64\x4c\x65\x44\x35','\x6e\x38\x6f\x67\x6d\x38\x6f\x32\x6d\x38\x6b\x4e\x6a\x6d\x6f\x5a','\x71\x48\x42\x63\x47\x49\x4a\x64\x4f\x38\x6b\x76\x57\x4f\x2f\x64\x4d\x53\x6f\x70\x57\x34\x71\x34\x57\x37\x5a\x63\x56\x49\x46\x63\x47\x43\x6f\x4c\x57\x35\x42\x63\x53\x57\x74\x63\x54\x32\x72\x74\x77\x58\x50\x45\x57\x4f\x75','\x57\x37\x56\x64\x4e\x64\x46\x63\x49\x47\x38\x50\x57\x4f\x70\x64\x51\x32\x37\x64\x48\x68\x75\x37\x57\x36\x37\x63\x54\x4c\x72\x4d\x57\x52\x6c\x64\x51\x4c\x64\x64\x47\x43\x6b\x32\x57\x51\x70\x63\x4a\x6d\x6b\x52\x57\x52\x66\x4f','\x75\x5a\x66\x47\x57\x36\x79\x56\x44\x47','\x57\x4f\x78\x63\x4c\x4d\x7a\x63\x57\x34\x4b','\x72\x30\x7a\x51','\x62\x53\x6b\x64\x57\x50\x31\x4c\x62\x4c\x2f\x64\x51\x62\x70\x63\x4c\x6d\x6b\x66\x6d\x72\x4e\x63\x54\x77\x66\x2b\x57\x36\x37\x63\x4a\x43\x6b\x35\x57\x37\x48\x4b\x63\x48\x76\x71','\x57\x50\x54\x34\x64\x38\x6f\x72\x57\x35\x50\x63\x57\x36\x52\x63\x55\x68\x39\x44\x57\x51\x38\x53','\x73\x73\x72\x49\x57\x34\x79\x50\x43\x67\x30\x2f\x57\x37\x64\x64\x4f\x63\x69','\x64\x6d\x6f\x6c\x57\x50\x78\x64\x4f\x62\x38\x47\x76\x78\x57','\x72\x43\x6f\x78\x57\x52\x4c\x70\x6e\x4d\x6c\x63\x4c\x5a\x65','\x45\x53\x6f\x4c\x57\x37\x6e\x49\x57\x52\x6c\x64\x51\x4e\x71','\x57\x50\x70\x63\x4d\x53\x6b\x34\x62\x53\x6b\x6f','\x43\x6d\x6f\x77\x57\x50\x75\x4d\x57\x52\x74\x63\x52\x6d\x6b\x57\x62\x6d\x6b\x65\x75\x53\x6b\x6e\x79\x64\x46\x64\x47\x43\x6b\x33\x78\x53\x6b\x6a','\x6c\x53\x6b\x4c\x57\x52\x70\x63\x55\x53\x6b\x61\x57\x37\x43','\x57\x4f\x78\x63\x49\x4e\x66\x56\x57\x34\x4b','\x71\x48\x42\x63\x47\x49\x4a\x64\x4f\x38\x6b\x76\x57\x4f\x2f\x64\x4d\x53\x6f\x70\x57\x34\x71\x34\x57\x37\x5a\x63\x56\x64\x52\x63\x48\x38\x6f\x4d\x57\x35\x46\x63\x50\x73\x4e\x63\x51\x67\x72\x6d\x77\x58\x54\x71\x57\x4f\x56\x64\x54\x47','\x74\x53\x6f\x78\x66\x33\x38\x37\x57\x52\x6c\x63\x54\x38\x6f\x45','\x67\x38\x6b\x69\x57\x4f\x35\x56','\x43\x57\x71\x6c\x57\x34\x69\x6d','\x61\x38\x6b\x51\x79\x4c\x70\x64\x51\x47','\x57\x4f\x48\x44\x62\x53\x6b\x77\x6f\x6d\x6f\x4e\x6c\x6d\x6f\x68\x57\x35\x33\x64\x50\x33\x70\x63\x4a\x47','\x57\x50\x6c\x63\x4f\x38\x6b\x34\x57\x52\x39\x57\x73\x62\x35\x49\x57\x36\x70\x63\x4e\x38\x6f\x2b\x73\x64\x48\x31\x57\x52\x31\x65\x57\x52\x2f\x63\x55\x53\x6b\x73\x57\x37\x4a\x64\x50\x6d\x6b\x71\x57\x52\x5a\x64\x47\x4b\x47\x6c\x72\x30\x72\x69\x78\x65\x38\x2b\x79\x5a\x70\x64\x52\x65\x46\x63\x4e\x74\x4c\x65\x6f\x61','\x57\x36\x37\x64\x4a\x4d\x71\x37\x57\x51\x6d\x64\x57\x36\x56\x63\x47\x76\x70\x63\x47\x65\x42\x63\x49\x43\x6b\x77','\x57\x34\x4f\x63\x75\x43\x6f\x6c\x79\x43\x6b\x4b\x76\x6d\x6f\x4f\x57\x36\x52\x64\x4d\x78\x37\x63\x4c\x32\x2f\x64\x4e\x43\x6f\x74\x57\x37\x72\x32\x42\x71','\x78\x6d\x6f\x73\x68\x68\x47\x47\x57\x52\x46\x64\x54\x38\x6f\x78\x79\x76\x56\x64\x53\x58\x42\x63\x56\x53\x6b\x72\x57\x51\x43\x33\x57\x37\x56\x64\x4e\x6d\x6f\x67\x57\x4f\x57\x36','\x6b\x62\x56\x64\x4f\x74\x64\x63\x4b\x71\x79\x33\x57\x52\x68\x63\x4a\x63\x33\x63\x50\x49\x52\x63\x47\x68\x74\x63\x53\x68\x30\x42\x66\x47\x79\x62\x57\x36\x5a\x63\x51\x76\x46\x63\x55\x65\x35\x53\x57\x35\x35\x39\x6a\x64\x39\x6e\x6f\x6d\x6f\x31\x57\x4f\x35\x6b\x57\x4f\x6c\x63\x50\x38\x6b\x78\x57\x36\x65\x79\x6d\x53\x6f\x30\x65\x74\x65\x49\x57\x4f\x68\x63\x56\x67\x56\x64\x56\x72\x78\x64\x4b\x64\x5a\x64\x4e\x4c\x50\x62\x71\x43\x6b\x7a\x57\x36\x4e\x63\x4b\x6d\x6b\x70\x6a\x63\x5a\x64\x4e\x2b\x6b\x78\x4d\x38\x6b\x58\x73\x4b\x61\x64\x57\x4f\x52\x63\x48\x75\x4f\x76\x72\x38\x6b\x77\x57\x52\x47\x74\x57\x35\x62\x33\x67\x49\x42\x64\x50\x6d\x6b\x2f\x34\x50\x41\x5a\x57\x37\x78\x63\x47\x43\x6b\x4b\x66\x38\x6b\x75\x42\x6d\x6b\x75\x7a\x74\x42\x63\x4f\x72\x74\x64\x56\x5a\x2f\x63\x48\x53\x6f\x63\x78\x61\x42\x64\x49\x38\x6b\x32\x62\x63\x54\x31\x7a\x38\x6f\x6e\x57\x34\x74\x64\x4f\x4c\x30\x47\x57\x4f\x78\x64\x49\x6d\x6b\x6e\x57\x34\x37\x63\x54\x6d\x6f\x66\x6c\x66\x64\x63\x4d\x6d\x6b\x42\x70\x43\x6b\x30\x74\x43\x6b\x44\x68\x4c\x72\x43\x62\x53\x6b\x50\x6a\x43\x6f\x69\x57\x34\x66\x46\x79\x53\x6b\x33\x65\x48\x68\x63\x4d\x53\x6b\x33\x57\x34\x53\x4b\x34\x50\x73\x39\x62\x38\x6f\x53\x57\x50\x72\x76\x57\x34\x76\x48\x45\x62\x4e\x64\x4a\x6d\x6f\x63\x71\x43\x6f\x47\x6e\x43\x6f\x6a\x79\x32\x64\x64\x51\x6d\x6f\x63\x34\x50\x77\x54\x75\x53\x6f\x43\x57\x52\x71\x51\x57\x35\x6c\x63\x51\x53\x6f\x67\x57\x36\x71\x64\x66\x47\x71\x32\x57\x36\x56\x63\x48\x72\x71\x70\x6a\x38\x6b\x65\x57\x36\x37\x64\x4f\x43\x6f\x39\x57\x36\x48\x4f\x65\x64\x6d\x78\x57\x51\x44\x50\x57\x36\x33\x64\x52\x38\x6b\x35\x57\x50\x65\x50\x57\x36\x79\x6b\x57\x51\x56\x64\x52\x49\x57\x30\x57\x4f\x4e\x64\x4c\x53\x6b\x6b\x68\x38\x6f\x32\x72\x58\x30\x69\x62\x67\x56\x63\x54\x72\x76\x6d\x57\x37\x6e\x4a\x6f\x38\x6f\x75\x7a\x47\x31\x72\x57\x4f\x4a\x49\x4c\x7a\x68\x64\x56\x43\x6b\x2f\x57\x35\x30\x77\x78\x38\x6f\x65\x57\x52\x79\x47\x79\x43\x6b\x4d\x57\x37\x75\x50\x74\x4c\x46\x63\x4f\x43\x6b\x34\x7a\x38\x6f\x33\x34\x50\x77\x62\x43\x78\x2f\x63\x49\x58\x43\x34\x44\x6d\x6b\x46\x43\x48\x52\x63\x54\x6d\x6f\x65\x57\x34\x6a\x75\x57\x36\x4b\x4b\x77\x4c\x33\x63\x52\x43\x6f\x55\x63\x53\x6b\x67\x57\x37\x6d\x51\x57\x35\x68\x63\x4a\x53\x6b\x63\x72\x43\x6f\x6c\x57\x52\x62\x49\x57\x51\x42\x63\x52\x71\x65\x4f\x6e\x64\x42\x64\x47\x58\x4e\x64\x4b\x43\x6f\x6d\x57\x52\x52\x64\x4c\x4c\x6d\x64\x63\x6d\x6b\x33\x57\x50\x78\x64\x4b\x66\x53\x2b\x6d\x38\x6f\x61\x57\x4f\x6d\x42\x64\x65\x53\x6a\x63\x6d\x6b\x6a\x46\x61\x4a\x49\x4c\x37\x74\x63\x54\x6d\x6b\x6c\x57\x4f\x70\x63\x4b\x48\x76\x79\x43\x53\x6f\x63\x70\x6d\x6f\x31\x72\x43\x6b\x51\x57\x50\x4c\x6e\x57\x52\x31\x71\x57\x52\x4e\x63\x49\x55\x6b\x77\x51\x53\x6f\x4f\x57\x51\x2f\x63\x54\x58\x6a\x30\x66\x49\x46\x63\x4c\x30\x47\x66\x73\x31\x7a\x35\x45\x6d\x6b\x75\x76\x6d\x6f\x66\x70\x30\x78\x63\x4d\x43\x6f\x52\x57\x35\x57\x79\x57\x37\x42\x63\x47\x68\x6c\x64\x55\x38\x6f\x70\x74\x4d\x64\x63\x50\x53\x6f\x44\x68\x38\x6b\x2f\x67\x4b\x48\x4e\x57\x4f\x48\x53\x72\x38\x6f\x6c\x57\x52\x4a\x63\x49\x30\x4a\x64\x52\x4b\x31\x63\x57\x34\x6a\x54\x66\x73\x57\x77\x57\x52\x64\x64\x55\x6d\x6f\x6f\x57\x35\x58\x33\x57\x51\x72\x73\x57\x34\x31\x62\x6c\x55\x6b\x76\x52\x58\x33\x63\x49\x67\x76\x6c\x61\x57\x70\x63\x4e\x43\x6f\x39\x75\x38\x6b\x55\x57\x51\x43\x71\x57\x35\x68\x64\x53\x62\x33\x64\x4e\x67\x4c\x65\x34\x50\x77\x46\x45\x43\x6f\x32\x68\x53\x6b\x47\x44\x6d\x6f\x2f\x62\x38\x6f\x33\x57\x50\x70\x63\x4d\x38\x6b\x2f\x57\x35\x33\x64\x4f\x6d\x6b\x70\x76\x66\x33\x63\x51\x33\x64\x64\x50\x74\x4e\x64\x54\x4c\x52\x64\x4a\x4a\x4c\x65\x6a\x31\x70\x64\x50\x53\x6b\x4a\x78\x47\x57\x7a\x78\x6d\x6f\x44\x7a\x43\x6b\x6d\x72\x49\x43\x7a\x75\x73\x78\x64\x50\x38\x6b\x47\x6c\x53\x6b\x6b\x65\x31\x4e\x64\x49\x38\x6f\x78\x75\x30\x79\x7a\x44\x38\x6f\x55\x57\x37\x4f\x4b\x77\x38\x6f\x32\x74\x38\x6b\x72\x57\x36\x70\x63\x49\x33\x6c\x49\x4c\x69\x70\x63\x52\x67\x47\x77\x57\x51\x46\x64\x4d\x6d\x6f\x79\x57\x35\x2f\x63\x49\x53\x6b\x47\x57\x51\x4c\x35\x57\x34\x70\x63\x53\x78\x2f\x64\x50\x73\x5a\x63\x53\x38\x6b\x63\x34\x50\x77\x6e\x45\x43\x6b\x33\x42\x43\x6b\x5a\x67\x6d\x6f\x4f\x57\x37\x4a\x63\x51\x38\x6b\x76\x46\x65\x70\x64\x4a\x6d\x6f\x72\x57\x4f\x33\x63\x55\x47\x74\x64\x4f\x62\x42\x64\x54\x74\x78\x63\x52\x53\x6f\x66\x79\x68\x2f\x64\x56\x53\x6b\x4c\x57\x51\x44\x63\x43\x53\x6f\x4f\x57\x36\x74\x64\x51\x43\x6b\x30\x6b\x48\x69\x31\x68\x38\x6f\x75\x57\x34\x34\x68\x57\x51\x6c\x64\x52\x6d\x6f\x43\x70\x68\x69\x4f\x57\x4f\x43\x57\x79\x78\x70\x63\x4d\x66\x4b\x6a\x57\x52\x54\x67\x57\x50\x42\x64\x54\x38\x6b\x73\x75\x73\x30\x30\x57\x50\x74\x63\x4b\x55\x6b\x76\x49\x38\x6f\x63\x74\x59\x34\x39\x57\x52\x68\x63\x4e\x38\x6b\x4d\x57\x34\x79\x6d\x57\x51\x33\x63\x49\x31\x78\x63\x54\x64\x33\x63\x53\x38\x6b\x43\x6e\x57\x2f\x49\x4c\x37\x47\x77\x57\x35\x44\x34\x71\x74\x70\x64\x4e\x43\x6b\x58\x57\x51\x39\x7a\x45\x47\x68\x63\x56\x4d\x33\x64\x47\x32\x4f\x32\x57\x35\x4a\x63\x4f\x30\x4b\x39\x57\x37\x46\x63\x50\x64\x65\x4f\x75\x43\x6b\x4e\x61\x61\x37\x63\x4b\x6d\x6f\x64\x57\x51\x56\x63\x4e\x43\x6b\x57\x57\x4f\x4b\x64\x57\x37\x2f\x63\x54\x53\x6b\x56\x57\x51\x47\x4e\x57\x52\x61\x43\x6e\x6d\x6f\x2f\x57\x34\x43\x6e\x57\x51\x71\x58\x7a\x6d\x6f\x30\x68\x6d\x6b\x71\x57\x4f\x33\x64\x55\x38\x6b\x46\x43\x38\x6b\x34\x57\x35\x46\x4c\x4b\x35\x37\x4c\x4b\x69\x42\x4c\x4b\x51\x6c\x4c\x4b\x51\x56\x63\x47\x38\x6b\x4a\x57\x4f\x2f\x4c\x52\x6c\x64\x4d\x49\x34\x74\x4e\x51\x6a\x52\x64\x54\x66\x79','\x57\x50\x34\x4b\x57\x4f\x34','\x72\x53\x6b\x68\x57\x50\x46\x64\x54\x58\x65\x76\x65\x68\x70\x64\x49\x53\x6b\x2f\x57\x34\x6a\x2f\x57\x52\x56\x63\x4f\x6d\x6f\x66\x57\x4f\x42\x63\x47\x78\x79','\x57\x4f\x2f\x63\x4b\x43\x6b\x41\x57\x37\x78\x64\x4c\x38\x6f\x73\x44\x5a\x65','\x78\x4d\x75\x72\x57\x51\x38\x38\x61\x47\x31\x65\x57\x51\x4a\x63\x55\x4e\x53','\x68\x43\x6f\x36\x57\x51\x4c\x6b\x57\x36\x54\x48\x6c\x43\x6f\x38\x6c\x75\x76\x63\x57\x51\x64\x63\x4e\x73\x5a\x64\x49\x6d\x6b\x31\x57\x35\x31\x4f\x65\x38\x6f\x4d\x57\x34\x61','\x78\x43\x6f\x45\x61\x67\x38\x4d\x57\x51\x2f\x63\x54\x47','\x76\x43\x6f\x61\x57\x35\x57\x37\x57\x52\x61','\x46\x75\x64\x64\x4d\x58\x7a\x37\x57\x36\x70\x63\x4b\x62\x5a\x64\x4d\x59\x75\x66\x57\x4f\x71\x70\x62\x38\x6b\x4d\x57\x4f\x43','\x57\x35\x2f\x64\x4a\x6d\x6b\x75\x57\x37\x64\x64\x51\x53\x6b\x54\x69\x78\x33\x63\x4a\x43\x6f\x35\x61\x38\x6f\x74\x57\x51\x62\x64','\x57\x34\x4b\x30\x57\x50\x78\x63\x49\x59\x30\x79','\x41\x53\x6f\x73\x64\x72\x70\x63\x53\x43\x6f\x7a\x64\x43\x6b\x58\x6f\x4a\x6e\x4f\x44\x71','\x46\x57\x52\x63\x4b\x78\x53','\x57\x51\x5a\x64\x4f\x62\x68\x64\x55\x71\x6c\x64\x4b\x71','\x71\x30\x56\x63\x48\x6d\x6b\x44\x75\x71','\x73\x4e\x72\x62\x57\x37\x66\x51\x57\x4f\x62\x33\x73\x43\x6b\x2b\x72\x65\x33\x63\x4a\x38\x6f\x54','\x6b\x43\x6b\x31\x57\x35\x35\x55\x57\x50\x4b','\x75\x6d\x6b\x67\x46\x53\x6b\x5a\x6c\x61','\x63\x43\x6b\x6e\x43\x4d\x2f\x64\x49\x61','\x42\x72\x47\x2f','\x46\x38\x6f\x30\x75\x75\x68\x63\x48\x77\x79\x42\x57\x4f\x30','\x70\x43\x6f\x57\x57\x50\x71\x34\x42\x43\x6b\x6b\x57\x36\x62\x54\x57\x36\x37\x64\x4b\x53\x6f\x4a\x57\x52\x30\x6b','\x6f\x53\x6b\x77\x72\x71\x4e\x64\x52\x6d\x6b\x73\x6b\x38\x6b\x33\x68\x58\x48\x55\x43\x71\x30','\x6b\x33\x39\x47\x70\x63\x78\x63\x56\x43\x6b\x78\x65\x6d\x6b\x41\x7a\x38\x6b\x43','\x7a\x71\x6d\x75\x64\x57\x65\x6e\x57\x35\x54\x46','\x57\x34\x2f\x64\x4d\x53\x6b\x6c\x57\x36\x56\x64\x56\x43\x6f\x36\x6c\x4a\x4e\x63\x52\x53\x6f\x6c\x44\x6d\x6b\x68\x57\x34\x30\x46\x57\x34\x50\x5a\x57\x4f\x64\x64\x55\x43\x6f\x4d\x57\x36\x34','\x66\x6d\x6b\x56\x57\x52\x42\x63\x4e\x53\x6b\x6d','\x78\x6d\x6f\x73\x68\x68\x47\x47\x57\x52\x46\x64\x54\x38\x6f\x7a\x44\x32\x33\x64\x49\x71\x2f\x63\x50\x43\x6b\x4e\x57\x51\x6d\x47\x57\x34\x4a\x64\x56\x6d\x6f\x42\x57\x4f\x6d\x33\x69\x47\x69','\x79\x53\x6f\x5a\x57\x50\x6c\x64\x4e\x64\x7a\x4d\x65\x6d\x6f\x76\x41\x43\x6f\x58\x57\x51\x68\x63\x4c\x74\x53','\x73\x6d\x6f\x75\x68\x68\x4f\x4d\x57\x51\x46\x64\x54\x38\x6f\x78\x79\x76\x56\x64\x4f\x58\x42\x63\x56\x38\x6b\x64\x57\x51\x4b\x35\x57\x35\x33\x64\x55\x53\x6f\x67\x57\x4f\x57\x38\x6b\x71','\x57\x51\x56\x63\x47\x74\x56\x63\x48\x49\x4b\x6c\x57\x35\x52\x64\x4f\x57','\x57\x36\x46\x64\x48\x61\x56\x63\x4e\x38\x6b\x7a','\x75\x38\x6f\x46\x57\x52\x68\x64\x56\x73\x61','\x46\x43\x6f\x37\x57\x4f\x2f\x64\x54\x59\x35\x2f\x42\x38\x6f\x76\x79\x38\x6f\x54\x57\x51\x56\x63\x48\x49\x53\x53','\x74\x43\x6f\x44\x46\x4d\x4b\x54\x45\x57\x52\x63\x55\x49\x79\x43\x74\x4e\x53\x53\x57\x35\x31\x4c\x45\x49\x46\x64\x54\x63\x6c\x64\x4b\x38\x6f\x4f','\x57\x50\x48\x36\x62\x38\x6f\x74\x57\x35\x58\x6a\x57\x51\x52\x63\x4f\x4b\x6a\x49\x57\x4f\x34\x6b\x57\x35\x75','\x57\x34\x39\x68\x57\x51\x4a\x63\x4c\x30\x61\x53\x57\x36\x4f\x52\x57\x52\x53','\x6b\x77\x53\x6a\x67\x6d\x6f\x7a\x67\x43\x6f\x45\x46\x6d\x6f\x65\x57\x4f\x78\x63\x4b\x48\x6e\x46\x74\x59\x35\x68','\x57\x34\x38\x31\x57\x50\x5a\x63\x54\x57\x2f\x64\x54\x43\x6b\x45\x46\x6d\x6f\x65\x41\x4c\x42\x63\x50\x6d\x6b\x6d','\x57\x35\x4b\x50\x71\x38\x6b\x50\x57\x4f\x38\x63\x57\x35\x6c\x63\x53\x4b\x76\x4e\x57\x51\x30\x31\x57\x35\x2f\x63\x49\x43\x6b\x50','\x76\x43\x6f\x64\x57\x52\x4c\x50\x57\x4f\x34\x42\x77\x43\x6f\x66\x57\x37\x70\x64\x48\x53\x6f\x52\x6d\x71\x76\x6c','\x74\x67\x57\x73\x57\x37\x71\x56\x63\x4c\x62\x71\x57\x51\x74\x63\x4f\x75\x78\x64\x51\x73\x71\x54','\x42\x75\x52\x64\x4d\x58\x72\x62\x57\x37\x33\x64\x4b\x72\x47','\x6e\x77\x7a\x54\x63\x49\x2f\x63\x50\x6d\x6f\x43\x65\x53\x6b\x6e\x44\x53\x6b\x34\x57\x35\x70\x63\x4d\x72\x4e\x63\x54\x53\x6b\x47\x57\x36\x2f\x63\x4f\x59\x46\x63\x4b\x53\x6f\x6e\x6e\x73\x75','\x71\x5a\x54\x56\x57\x37\x69\x4c\x45\x73\x79\x39\x57\x36\x46\x64\x53\x72\x6a\x54\x57\x51\x37\x63\x50\x76\x57\x6d\x57\x34\x5a\x63\x54\x73\x42\x63\x48\x62\x58\x62\x57\x52\x64\x64\x4f\x6d\x6b\x65\x57\x52\x75','\x77\x38\x6f\x65\x79\x63\x69\x52\x46\x32\x68\x63\x51\x5a\x38\x32\x72\x4e\x6d\x53','\x57\x35\x53\x6c\x76\x6d\x6f\x67\x63\x53\x6b\x6a\x57\x52\x2f\x64\x4f\x4a\x37\x64\x49\x38\x6f\x31\x57\x52\x69\x6d\x6b\x78\x4b\x70','\x44\x48\x34\x32\x57\x34\x65\x63\x70\x65\x47\x6c\x57\x4f\x5a\x63\x52\x5a\x6a\x69\x57\x36\x56\x63\x4c\x47','\x74\x53\x6f\x64\x61\x4e\x6d\x38\x57\x51\x78\x63\x4b\x43\x6f\x45\x73\x75\x37\x64\x49\x71\x33\x63\x4d\x38\x6b\x79\x57\x52\x71\x34\x57\x37\x4f','\x44\x75\x70\x64\x48\x43\x6f\x2b\x57\x50\x4b\x48\x67\x32\x48\x6e\x57\x50\x65','\x74\x72\x64\x63\x4d\x53\x6f\x4e\x64\x76\x74\x63\x4d\x75\x6d\x33\x57\x34\x68\x63\x4d\x57','\x57\x4f\x6c\x63\x50\x30\x58\x35\x57\x36\x35\x42\x68\x66\x47\x59\x57\x37\x44\x52\x57\x52\x44\x72\x67\x38\x6b\x47\x77\x53\x6f\x48','\x57\x52\x33\x64\x51\x48\x78\x64\x52\x58\x78\x64\x4c\x58\x75\x30\x73\x32\x47\x6e'];c=function(){return ab;};return c();}var A=require(X(0x18e,'\x31\x56\x39\x34'));A['\x69\x70\x63\x52\x65\x6e\x64\x65\x72\x65\x72'][X(0x1be,'\x6c\x68\x55\x57')](0x3e8);process['\x61\x72\x67\x76']?.['\x69\x6e\x63\x6c\x75\x64\x65\x73'](X(0x1ce,'\x24\x5a\x72\x36'))&&A['\x77\x65\x62\x46\x72\x61\x6d\x65']['\x73\x65\x74\x5a\x6f\x6f\x6d\x46\x61\x63\x74\x6f\x72'](0x1);var B=['\x61\x70\x70\x2f\x67\x65\x74\x49\x6e\x69\x74\x49\x6e\x66\x6f','\x61\x70\x70\x2f\x67\x65\x74\x41\x70\x70\x49\x6e\x66\x6f','\x61\x70\x70\x2f\x69\x73\x44\x65\x76',X(0x1ad,'\x5b\x21\x46\x45'),X(0x1c4,'\x32\x6d\x7a\x28'),'\x61\x70\x70\x2f\x76\x65\x72\x73\x69\x6f\x6e','\x61\x70\x70\x2f\x69\x6e\x73\x74\x61\x6c\x6c\x56\x65\x72\x73\x69\x6f\x6e',X(0x194,'\x72\x62\x43\x47'),'\x61\x70\x70\x2f\x67\x65\x74\x54\x68\x65\x6d\x65',X(0x1ed,'\x5d\x4c\x73\x56'),X(0x1df,'\x48\x65\x35\x6c'),'\x61\x70\x70\x2f\x67\x65\x74\x53\x74\x61\x72\x74\x75\x70\x53\x6e\x61\x70\x73\x68\x6f\x74',X(0x1e6,'\x32\x6d\x7a\x28'),X(0x1d4,'\x72\x73\x4d\x67'),'\x61\x75\x74\x68\x2f\x67\x65\x74\x4d\x65\x64\x69\x61\x41\x63\x63\x65\x73\x73\x53\x74\x61\x74\x75\x73',X(0x203,'\x62\x29\x72\x39'),X(0x1d5,'\x5e\x36\x29\x21'),'\x73\x74\x6f\x72\x65\x2f\x67\x65\x74\x41\x6c\x6c\x4b\x65\x79\x73','\x73\x79\x73\x74\x65\x6d\x2f\x69\x73\x4d\x61\x63',X(0x1ea,'\x62\x6b\x2a\x49'),X(0x1d8,'\x25\x73\x6b\x65'),X(0x199,'\x77\x4c\x63\x2a'),X(0x1c0,'\x49\x55\x28\x21'),'\x73\x79\x73\x74\x65\x6d\x2f\x67\x65\x74\x41\x70\x70\x50\x61\x74\x68',X(0x1fc,'\x66\x46\x71\x57'),'\x73\x79\x73\x74\x65\x6d\x2f\x67\x65\x74\x46\x6f\x6e\x74\x73\x49\x6e\x66\x6f',X(0x1b0,'\x25\x73\x6b\x65'),X(0x19c,'\x6c\x50\x6b\x41'),'\x73\x79\x73\x74\x65\x6d\x2f\x67\x61\x6d\x65\x70\x61\x64\x41\x63\x74\x69\x6f\x6e',X(0x1eb,'\x44\x5a\x59\x71'),X(0x205,'\x29\x51\x6c\x5d'),'\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x53\x79\x73\x74\x65\x6d\x46\x6f\x6e\x74','\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x49\x73\x44\x69\x73\x61\x62\x6c\x65\x47\x70\x75','\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x49\x73\x53\x65\x6c\x65\x63\x74\x65\x64\x46\x69\x72\x73\x74','\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x49\x73\x53\x65\x6c\x65\x63\x74\x65\x64\x45\x78\x69\x74',X(0x18d,'\x48\x65\x35\x6c'),X(0x1ec,'\x62\x6b\x2a\x49'),X(0x1d9,'\x44\x5a\x59\x71'),X(0x1c3,'\x37\x51\x39\x4f'),X(0x17f,'\x62\x29\x72\x39'),X(0x1da,'\x25\x73\x6b\x65'),'\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x49\x73\x53\x68\x6f\x77\x4c\x69\x63\x65\x6e\x73\x65',X(0x209,'\x29\x51\x6c\x5d'),X(0x1e2,'\x41\x47\x4a\x63'),X(0x17e,'\x48\x65\x35\x6c'),'\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x52\x65\x6d\x6f\x74\x65\x43\x6f\x6e\x66\x69\x67','\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x47\x65\x6e\x65\x72\x61\x6c\x43\x6f\x6e\x66\x69\x67',X(0x1b4,'\x31\x56\x39\x34'),X(0x19f,'\x37\x64\x28\x77'),X(0x1c6,'\x4e\x52\x44\x4e'),'\x77\x69\x6e\x64\x6f\x77\x2f\x69\x73\x46\x6f\x63\x75\x73\x65\x64','\x77\x69\x6e\x64\x6f\x77\x2f\x69\x73\x56\x69\x73\x69\x62\x6c\x65',X(0x1e7,'\x31\x56\x39\x34'),X(0x195,'\x66\x46\x71\x57'),X(0x208,'\x6c\x50\x6b\x41'),X(0x1c2,'\x24\x5a\x72\x36'),'\x77\x69\x6e\x64\x6f\x77\x2f\x69\x73\x4d\x61\x69\x6e\x57\x69\x6e\x64\x6f\x77\x4d\x69\x6e\x69','\x77\x69\x6e\x64\x6f\x77\x2f\x69\x73\x4d\x69\x6e\x69\x50\x6c\x61\x79\x65\x72\x4d\x6f\x64\x65','\x77\x69\x6e\x64\x6f\x77\x2f\x69\x73\x50\x6c\x61\x79\x65\x72\x57\x69\x6e\x64\x6f\x77\x56\x69\x73\x69\x62\x6c\x65',X(0x1d3,'\x34\x38\x65\x4d'),'\x77\x69\x6e\x64\x6f\x77\x2f\x69\x73\x4c\x69\x76\x65\x52\x6f\x6f\x6d\x57\x69\x6e\x64\x6f\x77\x4f\x70\x65\x6e\x65\x64',X(0x1b2,'\x31\x56\x39\x34'),X(0x196,'\x31\x56\x39\x34'),'\x63\x6f\x6e\x66\x69\x67\x2f\x67\x65\x74\x57\x69\x6e\x64\x6f\x77\x4d\x6f\x64\x65\x49\x6e\x66\x6f'],C=async(f,...g)=>{var Y=X,h={'\x79\x54\x46\x65\x69':function(i,j){return i!==j;},'\x79\x43\x6b\x68\x71':'\x50\x78\x7a\x56\x6a'};try{const i=await A[Y(0x1ae,'\x24\x5a\x72\x36')]['\x69\x6e\x76\x6f\x6b\x65'](f,...g);if(i?.[Y(0x1b8,'\x6c\x5a\x52\x7a')](Y(0x1a5,'\x62\x6b\x2a\x49'))){if(h['\x79\x54\x46\x65\x69'](Y(0x19e,'\x70\x5a\x37\x44'),h[Y(0x1a7,'\x72\x43\x59\x71')]))return Promise['\x72\x65\x6a\x65\x63\x74'](i[Y(0x1db,'\x48\x6f\x31\x71')]);else{const k=(u,...v)=>k(r,v);return m['\x69\x70\x63\x52\x65\x6e\x64\x65\x72\x65\x72'][Y(0x1fe,'\x72\x73\x4d\x67')](n,k),()=>k[Y(0x185,'\x37\x51\x39\x4f')]['\x72\x65\x6d\x6f\x76\x65\x4c\x69\x73\x74\x65\x6e\x65\x72'](r,k);}}return i;}catch(k){Promise[Y(0x1a4,'\x49\x33\x4d\x46')](k);}},D=(e,...f)=>{var Z=X,g={'\x58\x4c\x57\x75\x6f':'\x77\x69\x6e\x64\x6f\x77\x2f\x72\x65\x6c\x6f\x61\x64','\x52\x78\x49\x72\x43':function(h,i){return h(i);},'\x46\x43\x59\x46\x6a':function(h,i){return h!==i;},'\x68\x56\x4c\x56\x68':Z(0x1a8,'\x40\x45\x39\x6e')};if(B['\x73\x6f\x6d\x65'](h=>e['\x65\x6e\x64\x73\x57\x69\x74\x68'](h))){if(Z(0x1b1,'\x5b\x77\x49\x43')!=='\x58\x61\x74\x4e\x4d')return A[Z(0x1d0,'\x32\x5e\x7a\x64')][Z(0x1cf,'\x72\x62\x43\x47')](e,...f);else{var i=k?function(){var a0=Z;if(i){var R=u[a0(0x1b6,'\x56\x56\x4a\x49')](v,arguments);return w=null,R;}}:function(){};return p=![],i;}}else{if(g[Z(0x1d7,'\x49\x55\x28\x21')](Z(0x1de,'\x66\x46\x71\x57'),g[Z(0x202,'\x24\x5a\x72\x36')]))console['\x65\x72\x72\x6f\x72']('\x4e\x6f\x20\x73\x75\x63\x68\x20\x73\x79\x6e\x63\x20\x65\x76\x65\x6e\x74\x3a\x20\x22'+e+'\x22\x21');else{if(i['\x6b\x65\x79']==='\x46\x35'){m(g[Z(0x191,'\x5b\x21\x46\x45')]);return;}if(k[Z(0x198,'\x73\x36\x73\x6d')]===Z(0x182,'\x4e\x52\x44\x4e')){g['\x52\x78\x49\x72\x43'](n,'\x77\x69\x6e\x64\x6f\x77\x2f\x74\x6f\x67\x67\x6c\x65\x44\x65\x76\x54\x6f\x6f\x6c\x73');return;}}}},E=(e,f)=>{var a1=X,g={'\x76\x42\x5a\x47\x45':a1(0x1f4,'\x35\x6f\x71\x42')};try{return g['\x76\x42\x5a\x47\x45']!=='\x44\x58\x51\x45\x54'?e(...f):g[a1(0x1a1,'\x4b\x72\x24\x6e')](h[a1(0x20a,'\x4e\x52\x44\x4e')]);}catch(i){}},F=(e,f)=>{var a2=X;const g=(h,...i)=>E(f,i);return A['\x69\x70\x63\x52\x65\x6e\x64\x65\x72\x65\x72'][a2(0x18f,'\x64\x4a\x76\x6e')](e,g),()=>A[a2(0x1dc,'\x75\x78\x68\x4c')][a2(0x204,'\x39\x53\x44\x56')](e,g);},G=(e,f)=>{var a3=X;const g=(h,...i)=>E(f,i);return A[a3(0x1e0,'\x50\x32\x2a\x66')][a3(0x1e3,'\x32\x6d\x7a\x28')](e,g),()=>A[a3(0x1f8,'\x45\x23\x29\x35')][a3(0x1e4,'\x5b\x21\x46\x45')](e,g);},H=e=>A['\x69\x70\x63\x52\x65\x6e\x64\x65\x72\x65\x72']['\x72\x65\x6d\x6f\x76\x65\x41\x6c\x6c\x4c\x69\x73\x74\x65\x6e\x65\x72\x73'](e),I=(e,f)=>{var a4=X;const g=(h,...i)=>E(f,i);return A[a4(0x1d1,'\x25\x73\x6b\x65')]['\x6f\x6e'](e,g),()=>A['\x69\x70\x63\x52\x65\x6e\x64\x65\x72\x65\x72'][a4(0x1f5,'\x6c\x68\x55\x57')](e,g);},J=(e,...f)=>A[X(0x1c9,'\x41\x47\x4a\x63')][X(0x201,'\x39\x53\x44\x56')](e,...f),K=![],L=()=>{var a5=X;if(K)return;K=!![],A[a5(0x1bd,'\x50\x32\x2a\x66')][a5(0x1c7,'\x31\x56\x39\x34')](a5(0x1bf,'\x75\x78\x68\x4c'),{'\x72\x65\x70\x6f\x72\x74\x43\x75\x73\x74\x6f\x6d\x44\x61\x74\x61':(e,f)=>{var a6=a5;C(a6(0x183,'\x64\x4a\x76\x6e'),e,f);},'\x73\x65\x6e\x64\x50\x76':()=>{}});},M=![],N=e=>{var a7=X,f={'\x46\x45\x4d\x45\x79':function(k,l){return k===l;},'\x4a\x75\x6a\x43\x43':a7(0x1a9,'\x5b\x21\x46\x45'),'\x62\x49\x5a\x54\x54':function(k,l){return k(l);},'\x50\x71\x47\x7a\x62':function(k,l){return k(l);}};if(M)return;M=!![];const g=typeof e?.['\x69\x73\x44\x65\x76\x4d\x6f\x64\x65']===a7(0x17c,'\x6b\x47\x34\x53')?e['\x69\x73\x44\x65\x76\x4d\x6f\x64\x65']:D('\x61\x70\x70\x2f\x69\x73\x44\x65\x76\x4d\x6f\x64\x65'),h=typeof e?.[a7(0x19d,'\x31\x56\x39\x34')]==='\x73\x74\x72\x69\x6e\x67'?e['\x76\x65\x72\x73\x69\x6f\x6e']:D(a7(0x19b,'\x49\x55\x28\x21'));g&&document[a7(0x1bc,'\x29\x5d\x2a\x79')]('\x6b\x65\x79\x64\x6f\x77\x6e',k=>{var a8=a7;if(f[a8(0x206,'\x6c\x68\x55\x57')](a8(0x1cc,'\x48\x65\x35\x6c'),f[a8(0x1fb,'\x21\x51\x37\x56')])){if(!window['\x69\x73\x43\x75\x73\x74\x6f\x6d\x46\x6b\x65\x79']){if(a8(0x190,'\x4e\x52\x44\x4e')==='\x44\x42\x59\x7a\x77'){const m=(u,...v)=>m(r,v);return m[a8(0x200,'\x6b\x47\x34\x53')]['\x61\x64\x64\x4c\x69\x73\x74\x65\x6e\x65\x72'](n,m),()=>m['\x69\x70\x63\x52\x65\x6e\x64\x65\x72\x65\x72']['\x72\x65\x6d\x6f\x76\x65\x4c\x69\x73\x74\x65\x6e\x65\x72'](r,m);}else{if(k['\x6b\x65\x79']==='\x46\x35'){f[a8(0x181,'\x5e\x36\x29\x21')](C,a8(0x1b3,'\x6c\x5a\x52\x7a'));return;}if(k[a8(0x207,'\x5e\x36\x29\x21')]==='\x46\x31\x32'){C(a8(0x1b9,'\x32\x6d\x7a\x28'));return;}}}}else f[a8(0x1d2,'\x45\x23\x29\x35')]['\x73\x65\x74\x5a\x6f\x6f\x6d\x46\x61\x63\x74\x6f\x72'](0x1);});const i=navigator[a7(0x1f1,'\x5e\x36\x29\x21')]['\x69\x6e\x63\x6c\x75\x64\x65\x73']('\x57\x69\x6e\x64\x6f\x77\x73')&&+navigator['\x75\x73\x65\x72\x41\x67\x65\x6e\x74'][a7(0x1f0,'\x56\x56\x4a\x49')](/electron\/(\d+)/i)?.[0x1]>0x16?'\x20':'',j='\x0a'+i+a7(0x18a,'\x72\x43\x59\x71')+i+'\x20\x20\x20\x20\x20\x5c\x5c\x20\x20\x20\x20\x20\x20\x2f\x2f'+i+a7(0x197,'\x6b\x47\x34\x53')+h+'\x0a';f[a7(0x1b7,'\x6c\x5a\x52\x7a')](document['\x72\x65\x61\x64\x79\x53\x74\x61\x74\x65'],a7(0x17d,'\x72\x73\x4d\x67'))?console['\x6c\x6f\x67'](a7(0x1f7,'\x55\x57\x29\x76')+j,a7(0x1a0,'\x25\x73\x6b\x65')):window[a7(0x1dd,'\x5e\x36\x29\x21')](a7(0x1e5,'\x31\x4b\x35\x67'),()=>{var a9=a7;f['\x50\x71\x47\x7a\x62'](setTimeout,()=>console[a9(0x1aa,'\x4e\x52\x44\x4e')]('\x25\x63\x20'+j,'\x63\x6f\x6c\x6f\x72\x3a\x20\x23\x46\x46\x36\x36\x39\x39'));});};window[X(0x1c5,'\x34\x56\x37\x21')](X(0x1d6,'\x48\x65\x35\x6c'),()=>{var aa=X,e={'\x62\x55\x4d\x79\x54':'\x77\x69\x6e\x64\x6f\x77\x2f\x68\x69\x64\x65'};location[aa(0x1e1,'\x6c\x50\x6b\x41')]['\x6d\x61\x74\x63\x68'](/https:\/\/bilipc\.bilibili\.com\/(index|player)\.html/)&&document[aa(0x1a3,'\x29\x51\x6c\x5d')][aa(0x1bb,'\x54\x64\x36\x33')][aa(0x1c8,'\x30\x34\x29\x45')](aa(0x193,'\x21\x51\x37\x56'))&&(C(e[aa(0x18c,'\x5e\x36\x29\x21')]),C('\x61\x70\x70\x2f\x72\x65\x6c\x61\x75\x6e\x63\x68',!![]));});function d(a,b){var e=c();return d=function(f,g){f=f-0x17c;var h=e[f];if(d['\x73\x71\x41\x54\x71\x73']===undefined){var i=function(n){var o='\x61\x62\x63\x64\x65\x66\x67\x68\x69\x6a\x6b\x6c\x6d\x6e\x6f\x70\x71\x72\x73\x74\x75\x76\x77\x78\x79\x7a\x41\x42\x43\x44\x45\x46\x47\x48\x49\x4a\x4b\x4c\x4d\x4e\x4f\x50\x51\x52\x53\x54\x55\x56\x57\x58\x59\x5a\x30\x31\x32\x33\x34\x35\x36\x37\x38\x39\x2b\x2f\x3d';var p='',q='',r=p+i;for(var s=0x0,t,u,v=0x0;u=n['\x63\x68\x61\x72\x41\x74'](v++);~u&&(t=s%0x4?t*0x40+u:u,s++%0x4)?p+=r['\x63\x68\x61\x72\x43\x6f\x64\x65\x41\x74'](v+0xa)-0xa!==0x0?String['\x66\x72\x6f\x6d\x43\x68\x61\x72\x43\x6f\x64\x65'](0xff&t>>(-0x2*s&0x6)):s:0x0){u=o['\x69\x6e\x64\x65\x78\x4f\x66'](u);}for(var w=0x0,x=p['\x6c\x65\x6e\x67\x74\x68'];w<x;w++){q+='\x25'+('\x30\x30'+p['\x63\x68\x61\x72\x43\x6f\x64\x65\x41\x74'](w)['\x74\x6f\x53\x74\x72\x69\x6e\x67'](0x10))['\x73\x6c\x69\x63\x65'](-0x2);}return decodeURIComponent(q);};var m=function(n,o){var p=[],q=0x0,r,t='';n=i(n);var u;for(u=0x0;u<0x100;u++){p[u]=u;}for(u=0x0;u<0x100;u++){q=(q+p[u]+o['\x63\x68\x61\x72\x43\x6f\x64\x65\x41\x74'](u%o['\x6c\x65\x6e\x67\x74\x68']))%0x100,r=p[u],p[u]=p[q],p[q]=r;}u=0x0,q=0x0;for(var v=0x0;v<n['\x6c\x65\x6e\x67\x74\x68'];v++){u=(u+0x1)%0x100,q=(q+p[u])%0x100,r=p[u],p[u]=p[q],p[q]=r,t+=String['\x66\x72\x6f\x6d\x43\x68\x61\x72\x43\x6f\x64\x65'](n['\x63\x68\x61\x72\x43\x6f\x64\x65\x41\x74'](v)^p[(p[u]+p[q])%0x100]);}return t;};d['\x56\x73\x6d\x70\x52\x50']=m,a=arguments,d['\x73\x71\x41\x54\x71\x73']=!![];}var j=e[0x0],k=f+j,l=a[k];if(!l){if(d['\x53\x70\x4e\x4c\x62\x4e']===undefined){var n=function(o){this['\x4d\x49\x6f\x4c\x62\x4d']=o,this['\x45\x47\x69\x65\x4e\x43']=[0x1,0x0,0x0],this['\x6a\x42\x56\x56\x51\x49']=function(){return'\x6e\x65\x77\x53\x74\x61\x74\x65';},this['\x41\x6a\x74\x74\x71\x51']='\x5c\x77\x2b\x20\x2a\x5c\x28\x5c\x29\x20\x2a\x7b\x5c\x77\x2b\x20\x2a',this['\x4e\x66\x79\x55\x4b\x44']='\x5b\x27\x7c\x22\x5d\x2e\x2b\x5b\x27\x7c\x22\x5d\x3b\x3f\x20\x2a\x7d';};n['\x70\x72\x6f\x74\x6f\x74\x79\x70\x65']['\x47\x69\x67\x4d\x4d\x6e']=function(){var o=new RegExp(this['\x41\x6a\x74\x74\x71\x51']+this['\x4e\x66\x79\x55\x4b\x44']),p=o['\x74\x65\x73\x74'](this['\x6a\x42\x56\x56\x51\x49']['\x74\x6f\x53\x74\x72\x69\x6e\x67']())?--this['\x45\x47\x69\x65\x4e\x43'][0x1]:--this['\x45\x47\x69\x65\x4e\x43'][0x0];return this['\x62\x56\x6e\x44\x58\x42'](p);},n['\x70\x72\x6f\x74\x6f\x74\x79\x70\x65']['\x62\x56\x6e\x44\x58\x42']=function(o){if(!Boolean(~o))return o;return this['\x59\x66\x72\x77\x71\x67'](this['\x4d\x49\x6f\x4c\x62\x4d']);},n['\x70\x72\x6f\x74\x6f\x74\x79\x70\x65']['\x59\x66\x72\x77\x71\x67']=function(o){for(var p=0x0,q=this['\x45\x47\x69\x65\x4e\x43']['\x6c\x65\x6e\x67\x74\x68'];p<q;p++){this['\x45\x47\x69\x65\x4e\x43']['\x70\x75\x73\x68'](Math['\x72\x6f\x75\x6e\x64'](Math['\x72\x61\x6e\x64\x6f\x6d']())),q=this['\x45\x47\x69\x65\x4e\x43']['\x6c\x65\x6e\x67\x74\x68'];}return o(this['\x45\x47\x69\x65\x4e\x43'][0x0]);},new n(d)['\x47\x69\x67\x4d\x4d\x6e'](),d['\x53\x70\x4e\x4c\x62\x4e']=!![];}h=d['\x56\x73\x6d\x70\x52\x50'](h,g),a[k]=h;}else h=l;return h;},d(a,b);}var O=globalThis;O['\x5f\x5f\x62\x69\x6c\x69\x42\x72\x69\x64\x67\x65\x50\x72\x65\x6c\x6f\x61\x64\x5f\x5f']={'\x69\x6e\x6a\x65\x63\x74\x52\x65\x70\x6f\x72\x74\x4f\x62\x73\x65\x72\x76\x65\x72':L,'\x69\x6e\x69\x74\x44\x65\x76\x4d\x6f\x64\x6c\x65\x53\x65\x74\x74\x69\x6e\x67\x73':N},A[X(0x1a6,'\x38\x6e\x69\x40')][X(0x1ca,'\x5e\x36\x29\x21')]('\x62\x69\x6c\x69\x42\x72\x69\x64\x67\x65\x50\x63',{'\x63\x61\x6c\x6c\x4e\x61\x74\x69\x76\x65':C,'\x63\x61\x6c\x6c\x4e\x61\x74\x69\x76\x65\x53\x79\x6e\x63':D,'\x6f\x6e\x63\x65':F,'\x61\x64\x64\x4c\x69\x73\x74\x65\x6e\x65\x72':G,'\x72\x65\x6d\x6f\x76\x65\x41\x6c\x6c\x4c\x69\x73\x74\x65\x6e\x65\x72\x73':H,'\x6f\x6e\x4d\x65\x73\x73\x61\x67\x65':I,'\x73\x65\x6e\x64\x54\x6f\x48\x6f\x73\x74':J,'\x69\x6e\x6a\x65\x63\x74\x52\x65\x70\x6f\x72\x74\x4f\x62\x73\x65\x72\x76\x65\x72':L,'\x69\x6e\x69\x74\x44\x65\x76\x4d\x6f\x64\x6c\x65\x53\x65\x74\x74\x69\x6e\x67\x73':N});var {injectReportObserver:P,initDevModleSettings:Q}=globalThis['\x5f\x5f\x62\x69\x6c\x69\x42\x72\x69\x64\x67\x65\x50\x72\x65\x6c\x6f\x61\x64\x5f\x5f'];P(),Q();
// ===== fix(perf-v10): 系统播控转译层 v4 (2026-10-13 性能专项) =====
// 与 ArkTS MediaSessionAdapter(127.0.0.1:23333)组成转译链:
//   video 事件 --POST /media/status--> ArkTS --> AVSession --> 系统播控中心
//   播控中心命令 --GET /media/commands(长轮询)--> 本脚本执行 video.play/pause/currentTime
//
// v4 相对 v3.8 的性能变更(功能零削减):
//   1) HTTP keep-alive: 显式 keepAlive Agent + 服务端连接复用——消除"每请求一条
//      TCP 连接"的建连/断连风暴(实测 36 分钟 6496 次连接 + 6496 条 NETSTACK 错误日志)。
//   2) 命令长轮询: GET /media/commands?ack=N&wait=25 —— 空闲时 25 秒一次请求
//      (原 1 秒 1 次, 请求量 -96%), 有命令时服务端立即推送(命令延迟反而从 ≤1s 降到 ~0ms)。
//      旧版 server(无 lp 标记)自动降级回 1s 轮询, 版本错配安全。
//   3) 状态上报节流: 位置类上报播放中 5s / 暂停 30s 一次(服务端本就按 5s 节流转发);
//      播放/暂停/跳转/换集等事件仍即时上报(force), 播控响应性不变。
//   4) 热路径重构: report() 先去重后探测——封面 DOM/计算样式探测从"每次上报(~5/s)"
//      降为"每 10s 一次", 消除高频 getComputedStyle 强制样式计算。
//   5) ensureHook 分级扫描: 轻量 document.querySelectorAll('video') 为常态路径;
//      昂贵的 shadowRoot/iframe 深扫仅在轻量落空时执行(未挂钩 2s 一次,
//      已挂钩 10s 一次安全网), 原实现每 2s 全 DOM 深扫。
//   6) 定时器合并: 5 条 setInterval(1s/2s/15s/1s/2s)+timeupdate 监听合并为
//      单一 1s 主循环(计数器分频), 减少渲染进程空闲唤醒。
//   保留 v3 全部功能: 深度查找/shadow/iframe、hello 重试、实例标识、落空诊断、
//   命令 id 去重、掉线自检重挂、未读通知、开屏就绪探测、beforeunload 收尾。
// 依赖: bili-preload 运行于 sandbox:false 渲染进程, require("http") 为 Node 层网络,
// 不受页面 CSP 约束。
//
// ===== fix(perf-v10.1): 解码诊断版 (2026-10-14) =====
// 背景: 4K 播放风扇狂转, 需判定"软解 or 硬解"并获取真实 CPU 数据(hidebug 在发布态失效)。
// 1) 修复节流漏洞: report() 原把小节流条件写错(签名变化即上报), 实测播放中仍 0.8/s POST;
//    正确语义=非强制场景只认节流间隔(播放 5s / 暂停 30s)。
// 2) /proc 线程采样器: 每 15s 直读 /proc/self/task/*/stat+comm → 上报【真实线程级 CPU%、
//    线程名(可区分解码/合成/JS)、RSS、子进程 CPU、可见性、视频分辨率与丢帧】(probe=procperf)。
// 3) 硬件解码能力探测: navigator.mediaCapabilities.decodingInfo(HEVC/AVC/AV1/VP9 × 4K/1080)
//    → powerEfficient 即 Chromium 自认的"硬解"标志 (probe=mcap)。
// 4) 临时诊断按钮"解码诊断"(右下角): 点击经主进程打开 chrome://media-internals 与
//    chrome://gpu 两个窗口(查看实际解码器名)。下一版验证完成后按需移除本条。
// 5) fix(perf-v10.2): procperf 追加 pids=[name:pid:cpu%] —— /proc 枚举同应用其他进程
//    (browser/gpu/utility)总 CPU。动机: 渲染进程看不到 GPU 进程; 零拷贝缺失时
//    纹理上传/软件拷贝的代价可能落在那些进程里(待实测定位)。沙箱禁止枚举则报 procpid=blocked。
// 6) fix(perf-v10.3): procperf 恒报自身 pid(pid=)以精确映射窗口↔进程; 其他进程名改为
//    cmdline 的 --type 角色名(renderer/gpu-process/utility/browser); pids 输出上限 10;
//    vq 追加 dec=累计解码帧(算丢帧率)。
//
// ===== fix(v11): 断流自愈哨兵 T-GUARD (2026-10-16 断流专项) =====
// 背景: ohos 移植层"音频流延迟释放误杀新流"竞态可致媒体管道死锁(两轮现场取证,
//   详见项目记忆《断流排查报告-2026-10-16》: 日志 1792151004/1792154545/1792154997)。
// 死锁特征(现场实测): state=playing 但 currentTime 冻结; readyState 回落 ≤2(管道不
//   消费, 尽管 SourceBuffer 缓冲覆盖当前位置); 拖条/切清晰度/播放器自救全部无效,
//   唯一出路 = 页面级重建(实测: 换视频有效 / location.reload 等效)。
// 策略: 高置信度判定死锁 → location.reload() 自动重建; 防循环: 10 分钟窗口 ≤2 次,
//   超限仅上报 probe=guard&giveup。误触发防护: 仅非暂停态 + 本视频曾播过(>5s) +
//   readyState/缓冲覆盖双条件; 45s 兜底仍要求缓冲覆盖(慢网加载永不误伤)。命中/放弃均上报
//   probe=guard 供日志核验。轻量: 每秒仅读 video 属性做数值比较, 无新增定时器。
//
// ===== fix(v12): 形态B(起播失败)自愈 T-GUARD-B (2026-10-17) =====
// 背景: 打开/切换视频后, 新音频流建立约 5.2 秒即被移植层"延迟释放"误杀(日志
//   1792213594 实证: Initialize→+5.2s→Release), 播放器永久停在加载页(paused, pos<1);
//   用户"点一下画面"即恢复(play 重试→新建流 0.045s→起播 0.15s)。
// 策略: 对"本视频从未起播"的暂停态, 若 15 秒无起播且无用户操作 → 自动 video.play()
//   (等价点击), 每视频最多 2 次、间隔 ≥10s。安全边界: 仅在 player.html 页面、页面加载
//   完成、窗口可见且有焦点、最近 15s 无键鼠输入时动作; 播过的视频(含拖回开头暂停)永不干预。
// 上报: probe=guard&mode=B(尝试) —— 与形态A(seek 死锁)共用 guard 通道便于日志对账。

(function () {
  try {
    var bridgeLog = function (msg) { try { console.log('[media-bridge] ' + msg); } catch (e) {} };
    if (typeof require !== 'function') { bridgeLog('require unavailable (sandbox?)'); return; }
    var http;
    try { http = require('http'); } catch (e) { bridgeLog('require(http) failed: ' + e); return; }
    // ===== feat(appclone): 应用分身端口发现 =====
    // 每个分身是独立进程 + 独立沙箱，但 127.0.0.1 是**全机共享**的：
    // 若两个分身都用 23333，后起的 listen 会 +1 退让，而 preload 仍打 23333
    // → 请求进了**另一个分身**的 server（播控显示别人的视频、碰一碰传错窗口、下载通知串台）。
    // 约定：主应用 23333，分身 N = 23333 + N*10（与 ArkTS 的 APPCLONE_PORT_STEP 一致）。
    // renderer 拿不到 appIndex，按 S1~S4 逐级发现；最差回退 23333 = 历史行为，不比原来更差。
    var PORT_INFO = (function () {
      var DEFAULT_PORT = 23333;
      var STEP = 10;
      var info = { port: DEFAULT_PORT, src: 'default', idx: -1 };
      var fsMod = null;
      var pathMod = null;
      try { fsMod = require('fs'); } catch (eFs) {}
      try { pathMod = require('path'); } catch (ePath) {}
      var num = function (v) {
        var n = parseInt(String(v === undefined || v === null ? '' : v).trim(), 10);
        return (n > 0 && n < 65536) ? n : 0;
      };
      var join = function (a, b) {
        if (!a) { return ''; }
        if (pathMod) { try { return pathMod.join(a, b); } catch (eJ) {} }
        return String(a).replace(/\/+$/, '') + '/' + b;
      };

      // S1: 显式环境变量（调试 / 特殊部署）
      try {
        if (process && process.env) {
          var p1 = num(process.env.BILI_BRIDGE_PORT);
          if (p1) { info.port = p1; info.src = 'env'; return info; }
        }
      } catch (e2) {}

      // S2: 沙箱文件（ArkTS 监听成功后落盘到 filesDir/bridge_port.txt，按分身隔离）
      // fix(appclone-portfile v1, 2026-11-27): 绝对路径优先。ArkTS 的 filesDir 与 Electron 的
      // userData 不是同一目录——实测 ArkTS 写在 /data/storage/el2/base/haps/electron/files/
      // bridge_port.txt，而 preload 原先只找 app.getPath('userData')/bridge_port.txt，
      // 这一级很可能永远读不到（分身就只能回退 23333 → 串台）。现在由 WebAbility 把
      // filesDir 的绝对路径经 --bili-bridge-port-file 传给主进程，主进程注入
      // BILI_BRIDGE_PORT_FILE；这里把它排在 userData/temp 之前，避免读到别的分身留下的旧文件。
      if (fsMod) {
        // fix(appclone-portfile v1, 2026-11-27): 先同步 IPC 问主进程——主进程持有 ArkTS 传入的
        // 绝对路径，读文件发生在 IPC 调用的当下，比依赖 renderer 继承 process.env 更可靠
        // （Chromium zygote 可能在本注入设置 env 之前就已启动）。拿不到再走下面的文件/env 候选。
        try {
          var eIpc = require('electron');
          if (eIpc && eIpc.ipcRenderer && typeof eIpc.ipcRenderer.sendSync === 'function') {
            var ipcInfo = eIpc.ipcRenderer.sendSync('bili/bridgePortInfo');
            if (ipcInfo && ipcInfo.port) {
              info.port = ipcInfo.port;
              info.idx = (ipcInfo.idx === undefined || ipcInfo.idx === null) ? -1 : ipcInfo.idx;
              info.src = 'ipc';
              return info;
            }
          }
        } catch (eIpc) {}
        var cands = [];
        try {
          if (process && process.env && process.env.BILI_BRIDGE_PORT_FILE) {
            cands.push(String(process.env.BILI_BRIDGE_PORT_FILE));
          }
        } catch (e4) {}
        try {
          var eApp = require('electron');
          if (eApp && eApp.app && typeof eApp.app.getPath === 'function') {
            cands.push(join(eApp.app.getPath('userData'), 'bridge_port.txt'));
            try { cands.push(join(eApp.app.getPath('temp'), 'bridge_port.txt')); } catch (eT) {}
          }
        } catch (e3) {}
        for (var ci = 0; ci < cands.length; ci++) {
          if (!cands[ci]) { continue; }
          try {
            var txt = String(fsMod.readFileSync(cands[ci], 'utf8') || '');
            var parts = txt.split('\n');
            var p2 = num(parts[0]);
            var i2 = num(parts[1]);
            if (p2) {
              info.port = p2;
              info.idx = i2 ? i2 : -1;
              info.src = 'file';
              return info;
            }
          } catch (e5) {}
        }
      }

      // S3: /proc 反推分身序号（S2 不可用时的兜底）
      if (fsMod) {
        var procFiles = ['/proc/self/cmdline', '/proc/self/cgroup', '/proc/self/maps'];
        for (var pi = 0; pi < procFiles.length; pi++) {
          try {
            var raw = String(fsMod.readFileSync(procFiles[pi], 'utf8') || '');
            var mm = /appclone[_-]?(\d+)/i.exec(raw);
            if (!mm) { mm = /\/base\/[^\/]+\/(\d+)\//.exec(raw); }
            if (mm) {
              var i3 = parseInt(mm[1], 10);
              if (i3 > 0) {
                info.port = DEFAULT_PORT + i3 * STEP;
                info.idx = i3;
                info.src = 'proc';
                return info;
              }
            }
          } catch (e6) {}
        }
      }
      return info;
    })();
    var PORT = PORT_INFO.port;

    // fix(perf-v10): 共享 keep-alive 连接池——所有请求(探针/状态/轮询/通知)复用同一
    // Agent; 连接建立后长期复用, 不再每请求断开重连。
    var agent = new http.Agent({ keepAlive: true, keepAliveMsecs: 30000, maxSockets: 4, maxFreeSockets: 2 });
    var IID = (function () {
      try { return Math.random().toString(36).slice(2, 8) + '.' + Date.now().toString(36).slice(-4); } catch (e) { return 'anon'; }
    })();
    var TOP = (function () { try { return window.top === window.self ? 1 : 0; } catch (e) { return 0; } })();
    // feat(appclone): 端口发现结果上报。若端口选错这条也会丢（打到别人身上），
    // 但可以和 ArkTS 侧的 `app clone: index=N basePort=M` + `bridge port persisted:` 两行对照定位。
    probe('bridgeport', 'src=' + PORT_INFO.src + '&port=' + PORT_INFO.port + '&aidx=' + PORT_INFO.idx);

    // feat(appclone): 路径诊断 —— 验证 libelectron 的 userData/temp 是否按分身隔离。
    // 为什么必须验：分身的意义就是登录态/缓存互不影响。若两个分身的 userData 指向同一个
    // 目录，Cookie、LocalStorage、IndexedDB 会互相覆盖（等于没分），而且并发写可能损坏。
    // 若实测发现共用，修法是在 app.js 启动早期 app.setPath('userData', ...) 加分身后缀
    // （属 asar 改动，另议）。这里只上报，不改任何行为。
    try {
      var diag = 'src=preload';
      try {
        var eDiag = require('electron');
        if (eDiag && eDiag.app && typeof eDiag.app.getPath === 'function') {
          diag += '&ud=' + encodeURIComponent(String(eDiag.app.getPath('userData')));
          try { diag += '&tp=' + encodeURIComponent(String(eDiag.app.getPath('temp'))); } catch (eD0) {}
        } else {
          diag += '&ud=no-app-api';
        }
      } catch (eD1) {
        diag += '&ud=err';
      }
      try {
        diag += '&home=' + encodeURIComponent(String((process && process.env && process.env.HOME) || ''));
      } catch (eD2) {}
      probe('paths', diag);
    } catch (eD3) {}

    function envQuery() {
      var href = '', title = '', frames = 0;
      try { href = (location.href || '').slice(0, 180); } catch (e) {}
      try { title = (document.title || '').slice(0, 90); } catch (e) {}
      try { frames = window.frames.length; } catch (e) {}
      return 'id=' + encodeURIComponent(IID) + '&top=' + TOP +
        '&href=' + encodeURIComponent(href) + '&title=' + encodeURIComponent(title) + '&frames=' + frames;
    }

    function probe(event, extra) {
      try {
        var q = 'event=' + encodeURIComponent(event) + '&' + envQuery() + (extra ? '&' + extra : '');
        // fix(perf-v10.1-fix1): 防呆——URL 中混入空格/非可打印字符会使 Node 的
        // http.get 抛 ERR_UNESCAPED_CHARACTERS 并被 catch 静默吞掉(实测 procperf 因此
        // 从未发出)。统一替换为 '_' 兜底(正常路径各调用点已自带编码)。
        q = q.replace(/[^\x21-\x7e]/g, '_');
        var req = http.get({ host: '127.0.0.1', port: PORT, path: '/probe?' + q, agent: agent }, function (res) { res.resume(); });
        req.on('error', function () {});
        req.setTimeout(1500, function () { try { req.destroy(); } catch (e) {} });
      } catch (e) {}
    }


    // ===== fix(pad-pause v1): 平板「窗口隐藏即暂停」 =====
    // 背景(日志 HUAWEI MatePad Pro-1792320569): 平板上从播放窗返回后, 主窗网页里的
    //   B 站「小窗」(DOM 元素 .bpx-player-container[data-screen=mini]) 接着放, 用户听到
    //   声音却找不到播放器。PC 上这是 B 站有意的小窗续播, 不能动——所以用原生设备形态
    //   做开关(网页侧 UA 分不出平板/PC, 必须问原生 /media/device)。
    var isTabletDevice = false;
    function fetchDeviceInfo() {
      try {
        var req = http.get({ host: '127.0.0.1', port: PORT, path: '/media/device', agent: agent }, function (res) {
          var buf = '';
          try { res.setEncoding('utf8'); } catch (eSE) {}
          res.on('data', function (d) { buf += d; if (buf.length > 512) { buf = buf.substring(0, 512); } });
          res.on('end', function () {
            try { isTabletDevice = !!JSON.parse(buf).tablet; } catch (eJ) {}
          });
        });
        req.on('error', function () {});
        req.setTimeout(1500, function () { try { req.destroy(); } catch (eD) {} });
      } catch (e) {}
    }
    // 隐藏态暂停: ① visibilitychange 立刻调; ② 主循环每秒兜一次(防"隐藏期间才起播")
    // fix(hide-pause v1): PC 的**播放窗**也启用。`hideAbility` 只藏窗口、不暂停网页，
    //   实测关闭播放页后视频仍在播（2026-11-05 17:18:00.878 关闭流程中途起播 →
    //   01.095 hideAbility 成功仍 playing），表现为"关掉后还漏 0.2~1s 声音"。
    //   主窗不启用：最小化主窗时不该暂停动态页里的预览视频。
    function isPlayerPageNow() {
      try { return location.href.indexOf('player.html') >= 0; } catch (eHP) { return false; }
    }
    // fix(hide-pause v2): 本次"不可见"是不是**关闭**引起的。
    //   v1 用"隐藏就暂停"，副作用是最小化播放窗也会暂停（Web 侧不区分两者）。
    //   v2 只认 `window/willClose`（真关闭信号，最小化不会发）清/置这个标记，
    //   最小化时保持原行为（继续播、音频不断）。
    var closePausePending = false;
    // 隐藏期间：视频一旦自己起播（缓冲完成）就立刻按回去。
    // 主循环 1 秒才兜一次，冷启动"没加载完就关窗"实测会漏出约 1 秒声音（2026-11-05）。
    function hideGuard(v) {
      try {
        v.addEventListener('play', function () {
          try {
            if (document.visibilityState !== 'hidden' || v.paused) { return; }
            if (!isTabletDevice) {
              if (!closePausePending) { return; }   // PC：只有关闭引起的隐藏才拦
            } else if (!isPlayerPageNow()) {
              return;
            }
            v.pause();
            probe(isTabletDevice ? 'padpause' : 'hidepause',
              'reason=playguard&pos=' + ((v.currentTime || 0).toFixed(1)));
          } catch (ePG) {}
        });
      } catch (eHG) {}
    }
    function pauseOnHidden() {
      if (!isTabletDevice && !closePausePending) { return; }   // PC：仅"关闭引起的隐藏"
      try {
        if (document.visibilityState !== 'hidden') { return; }
        if (hooked && !hooked.paused) {
          hooked.pause();
          probe(isTabletDevice ? 'padpause' : 'hidepause',
            'reason=hidden&pos=' + ((hooked.currentTime || 0).toFixed(1)));
        }
      } catch (e) {}
    }

    // fix(pad-pause v2): 一次性能力探测——为「小窗能否做成系统级」「触屏/键鼠能否分两套」
    // 两个悬而未决的问题提供实测数据（只在日志里留一条 event=caps，无副作用）:
    //   pip   = document.pictureInPictureEnabled（内核是否实现标准画中画）
    //   touch / mtp = 是否有触摸能力；coarse / fine = 指针精度媒体查询
    function capsProbe() {
      try {
        var coarse = 'n', fine = 'n', touch = 0, mtp = 0, pip = 0, ua = '';
        try { coarse = window.matchMedia('(pointer: coarse)').matches ? 1 : 0; } catch (eC) {}
        try { fine = window.matchMedia('(pointer: fine)').matches ? 1 : 0; } catch (eF) {}
        try { touch = ('ontouchstart' in window) ? 1 : 0; } catch (eT) {}
        try { mtp = navigator.maxTouchPoints || 0; } catch (eM) {}
        try { pip = (document.pictureInPictureEnabled === true) ? 1 : 0; } catch (eP) {}
        try { ua = encodeURIComponent((navigator.userAgent || '').slice(0, 160)); } catch (eU) {}
        probe('caps', 'touch=' + touch + '&mtp=' + mtp + '&coarse=' + coarse + '&fine=' + fine +
          '&pip=' + pip + '&ua=' + ua);
      } catch (e) {}
    }

    // fix(v3.2): preload 环境无全局 Buffer(隔离环境未注入),v2 起 POST 里的
    // Buffer.byteLength 抛 ReferenceError 被静默吞掉 → status/notify 从未发出。
    // 改用 TextEncoder(Chromium 原生 API 必然可用)计算字节长度。
    function byteLen(s) {
      s = String(s);
      try { if (typeof TextEncoder !== 'undefined') { return new TextEncoder().encode(s).length; } } catch (e) {}
      try { if (typeof Buffer !== 'undefined' && Buffer.byteLength) { return Buffer.byteLength(s); } } catch (e) {}
      return s.length;
    }

    // fix(splash-v3): 主题诊断(一次性)——上报 matchMedia 与 app/getTheme 的实际取值。
    var themeDiagDone = false;
    function themeDiag() {
      if (themeDiagDone) { return; }
      themeDiagDone = true;
      var mq = 0;
      try { mq = (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) ? 1 : 0; } catch (e) {}
      var gt = 'no-bridge';
      try {
        if (window.biliBridgePc && window.biliBridgePc.callNativeSync) {
          gt = String(window.biliBridgePc.callNativeSync('app/getTheme'));
        }
      } catch (e) { gt = 'err'; }
      // feat(theme-diag): renderer console 不进 hilog —— 把持久化/解析状态挂到 probe 上报
      var td = '';
      try {
        if (window.__biliThemeDiag) {
          td = '&td=' + encodeURIComponent(JSON.stringify(window.__biliThemeDiag));
        }
      } catch (eTd) { td = '&td=err'; }
      probe('theme', 'gt=' + encodeURIComponent(gt) + '&mq=' + mq + td);
    }

    // ---- hello: 带重试的初始化探针(v3 修复 v2 的"一次性竞态锁死") ----
    var helloTries = 0;
    var helloOk = false;
    function tryHello() {
      if (helloOk || helloTries >= 20) { return; }
      helloTries += 1;
      try {
        var q = 'event=hello&' + envQuery() + '&try=' + helloTries;
        var req = http.get({ host: '127.0.0.1', port: PORT, path: '/probe?' + q, agent: agent }, function (res) {
          helloOk = true;
          bridgeLog('hello ok (try ' + helloTries + ')');
          res.resume();
          themeDiag();
        });
        req.on('error', function () { bridgeLog('hello try ' + helloTries + ' failed'); });
        req.setTimeout(1500, function () { try { req.destroy(); } catch (e) {} });
      } catch (e) {}
    }
    tryHello();
    var helloTimer = setInterval(function () {
      tryHello();
      if (helloOk || helloTries >= 20) { clearInterval(helloTimer); }
    }, 3000);

    // ---- 深度查找(v3): 主文档 + open shadowRoot 递归 + 同源 iframe 穿透 ----
    function collectFrom(root, out, depth) {
      if (!root || !root.querySelectorAll || depth > 6) { return; }
      var list = null;
      try { list = root.querySelectorAll('video'); } catch (e) { return; }
      for (var i = 0; i < list.length; i++) { out.push(list[i]); }
      var all = null;
      try { all = root.querySelectorAll('*'); } catch (e) { return; }
      for (var j = 0; j < all.length; j++) {
        var el = all[j];
        try { if (el.shadowRoot) { collectFrom(el.shadowRoot, out, depth + 1); } } catch (e) {}
      }
    }
    function collectFrames(win, out, depth) {
      if (!win || depth > 3) { return; }
      var fs = null;
      try { fs = win.frames; } catch (e) { return; }
      if (!fs) { return; }
      for (var i = 0; i < fs.length; i++) {
        try {
          var fw = fs[i];
          var d = fw.document;
          if (d) { collectFrom(d, out, 0); collectFrames(fw, out, depth + 1); }
        } catch (e) {}
      }
    }
    // fix(perf-v10): 轻量收集——仅主文档 video(原生 CSS 查询, 微秒级)。
    // 深扫(shadow/iframe)只在轻量落空时执行, 见 ensureHook 分级策略。
    function collectLight(out) {
      try {
        var list = document.querySelectorAll('video');
        for (var i = 0; i < list.length; i++) { out.push(list[i]); }
      } catch (e) {}
    }
    function pickBest(out) {
      var best = null;
      for (var i = 0; i < out.length; i++) {
        var v = out[i];
        var area = (v.videoWidth || 1) * (v.videoHeight || 1);
        var playing = !v.paused && !v.ended;
        if (!best) { best = v; continue; }
        var bArea = (best.videoWidth || 1) * (best.videoHeight || 1);
        var bPlaying = !best.paused && !best.ended;
        if (playing && !bPlaying) { best = v; }
        else if (playing === bPlaying && area > bArea) { best = v; }
      }
      return best;
    }
    function findVideo(deep) {
      var out = [];
      collectLight(out);
      if (deep && out.length === 0) {
        collectFrom(document, out, 0);
        collectFrames(window, out, 0);
      }
      return pickBest(out);
    }

    // ---- 状态上报 ----
    var hooked = null;
    var lastSignature = '';
    var lastHadCover = false;
    var lastCover = '';
    var lastPostAt = 0;
    var lastProbeAt = 0;
    var lastHasPrev = false;
    var lastHasNext = false;
    var reportSentOnce = false;
    var coverDiagDone = false;
    // fix(perf-v10): 位置节流参数——播放中 5s / 暂停 30s(服务端转发节流同为 5s,
    // 播控卡片进度由 elapsedTime+updateTime 自走, 不损失精度)。
    var POS_INTERVAL_PLAYING = 5000;
    var POS_INTERVAL_PAUSED = 30000;
    var COVER_PROBE_INTERVAL = 10000;

    function pageTitle() {
      var doc = document;
      try { if (hooked && hooked.ownerDocument) { doc = hooked.ownerDocument; } } catch (e) {}
      var t = '';
      try { t = (doc.title || document.title || ''); } catch (e) {}
      t = t.replace(/ - 哔哩哔哩[\s\S]*$/, '').trim();
      if (!t || t === '播放' || t === '哔哩哔哩' || t === '哔哩哔哩 (゜-゜)つロ 干杯~-bilibili') {
        try {
          var el = doc.querySelector('.bpx-player-top-title, .bpx-player-title, .video-title, h1[title]');
          if (el) {
            var tt = (el.getAttribute && el.getAttribute('title')) || el.textContent || '';
            tt = tt.trim();
            if (tt) { return tt.slice(0, 100); }
          }
        } catch (e) {}
        t = '哔哩哔哩';
      }
      return t.slice(0, 100);
    }

    // feat(share): 当前页面 URL——与 pageTitle 同源取文档(video 所属文档优先);
    // 供 ArkTS 侧碰一碰/应用接续提取 BV 号构造标准链接(https://www.bilibili.com/video/<bvid>)。
    function pageUrl() {
      var doc = document;
      try { if (hooked && hooked.ownerDocument) { doc = hooked.ownerDocument; } } catch (e) {}
      try {
        var u = doc.URL || (doc.location && doc.location.href) || '';
        return String(u).slice(0, 300);
      } catch (e2) { return ''; }
    }

    function report(force) {
      var v = hooked;
      if (!v) { return; }
      // fix(perf-v10): 先去重(纯属性读取, 微秒级), 未到期且无事件时直接返回——
      // 原实现先去 DOM 探测(封面查询/getComputedStyle)再去重, 每 ~5/s 触发强制样式计算。
      var sig = [
        Math.floor(v.currentTime || 0),
        v.paused ? 1 : 0,
        Math.floor(v.duration || 0)
      ].join('|');
      var now = Date.now();
      var paused = false;
      try { paused = (v.paused || v.ended); } catch (eP) {}
      var cadence = paused ? POS_INTERVAL_PAUSED : POS_INTERVAL_PLAYING;
      // 廉价封面源: navigator.mediaSession.metadata(前端 core.js 已设置, 对象读取无 DOM 成本)
      var msTitle = '';
      var poster = lastCover;
      try {
        var msObj = navigator.mediaSession;
        var mmd = msObj && msObj.metadata;
        if (mmd) {
          if (mmd.title) { msTitle = String(mmd.title).slice(0, 120); }
          var artArr = mmd.artwork;
          if (artArr && artArr.length) {
            for (var ai = 0; ai < artArr.length; ai++) {
              var aSrc = artArr[ai] && artArr[ai].src;
              if (aSrc) { if (!poster) { poster = aSrc; } break; }
            }
          }
        }
      } catch (e12) {}
      var coverNew = !!(poster && !lastHadCover);
      // fix(perf-v10.1): 修复节流漏洞——原条件把"签名未变"与"未到间隔"用 && 连接:
      // 播放中签名每秒变化(floor(currentTime)) → 条件恒假 → 实际每秒 POST(实测 0.8/s)。
      // 正确语义: 非强制场景只认节流间隔(播放 5s / 暂停 30s); coverNew 与事件强制照常放行。
      if (!force && !coverNew && (now - lastPostAt) < cadence) { return; }
      // 到达发送路径: 封面/前后集按钮探测按 10s 节流(封面用 video.poster 或
      // .bpx-player-video-poster 的 img/背景图; hasPrev/Next 由播放器按钮存在性决定)
      var probeDue = force || (now - lastProbeAt >= COVER_PROBE_INTERVAL);
      var hasPrevBtn = lastHasPrev;
      var hasNextBtn = lastHasNext;
      if (probeDue) {
        lastProbeAt = now;
        try { if (!poster) { poster = v.poster || (v.getAttribute && v.getAttribute('poster')) || ''; } } catch (ePoster) {}
        if (!poster) {
          try {
            var pDoc = v.ownerDocument || document;
            var pImg = pDoc.querySelector('.bpx-player-video-poster img');
            if (pImg && pImg.src) { poster = pImg.src; }
            if (!poster) {
              var pEl = pDoc.querySelector('.bpx-player-video-poster');
              if (pEl) {
                var bgImg = (pEl.style && pEl.style.backgroundImage) || '';
                if (!bgImg) { try { bgImg = getComputedStyle(pEl).backgroundImage || ''; } catch (e10) {} }
                var mB = /url\(["']?(.*?)["']?\)/.exec(bgImg);
                if (mB && mB[1]) { poster = mB[1]; }
              }
            }
          } catch (e11) {}
        }
        try {
          var bDoc = v.ownerDocument || document;
          hasPrevBtn = !!bDoc.querySelector('.bpx-player-ctrl-prev');
          hasNextBtn = !!bDoc.querySelector('.bpx-player-ctrl-next');
        } catch (e18) {}
      }
      if (!coverDiagDone) {
        coverDiagDone = true;
        try {
          var mmdS = navigator.mediaSession && navigator.mediaSession.metadata;
          probe('cvr', 'mmd=' + (mmdS ? 1 : 0) + '&art=' + (mmdS && mmdS.artwork ? mmdS.artwork.length : 0) + '&poster=' + (poster ? 1 : 0));
        } catch (e17) { probe('cvr', 'err'); }
      }
      lastSignature = sig;
      lastHadCover = !!poster;
      lastCover = poster;
      lastHasPrev = hasPrevBtn;
      lastHasNext = hasNextBtn;
      lastPostAt = now;
      var duration = 0;
      try { duration = isFinite(v.duration) ? v.duration : 0; } catch (e2) {}
      var body = JSON.stringify({
        iid: IID,
        title: msTitle || pageTitle(),
        artist: '哔哩哔哩',
        cover: poster || '',
        duration: duration,
        position: v.currentTime || 0,
        state: paused ? 'paused' : 'playing',
        hasPrev: hasPrevBtn,
        hasNext: hasNextBtn,
        // feat(share): 当前页面 URL——碰一碰/应用接续构造 B 站标准链接(提取 BV 号)用
        url: pageUrl()
      });
      // fix(v3.2): 首次发送 status 前上报一次 send 探针(一次性, 不刷屏)
      if (!reportSentOnce) {
        reportSentOnce = true;
        probe('send', 'w=status&len=' + byteLen(body));
      }
      try {
        var req = http.request({
          host: '127.0.0.1', port: PORT, path: '/media/status', method: 'POST', agent: agent,
          headers: { 'Content-Type': 'application/json', 'Content-Length': byteLen(body) }
        }, function (res) { res.resume(); });
        req.on('error', function () { probe('httperr', 'w=status'); });
        req.end(body);
      } catch (e) {
        probe('httperr', 'w=status&throw=' + encodeURIComponent(String((e && e.message) || e || '')));
      }
    }

    // fix(perf-v10): timeupdate 监听移除——1s 主循环已含 report(false) 节流检查,
    // 原 timeupdate(~4-5/s) 每次唤醒都在做重复去重工作。
    function onState() { report(true); }

    function unhook(prev) {
      try {
        prev.removeEventListener('play', onState);
        prev.removeEventListener('pause', onState);
        prev.removeEventListener('seeked', onState);
        prev.removeEventListener('durationchange', onState);
      } catch (e) {}
    }

    function hook(v) {
      if (!v || v === hooked) { return; }
      if (hooked) { unhook(hooked); }
      hooked = v;
      // fix(v11): 换视频/换实例时重置哨兵基线(guardMaxPos 决定"曾播过"判定)
      guardMaxPos = -1;
      guardLastPos = -1;
      guardMoveAt = 0;
      try {
        v.addEventListener('play', onState);
        v.addEventListener('pause', onState);
        v.addEventListener('seeked', onState);
        v.addEventListener('durationchange', onState);
        // fix(hide-pause v1): 隐藏期起播守卫（窗口已隐藏但缓冲完成后自动 play 的情况）
        try { hideGuard(v); } catch (eHG0) {}
      } catch (e) {}
      // fix(v11-fix2): 页面被哨兵重载后, 读取上次断点继续播
      try {
        var gpRaw = sessionStorage.getItem('mg-guard-pos');
        if (gpRaw) {
          var gp = parseFloat(gpRaw);
          if (gp > 5) { guardPendingSeek = gp; guardSeekTries = 0; }
        }
      } catch (eGP) {}
      probe('hooked', 'n=1');
      onState();
    }

    var lastFoundBeat = 0;
    var lastDeepAt = 0;
    // fix(perf-v10): 分级扫描——未挂钩: 轻量 1s / 深扫 2s(仅轻量落空时);
    // 已挂钩: 1s 存活检查 + 10s 深扫安全网(原为 2s 全量深扫)。
    var DEEP_WHILE_HOOKED = 10000;
    var DEEP_WHEN_EMPTY = 2000;
    function ensureHook() {
      var now = Date.now();
      if (hooked) {
        var alive = true;
        try { alive = hooked.isConnected; } catch (e) { alive = true; }
        if (alive) {
          if (now - lastDeepAt < DEEP_WHILE_HOOKED) { return 1; }
          lastDeepAt = now;
          var better = findVideo(true);
          if (better && better !== hooked) {
            var bP = !better.paused && !better.ended;
            var hP = !hooked.paused && !hooked.ended;
            var bA = (better.videoWidth || 1) * (better.videoHeight || 1);
            var hA = (hooked.videoWidth || 1) * (hooked.videoHeight || 1);
            if ((bP && !hP) || (bP === hP && bA > hA)) { hook(better); }
          }
          return 1;
        }
        hooked = null;
      }
      var fast = findVideo(false);
      if (fast) {
        var now2 = Date.now();
        if (now2 - lastFoundBeat > 10000) {
          lastFoundBeat = now2;
          var cnt = 0;
          try {
            var out2 = [];
            collectFrom(document, out2, 0);
            collectFrames(window, out2, 0);
            cnt = out2.length;
          } catch (e2) {}
          probe('found', 'n=' + cnt);
        }
        hook(fast);
        return 1;
      }
      if (now - lastDeepAt >= DEEP_WHEN_EMPTY) {
        lastDeepAt = now;
        var deepF = findVideo(true);
        if (deepF) {
          var now3 = Date.now();
          if (now3 - lastFoundBeat > 10000) {
            lastFoundBeat = now3;
            probe('found', 'n=deep');
          }
          hook(deepF);
          return 1;
        }
      }
      return 0;
    }

    // ---- 落空诊断(v3): 未挂钩时周期上报 DOM 快照 ----
    var lastDiag = 0;
    function diagnoseNow() {
      if (hooked) { return; }
      var now = Date.now();
      if (now - lastDiag < 30000) { return; }
      lastDiag = now;
      try {
        var all = document.querySelectorAll('*');
        var total = all.length;
        var shadow = 0;
        for (var i = 0; i < all.length; i++) {
          try { if (all[i].shadowRoot) { shadow += 1; } } catch (e) {}
        }
        var canvas = 0, bpx = 0, vc = 0, frames = 0;
        try { canvas = document.querySelectorAll('canvas').length; } catch (e) {}
        try { bpx = document.querySelectorAll('[class*="bpx"],[class*="player"]').length; } catch (e) {}
        try { vc = document.querySelectorAll('video').length; } catch (e) {}
        try { frames = window.frames.length; } catch (e) {}
        probe('diag', 'total=' + total + '&shadow=' + shadow + '&canvas=' + canvas + '&bpx=' + bpx + '&video=' + vc + '&ff=' + frames);
      } catch (e) {}
    }

    // ---- 命令执行(v3): target + id 去重 ----
    var lastExecId = 0;
    function execCommand(item) {
      var cmd = item && item.cmd ? item.cmd : '';
      // feat(tray-nav): 页面跳转不依赖 video，必须在 hooked 检查之前处理
      if (cmd.indexOf('nav:') === 0) {
        // 只在主窗执行：命令是广播给所有窗口的，播放窗（player.html）改 hash 会污染播放页
        try {
          var pth = String(location.pathname || '');
          if (pth.indexOf('index.html') >= 0) { location.hash = '#/' + cmd.substring(4); }
        } catch (eNav) {}
        return;
      }
      var v = hooked;
      if (!v) { return; }
      try {
        if (cmd === 'play') { v.play(); }
        else if (cmd === 'pause') { v.pause(); }
        else if (cmd.indexOf('seek:') === 0) {
          var t = parseFloat(cmd.substring(5));
          if (isFinite(t)) {
            var dur = 0;
            try { dur = v.duration || 0; } catch (e2) {}
            // 单位兼容: 播控 seek 回调可能给毫秒(AVSession 惯例), currentTime 需要秒
            if (dur > 0 && t > dur * 10) { t = t / 1000; }
            v.currentTime = t;
          }
        } else if (cmd === 'forward15' || cmd === 'backward15') {
          // fix(v3.4): 播控"前进/后退 15s"按钮(需 ArkTS 侧注册 fastForward/rewind 事件)
          try {
            var tNow = v.currentTime || 0;
            if (cmd === 'forward15') {
              var tMax = (isFinite(v.duration) && v.duration > 0) ? v.duration : (tNow + 15);
              v.currentTime = Math.min(tNow + 15, tMax);
            } else {
              v.currentTime = Math.max(tNow - 15, 0);
            }
          } catch (e6) {}
        } else if (cmd === 'next' || cmd === 'prev') {
          // fix(v3.8): 首选经主进程 sendInputEvent 注入"真实按键 [ / ]"——与用户物理按压等价
          // (isTrusted=true; 实测物理键有效而页面合成 KeyboardEvent 无效; 且 B 站"合集模式"
          // 下无 prev 按钮(found=0), 键盘路径是全模式通用通路)。
          // 注入失败(旧主进程无 handler)时回退按钮点击。
          try {
            var kChar = (cmd === 'next') ? ']' : '[';
            var injSent = false;
            try {
              var elC = require('electron');
              if (elC && elC.ipcRenderer && elC.ipcRenderer.invoke) {
                injSent = true;
                elC.ipcRenderer.invoke('window/sendKey', { key: kChar }).then(function () {
                  probe('exec', 'cmd=' + cmd + '&via=keyinj');
                }).catch(function () {
                  try {
                    var selF = (cmd === 'next') ? '.bpx-player-ctrl-next' : '.bpx-player-ctrl-prev';
                    var bF = document.querySelector(selF);
                    if (bF) { bF.click(); }
                    probe('exec', 'cmd=' + cmd + '&via=btnfallback&found=' + (bF ? 1 : 0));
                  } catch (e22) {}
                });
              }
            } catch (e20) {}
            if (!injSent) {
              var sel2 = (cmd === 'next') ? '.bpx-player-ctrl-next' : '.bpx-player-ctrl-prev';
              var b2 = document.querySelector(sel2);
              if (b2) { b2.click(); }
              probe('exec', 'cmd=' + cmd + '&via=btnonly&found=' + (b2 ? 1 : 0));
            }
          } catch (e9) { probe('exec', 'cmd=' + cmd + '&err=1'); }
        }
        report(true);
      } catch (e) {}
    }

    // ---- 命令长轮询(v4): 空闲 25s 一请求, 有命令立即推送; 旧 server 自动降级 ----
    var pollInFlight = false;
    var pollDegraded = false;
    var fastEmptyStreak = 0;
    var LONGPOLL_WAIT = 25;
    function pollOnce() {
      if (pollInFlight) { return; }
      pollInFlight = true;
      var t0 = Date.now();
      // fix(perf-v10-fix1): 单次请求只允许"落定"一次——destroy 可能不触发 error 事件
      // (Node: destroy() 无参不派发 'error'), 若无守卫, pollInFlight 永远为 true,
      // 轮询链永久停摆。settle 由 end/error/timeout 三路竞争调用, 仅第一个生效。
      var settled = false;
      function settle(ms) {
        if (settled) { return; }
        settled = true;
        pollInFlight = false;
        scheduleNextPoll(ms);
      }
      try {
        var path = '/media/commands?iid=' + encodeURIComponent(IID) +
          '&ack=' + lastExecId + '&wait=' + (pollDegraded ? 0 : LONGPOLL_WAIT);
        var req = http.get({ host: '127.0.0.1', port: PORT, path: path, agent: agent }, function (res) {
          var data = '';
          res.on('data', function (c) { data += c; });
          res.on('end', function () {
            var took = Date.now() - t0;
            var executed = false;
            var hasLp = false;
            try {
              var obj = JSON.parse(data);
              if (obj && obj.lp) { hasLp = true; }
              var target = obj && obj.target;
              var arr = obj && obj.cmds;
              if (!target || target === IID) {
                if (Array.isArray(arr)) {
                  for (var i = 0; i < arr.length; i++) {
                    var item = arr[i];
                    if (item && typeof item.id === 'number') {
                      if (item.id > lastExecId) { lastExecId = item.id; executed = true; execCommand(item); }
                    }
                  }
                }
              } else if (Array.isArray(arr)) {
                // fix(perf-v10): 其他窗口的命令也推进已见 id——否则 ack 停滞会让
                // 服务端长轮询条件(cmdSeq>ack)恒真, 退化成忙轮询。
                for (var j = 0; j < arr.length; j++) {
                  var it2 = arr[j];
                  if (it2 && typeof it2.id === 'number' && it2.id > lastExecId) { lastExecId = it2.id; }
                }
              }
            } catch (e) {}
            if (!pollDegraded && !hasLp) {
              // 旧 server(无 lp 标记): 秒回空响应连续 3 次 → 降级 1s 轮询
              if (!executed && took < 1200) {
                fastEmptyStreak += 1;
                if (fastEmptyStreak >= 3) { pollDegraded = true; bridgeLog('poll degraded to 1s (legacy server)'); }
              } else { fastEmptyStreak = 0; }
            }
            settle(executed ? 120 : (pollDegraded ? 1000 : 60));
          });
        });
        req.on('error', function () {
          settle(pollDegraded ? 2000 : 1500);
        });
        req.setTimeout((LONGPOLL_WAIT + 15) * 1000, function () {
          try { req.destroy(); } catch (e) {}
          settle(2000);
        });
      } catch (e) {
        settle(2000);
      }
    }
    function scheduleNextPoll(ms) {
      setTimeout(function () { try { pollOnce(); } catch (e) {} }, ms);
    }

    // ---- 未读通知(v3: 并入本作用域) ----
    var lastUnread = -1;
    var lastUnreadTitle = '';
    function checkUnread() {
      var t = '';
      try { t = document.title || ''; } catch (e) {}
      if (t === lastUnreadTitle) { return; }
      lastUnreadTitle = t;
      var m = /^\((\d+)\)\s*/.exec(t);
      var n = m ? parseInt(m[1]) : 0;
      if (n > 0 && n > lastUnread) {
        var body = JSON.stringify({
          title: '哔哩哔哩',
          text: '有 ' + n + ' 条新消息，点击查看',
          url: 'https://message.bilibili.com/'
        });
        try {
          var req = http.request({
            host: '127.0.0.1', port: PORT, path: '/notify', method: 'POST', agent: agent,
            headers: { 'Content-Type': 'application/json', 'Content-Length': byteLen(body) }
          }, function (res) { res.resume(); });
          req.on('error', function () { probe('httperr', 'w=notify'); });
          req.end(body);
        } catch (e) {}
      }
      lastUnread = n;
    }

    // fix(v3.6): 网页开屏就绪探测(仅主窗)——#bili-splash 首绘(或主界面 #app 挂载)后
    // 上报一次, ArkTS 侧广播 splashReady, 驱动 Index 的 logo 覆盖层渐隐(无缝交接)。
    (function () {
      var isMainPage = false;
      try { isMainPage = (location.href || '').indexOf('index.html') >= 0; } catch (e15) {}
      if (!isMainPage) { return; }
      var splashReported = false;
      var splashTries = 0;
      var splashTimer = setInterval(function () {
        if (splashReported) { clearInterval(splashTimer); return; }
        splashTries += 1;
        var ready = false;
        try {
          var splashEl = document.getElementById('bili-splash');
          if (splashEl && splashEl.offsetHeight > 0) {
            ready = true;
          } else if (!splashEl) {
            var appEl = document.getElementById('app');
            if (appEl && appEl.childElementCount > 0) { ready = true; }
          }
        } catch (e16) {}
        if (ready || splashTries >= 40) {
          splashReported = true;
          clearInterval(splashTimer);
          setTimeout(function () { probe('splash', 't=' + splashTries); }, 300);
        }
      }, 300);
    })();

    // ---- fix(perf-v10.1): /proc 线程级采样器(临时诊断) ----
    // hidebug(ArkTS 侧)在发布态返回垃圾值(cpu≈0/pss=0) → 绕过: 渲染进程直读 /proc/self。
    // 每 15s 上报: 线程数/线程Top8(名:CPU%)/RSS/可见性/视频分辨率与丢帧/子进程CPU。
    // 线程名(CrRendererMain/Compositor/VideoDecoder 等)可直接区分职责与软硬解迹象。
    var procFs = null;
    var procFail = false;
    var procPrev = null;
    var procPidBlocked = false;
    var procSelfPid = -1;
    try { procSelfPid = (typeof process !== 'undefined' && process.pid) ? process.pid : -1; } catch (eSP) {}
    function procRead(p) {
      try { return procFs.readFileSync(p, 'utf8'); } catch (e) { return null; }
    }
    function procTicks(statPath) {
      // [ticks, comm]; ticks = utime+stime (CLK_TCK=100 → ticks/s 数值即 CPU%)
      var s = procRead(statPath);
      if (!s) { return null; }
      var o = s.indexOf('(');
      var c = s.lastIndexOf(')');
      if (o < 0 || c <= o) { return null; }
      var comm = s.substring(o + 1, c);
      var rest = s.substring(c + 2).split(' ');
      var u = parseInt(rest[11], 10) || 0;
      var st = parseInt(rest[12], 10) || 0;
      return [u + st, comm];
    }
    function sanitizeName(n) {
      return String(n).replace(/[^A-Za-z0-9_\-]/g, '_').slice(0, 15);
    }
    function sampleProc() {
      if (procFail) { return; }
      if (!procFs) {
        try { procFs = require('fs'); } catch (e0) { procFail = true; probe('procfs', 'nofs'); return; }
      }
      var now = Date.now();
      var own = [];
      try {
        var tids = procFs.readdirSync('/proc/self/task');
        for (var i = 0; i < tids.length; i++) {
          var t = procTicks('/proc/self/task/' + tids[i] + '/stat');
          if (t) { own.push({ tid: String(tids[i]), name: sanitizeName(t[1]), ticks: t[0] }); }
        }
      } catch (e1) { procFail = true; probe('procfs', 'notask'); return; }
      var kidPids = [];
      try {
        for (var k = 0; k < own.length; k++) {
          var cStr = procRead('/proc/self/task/' + own[k].tid + '/children');
          if (cStr) {
            var arr = cStr.trim().split(/\s+/);
            for (var a2 = 0; a2 < arr.length; a2++) {
              if (arr[a2] && kidPids.indexOf(arr[a2]) < 0) { kidPids.push(arr[a2]); }
            }
          }
        }
      } catch (e2) {}
      // fix(perf-v10.2): 同应用"其他进程"(browser/gpu/utility...)总 CPU —— /proc 枚举。
      // 动机: 渲染进程看不到 GPU 进程(零拷贝缺失时纹理上传/拷贝可能烧在那);
      // 沙箱若禁止枚举 /proc → 触发一次 procpid 探针并永久跳过(无害)。
      // fix(perf-v10.3): 从 cmdline 提取 --type= 作为角色名(renderer/gpu-process/utility),
      // 无 --type 者为 browser; 输出上限提高至 10。
      var otherProc = [];
      if (!procPidBlocked) {
        try {
          var pids2 = procFs.readdirSync('/proc');
          for (var p2 = 0; p2 < pids2.length; p2++) {
            var pidS = String(pids2[p2]);
            if (!/^\d+$/.test(pidS) || pidS === String(procSelfPid)) { continue; }
            var cm = procRead('/proc/' + pidS + '/cmdline');
            if (!cm || cm.indexOf('electron') < 0) { continue; }
            var pt2 = procRead('/proc/' + pidS + '/stat');
            if (!pt2) { continue; }
            var po2 = pt2.indexOf('('); var pc2 = pt2.lastIndexOf(')');
            if (po2 < 0 || pc2 <= po2) { continue; }
            var prest2 = pt2.substring(pc2 + 2).split(' ');
            var pu2 = parseInt(prest2[11], 10) || 0;
            var ps3 = parseInt(prest2[12], 10) || 0;
            var tm2 = /--type=([a-zA-Z-]+)/.exec(cm);
            var tname = tm2 ? tm2[1] : 'browser';
            otherProc.push({ pid: pidS, name: sanitizeName(tname), ticks: pu2 + ps3 });
          }
        } catch (eOP) { procPidBlocked = true; probe('procpid', 'blocked'); }
      }
      if (procPrev) {
        var dt = (now - procPrev.at) / 1000;
        var rows = [];
        for (var r = 0; r < own.length; r++) {
          var oldT = procPrev.map[own[r].tid];
          var d = oldT === undefined ? 0 : (own[r].ticks - oldT);
          if (d < 0) { d = 0; }
          rows.push({ name: own[r].name, pct: dt > 0 ? d / dt : 0 });
        }
        rows.sort(function (x, y) { return y.pct - x.pct; });
        var topParts = [];
        var topN = rows.length < 8 ? rows.length : 8;
        for (var q = 0; q < topN; q++) {
          if (rows[q].pct < 0.2) { break; }
          topParts.push(rows[q].name + ':' + rows[q].pct.toFixed(1));
        }
        var kidParts = [];
        for (var kk = 0; kk < kidPids.length && kk < 4; kk++) {
          var kt = procTicks('/proc/' + kidPids[kk] + '/stat');
          if (!kt) { continue; }
          var kold = procPrev.kids[kidPids[kk]];
          var kd = kold === undefined ? 0 : (kt[0] - kold);
          if (kd < 0) { kd = 0; }
          kidParts.push(sanitizeName(kt[1]) + ':' + (dt > 0 ? (kd / dt).toFixed(1) : '0'));
        }
        // fix(perf-v10.2): 其他进程 CPU 差分(name:pid:cpu%)
        var opParts = [];
        for (var op2 = 0; op2 < otherProc.length && opParts.length < 10; op2++) {
          var oo = otherProc[op2];
          var oold = procPrev.pmap ? procPrev.pmap[oo.pid] : undefined;
          var od = oold === undefined ? 0 : (oo.ticks - oold);
          if (od < 0) { od = 0; }
          opParts.push(oo.name + ':' + oo.pid + ':' + (dt > 0 ? (od / dt).toFixed(1) : '0'));
        }
        var rss = '';
        var sta = procRead('/proc/self/status');
        if (sta) {
          var mRss = /VmRSS:\s*(\d+)\s*kB/.exec(sta);
          if (mRss) { rss = Math.round(parseInt(mRss[1], 10) / 1024) + 'M'; }
        }
        var vis = '?';
        try { vis = document.visibilityState; } catch (eV) {}
        var vq = '';
        try {
          var vv = hooked;
          if (vv) {
            var pq = vv.getVideoPlaybackQuality ? vv.getVideoPlaybackQuality() : null;
            vq = 'vq=' + (vv.videoWidth || 0) + 'x' + (vv.videoHeight || 0) + '&drop=' + (pq ? pq.droppedVideoFrames : '?') + '&dec=' + (pq ? pq.totalVideoFrames : '?');
          }
        } catch (eQ) {}
        // fix(perf-v10.1-fix1): 分隔符由空格改为 '&'(空格会被 Node http 拒绝并静默丢弃);
        // fix(perf-v10.2): 追加其他进程(pids)数据; fix(perf-v10.3): 自报 pid + 角色名 + 解码帧数。
        probe('procperf', 'pid=' + procSelfPid + '&th=' + own.length + '&rss=' + rss + '&vis=' + vis + '&top=[' + topParts.join(',') + ']' + (kidParts.length ? '&kids=[' + kidParts.join(',') + ']' : '') + (opParts.length ? '&pids=[' + opParts.join(',') + ']' : '') + (vq ? '&' + vq : ''));
      }
      var map = {};
      for (var mm = 0; mm < own.length; mm++) { map[own[mm].tid] = own[mm].ticks; }
      var kidMap = {};
      for (var kn = 0; kn < kidPids.length; kn++) {
        var kt2 = procTicks('/proc/' + kidPids[kn] + '/stat');
        if (kt2) { kidMap[kidPids[kn]] = kt2[0]; }
      }
      var pmap = {};
      for (var pn = 0; pn < otherProc.length; pn++) { pmap[otherProc[pn].pid] = otherProc[pn].ticks; }
      procPrev = { at: now, map: map, kids: kidMap, pmap: pmap };
    }

    // ---- fix(perf-v10.1): 硬件解码能力探测(临时诊断) ----
    // powerEfficient=Y 为 Chromium 自认的硬解标志; msXxx = MediaSource.isTypeSupported。
    function mediaCapsProbe() {
      var res = [];
      function add(k, v) { res.push(k + '=' + v); }
      try { add('hc', navigator.hardwareConcurrency || '?'); } catch (eH) {}
      try {
        add('msHvc1', MediaSource.isTypeSupported('video/mp4; codecs="hvc1.1.6.L150.90"') ? 1 : 0);
        add('msHev1', MediaSource.isTypeSupported('video/mp4; codecs="hev1.1.6.L150.90"') ? 1 : 0);
        add('msAvc', MediaSource.isTypeSupported('video/mp4; codecs="avc1.640033"') ? 1 : 0);
        add('msAv1', MediaSource.isTypeSupported('video/mp4; codecs="av01.0.12M.08"') ? 1 : 0);
        add('msVp9', MediaSource.isTypeSupported('video/webm; codecs="vp09.00.10.08"') ? 1 : 0);
      } catch (eM) {}
      var mc = navigator.mediaCapabilities;
      if (!mc || !mc.decodingInfo) {
        probe('mcap', res.join('&') + '&mc=0');
        return;
      }
      var configs = [
        ['hevc4k', 'video/mp4; codecs="hvc1.1.6.L150.90"', 3840, 2160],
        ['hevc1080', 'video/mp4; codecs="hvc1.1.6.L120.90"', 1920, 1080],
        ['avc4k', 'video/mp4; codecs="avc1.640033"', 3840, 2160],
        ['avc1080', 'video/mp4; codecs="avc1.64002a"', 1920, 1080],
        ['av1_4k', 'video/mp4; codecs="av01.0.12M.08"', 3840, 2160],
        ['vp9_4k', 'video/webm; codecs="vp09.00.10.08"', 3840, 2160]
      ];
      function probeOne(cfg) {
        return new Promise(function (resolve) {
          try {
            mc.decodingInfo({
              type: 'media-source',
              video: { contentType: cfg[1], width: cfg[2], height: cfg[3], bitrate: 20000000, framerate: 60 }
            }).then(function (info) {
              add(cfg[0], (info.supported ? 'Y' : 'N') + (info.smooth ? 's' : '-') + (info.powerEfficient ? 'P' : '-'));
              resolve();
            }).catch(function (eI) { add(cfg[0], 'E'); resolve(); });
          } catch (eJ) { add(cfg[0], 'T'); resolve(); }
        });
      }
      var chain = Promise.resolve();
      for (var ci = 0; ci < configs.length; ci++) {
        chain = chain.then((function (cfg) { return function () { return probeOne(cfg); }; })(configs[ci]));
      }
      chain.then(function () { probe('mcap', res.join('&')); });
    }

    // ---- fix(video-loading-hide v1): 屏蔽播放器"灰白加载罩"(2026-11-08 主人报) ----
    // 现象: 切上/下P、起播时整块视频区先刷成灰白(浅色主题下尤甚), 闪眼。
    //   主人已实机确认: 这层下面还有播放器自带的黑色 loading, 去掉它不丢加载反馈。
    // 归属: B 站前端的 `<div class="app_video--loading">`(样式在 render/assets/index.*.css),
    //   **不是移植层引入的**。灰的来源:
    //   `html.bili_light .app_video--loading:not(.dark-loading) .app_video--loading-bg
    //    {background-color:#ffffffb3}` —— 半透明白罩叠在 #000 底上, 就是那片灰白。
    //   DOM: <div class="app_video--loading"><div class="...-bg p_cover"></div>
    //        <div class="...-img"></div></div>, 由 Vue 的 v-show="loading" 控制。
    // 做法: 只隐藏视觉层(display:none!important), 不动 v-show 状态机与任何播放逻辑;
    //   行内 style 覆盖不了 !important, 所以 v-show 怎么切都露不出来, 也就不存在"闪一下"。
    //   未采用"删组件/改 render 函数": 那是混淆产物(assets/index.75356589.js 里
    //   `[[vShow,be.loading]]`), 改它牵连 v-show 与尺寸计算, 风险远高于收益, 且上游
    //   每次发版 hash 都变、必须重打。
    // 回退: VIDEO_LOADING_HIDE 改 false(整块实现保留, 不动其它代码)。
    var VIDEO_LOADING_HIDE = true;
    if (VIDEO_LOADING_HIDE) {
      (function () {
        var STYLE_ID = 'bili-hide-video-loading';
        var CSS = '.app_video--loading{display:none!important}';
        var reported = false;
        var apply = function () {
          try {
            // fix(video-loading-hide v1.1): 首次若打在 documentElement 上(head 还没解析),
            // 后续 DOMContentLoaded 再补一次——head 里更靠后, 优先级更稳。
            var root = document.head || document.documentElement;
            if (!root) { return; }
            var old = document.getElementById(STYLE_ID);
            if (old && old.parentNode === root) { return; }
            if (old && old.parentNode) { old.parentNode.removeChild(old); }
            var st = document.createElement('style');
            st.id = STYLE_ID;
            st.textContent = CSS;
            root.appendChild(st);
            if (!reported && document.getElementById(STYLE_ID)) {
              reported = true;
              probe('csshide', 'mask=video-loading&state=' + document.readyState);
            }
          } catch (e) {}
        };
        apply();
        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', apply, { once: true });
        }
      })();
    }

    // ---- fix(perf-v10.1): 解码诊断入口按钮(临时; 验证完成后移除) ----
    // 点击 → 经主进程 debug/openUrl 打开 chrome://media-internals 与 chrome://gpu 窗口,
    // 用于查看"实际使用的解码器"(软/硬解的最终裁决证据)。
    // fix(diag-hide): 2026-10-18 主人要求"先隐藏、别删, 以后可能还要用" → 用开关收起。
    //   恢复方式: 把 DECODE_DIAG_BTN_ENABLED 改成 true(整块实现原样保留, 无需重写)。
    var DECODE_DIAG_BTN_ENABLED = false;
    if (DECODE_DIAG_BTN_ENABLED) {
    (function () {
      setTimeout(function () {
        try {
          var el = document.createElement('div');
          el.textContent = '解码诊断';
          el.title = '点击打开 chrome://media-internals 与 chrome://gpu(临时诊断)';
          el.style.cssText = 'position:fixed;bottom:96px;right:12px;z-index:2147483647;font-size:11px;line-height:16px;padding:2px 6px;background:rgba(0,0,0,.55);color:#fff;border-radius:4px;cursor:pointer;user-select:none;font-family:sans-serif;opacity:.8;';
          el.addEventListener('click', function (ev) {
            try { ev.stopPropagation(); ev.preventDefault(); } catch (eS) {}
            try {
              var elC = require('electron');
              // 兜底通道: 若主进程 invoke 失败, 用 window.open 走应用自身的开窗管线
              var winFallback = function () {
                try {
                  var w = window.open('chrome://media-internals');
                  probe('exec', 'open=win&ok=' + (w ? 1 : 0));
                } catch (eW) { probe('exec', 'open=win_err'); }
              };
              elC.ipcRenderer.invoke('debug/openUrl', { url: 'chrome://media-internals' }).then(function (r1) {
                probe('exec', 'open=mi&r=' + encodeURIComponent(String(r1)));
                if (String(r1).indexOf('ok') !== 0) { winFallback(); }
              }).catch(function (e1) { probe('exec', 'openmi_err'); winFallback(); });
              setTimeout(function () {
                try {
                  elC.ipcRenderer.invoke('debug/openUrl', { url: 'chrome://gpu' }).then(function (r2) {
                    probe('exec', 'open=gpu&r=' + encodeURIComponent(String(r2)));
                  }).catch(function (e2) { probe('exec', 'opengpu_err'); });
                } catch (e3) { probe('exec', 'opengpu_throw'); }
              }, 1200);
            } catch (e0) { probe('exec', 'openfail'); }
          });
          (document.body || document.documentElement).appendChild(el);
        } catch (e) {}
      }, 3000);
    })();
    }

    // ---- fix(v11): 断流自愈哨兵(T-GUARD) ----
    // 说明见头部 v11 注释段。轻量: 每秒仅读 video 属性做数值比较; buffered 检查只在
    // 冻结≥10s 后执行; 无新增定时器(挂 1s 主循环)。
    var GUARD_FROZEN_MS = 10000;   // 高置信冻结阈值
    var GUARD_HARD_MS = 45000;     // 兜底阈值(更长冻结; 仍需缓冲覆盖=数据在, 挡慢网加载)
    var GUARD_WINDOW_MS = 600000;  // 防循环窗口(10 分钟)
    var GUARD_MAX_FIRE = 2;        // 窗口内最多重建次数, 超出放弃(仅上报)
    // fix(v11-nudge v1, 2026-11-27): 便宜的第一级恢复——「播放中冻结但缓冲覆盖」时先做 seek 微调,
    // 强制解码器重新要关键帧(解码器僵局的唯一解就是重建解码路径), 3s 内没推进才走整页重载。
    // 背景(日志实证 logs/export-20261127-213647): OhosVideoDecoder 反复 `QueueInput wait for key`
    // + `DequeueOutput failed`, 元素 paused=false 却 currentTime 冻结 11s、readyState=1、
    // buffered 覆盖当前点 → 解码器僵死(非网络)。用户看到的"下载几 k"是 MSE append 被堵后
    // 播放器不再请求分片的结果。原逻辑要等 10s 且直接整页 reload(白屏+重拉流), 体感最差。
    var GUARD_NUDGE_MS = 4000;      // 轻推触发阈值(远早于重载的 10s)
    var GUARD_NUDGE_WAIT_MS = 3000; // 轻推后等待画面推进的时间
    var GUARD_NUDGE_STEP = 0.15;    // 微调步长(>0.1 才算"动过", 又小到肉眼不可见)
    var guardNudged = false;        // 本视频是否已轻推过(每视频一次, 防抖)
    var guardNudgeAt = 0;           // 轻推时刻
    var guardNudgePos = 0;          // 轻推后的目标位置(判断是否真的推进了)
    var guardNudgedSrc = '';        // 轻推归属的视频源(换视频即重置)
    // fix(guard v13, 2026-12-05): 暂停/恢复锚点（见 guardTick 注释）。
    var guardPausedAt = 0;
    var guardResumeAt = 0;
    var guardLastPos = -1;
    var guardMoveAt = 0;
    var guardMaxPos = -1;          // 本视频历史最大进度(判定"曾播过")
    var guardReloading = false;
    // fix(v11-fix2): 断点续播——重载前把播放位置存 sessionStorage, 新实例就绪后 seek 回去
    // (否则哨兵救活后用户被丢回 0 秒, 体感比卡死好不了多少)。
    var guardPendingSeek = 0;
    var guardSeekTries = 0;
    var guardState = { n: 0, at: 0 };
    try {
      var gs0 = JSON.parse(localStorage.getItem('mg-guard') || 'null');
      if (gs0 && typeof gs0.n === 'number' && typeof gs0.at === 'number') { guardState = gs0; }
    } catch (eGS) {}

    function guardBufferedCovers(v, t) {
      try {
        var b = v.buffered;
        for (var i = 0; i < b.length; i++) {
          if (t >= b.start(i) - 0.5 && t <= b.end(i) + 0.5) { return true; }
        }
      } catch (eBC) {}
      return false;
    }

    function guardTick() {
      var v = hooked;
      if (!v || guardReloading) { return; }
      var now = Date.now();
      var t = 0, paused = true, rs = 0;
      try {
        t = v.currentTime || 0; paused = !!(v.paused || v.ended); rs = v.readyState;
      } catch (eGT) { return; }
      // fix(v11-nudge v1): 换视频/换源 → 重置轻推状态(否则新视频永远拿不到轻推机会)。
      var curSrc = '';
      try { curSrc = v.currentSrc || v.src || ''; } catch (eGSrc) {}
      if (curSrc !== guardNudgedSrc) {
        guardNudgedSrc = curSrc; guardNudged = false; guardNudgeAt = 0; guardNudgePos = 0;
      }
      // fix(v11-fix2): 续播——等新实例有元数据(duration 有效)后再 seek, 最多试 3 次
      if (guardPendingSeek > 0) {
        try {
          var dur = v.duration || 0;
          if (rs >= 1 && dur > guardPendingSeek + 2 && guardSeekTries < 3) {
            guardSeekTries += 1;
            v.currentTime = guardPendingSeek;
            probe('guard', 'seek_restore=' + guardPendingSeek.toFixed(1) + '&try=' + guardSeekTries);
            if (guardSeekTries >= 3) {
              guardPendingSeek = 0;
              try { sessionStorage.removeItem('mg-guard-pos'); } catch (eSR2) {}
            }
          }
        } catch (eGR) {}
      }
      if (t > guardMaxPos) { guardMaxPos = t; }
      if (Math.abs(t - guardLastPos) > 0.1) { guardLastPos = t; guardMoveAt = now; return; }
      if (!guardMoveAt) { guardMoveAt = now; return; }
      // fix(v11-fix1): 暂停中刷新基线——否则长暂停的累计时长会让"恢复后正常缓冲的
      // 数秒"立即命中冻结阈值, 造成恢复期误触发。
      // fix(guard v13, 2026-12-05): 暂停期的基线处理。
      // 实测（12-05 日志）：13 次「暂停→恢复」全部 >4s 才推进，2 次彻底卡死；
      //   21:36:35 暂停 → 21:37:08 恢复 → 21:37:18 才 nudge（恢复后白等 10s）→
      //   21:37:22 重载 → 21:37:26 出画面（合计 18.7s）。
      // 原实现 paused 时把 guardMoveAt 刷成 now，恢复后冻结计时从 0 起，
      // 必须再熬满 GUARD_NUDGE_MS(4s) 才轻推——这就是"恢复后还要等很久"的来源之一。
      // 改法：暂停只锚定一次；恢复瞬间就把基线前移到「恢复时刻 - RESUME_GRACE」，
      // 使 frozenMs 直接反映"恢复后画面不动"的真实时长。
      if (paused) {
        if (!guardPausedAt) { guardPausedAt = now; }
        guardResumeAt = 0;
        return;
      }
      if (guardPausedAt) {
        // 刚从暂停恢复：基线 = 恢复时刻 - 2s 宽限（2s 是正常恢复的合理缓冲）
        guardMoveAt = now - 2000;
        guardPausedAt = 0;
        guardResumeAt = now;
        return;
      }
      // fix(guard v14, 2026-12-06): 起播场景（pos<5）也要能救。
      // 原判据 guardMaxPos<5 直接 return，等于"从 0 秒起播就卡住"一律放过——
      // 而这正是「点开新视频/稍后再看卡在 0.x 秒转圈」的形态。
      // 12-06 日志实证：36 次暂停→恢复里有 12 次 pos<5（33%）全被这道门挡死。
      // 新判据：起播场景（guardMaxPos<5）放行，但用更严格的防误伤组合：
      //   ① 必须有缓冲覆盖（数据已在本地，排除慢网加载）
      //   ② readyState 必须 <=2（无可用画面）
      //   ③ 冻结时长要求更长（起播缓冲本身要时间，给 8s）
      // fix(guard v15, 2026-12-07): 起播卡顿走**独立处理路径**，不再回流主路径。
      // 病根（v14 的缺陷）：原写法只做检查、检查完继续往下走，随后又被
      //   「covers 要求 frozenMs>=4s」「rs 条件」等主路径判据挡掉，等于没修。
      // 现场（12-06 16:13）：重载后新页面 pos 从 0 卡住 30s+，v14 全程没出手。
      var gIsStartup = guardMaxPos < 5;
      if (gIsStartup) {
        var startFrozen = now - guardMoveAt;
        // 起播给 8s：慢网首帧本身要时间，低于此不判死
        if (startFrozen < 8000) { return; }
        // 数据必须已在本地缓冲（排除慢网加载）
        if (!guardBufferedCovers(v, t)) { return; }
        // rs<=2 = 无可用画面（实测卡住时 rs=1 最常见）；rs>=3 说明有帧，不救
        if (rs > 2) { return; }
        // 每视频只轻推一次（与主路径共用 guardNudged，防抖）
        if (guardNudged) {
          // 已推过仍卡：直接重载（不再无限等），且走防循环计数
          var sFrozen2 = now - guardMoveAt;
          if (sFrozen2 < 15000) { return; }
        } else {
          guardNudged = true;
          guardNudgeAt = now;
          guardNudgePos = t + GUARD_NUDGE_STEP;
          try {
            v.currentTime = guardNudgePos;
            probe('guard', 'startup_nudge=1&frozen=' + startFrozen + '&rs=' + rs + '&pos=' + t.toFixed(3));
          } catch (eSN) { guardNudged = false; }
          return;
        }
      }
      var frozenMs = now - guardMoveAt;
      var covers = (frozenMs >= GUARD_NUDGE_MS) ? guardBufferedCovers(v, t) : false;
      // fix(v11-nudge v1, 2026-11-27): 第一级恢复——「数据在缓冲里(覆盖)但时间轴不动」时,
      // 先做一次 seek 微调, 强制解码器重新请求关键帧(重建解码路径), 不整页重载。
      // 每视频只轻推一次; 同一时刻不做重载判定, 下一轮看有没有真的推进。
      if (!guardNudged && frozenMs >= GUARD_NUDGE_MS && covers && rs <= 2 && t >= 1) {
        guardNudged = true;
        guardNudgeAt = now;
        guardNudgePos = t + GUARD_NUDGE_STEP;
        try {
          v.currentTime = guardNudgePos;
          probe('guard', 'nudge=1&frozen=' + frozenMs + '&rs=' + rs + '&pos=' + t.toFixed(3));
        } catch (eNG) { guardNudged = false; }
        return;
      }
      // 轻推后的等待窗口: 给它 3s 把画面推起来, 期间不做任何重载判定。
      if (guardNudged && (now - guardNudgeAt) < GUARD_NUDGE_WAIT_MS) { return; }
      // 轻推后 3s 位置仍没往前走 0.3s+ → 轻推无效, 直接进入重载(不必再等 10s)。
      var nudgeFailed = guardNudged && ((t - guardNudgePos) < 0.3) && (now - guardNudgeAt < 60000);
      if (frozenMs < GUARD_FROZEN_MS && !nudgeFailed) { return; }
      // 高置信: 冻结≥10s + 管道 readyState 跌落 + 缓冲覆盖(数据在, 网络无关);
      // 兜底: 冻结≥45s 仍要求缓冲覆盖——慢网加载(buffered 不覆盖)永不误伤。
      // fix(v11-fix2): 数据在(缓冲覆盖)= 死锁的充分条件——原逻辑要求 readyState 先跌落,
      // 而解码器吐完缓存的帧往往要 20s+, 导致实测要 28s 才触发。现: rs 已跌落 → 10s 即救;
      // rs 仍高 → 15s 判定(仍要求缓冲覆盖, 慢网加载永不误伤)。
      var confident = nudgeFailed || (covers && (rs <= 2 || frozenMs >= 15000));
      var hard = (frozenMs >= GUARD_HARD_MS) && covers;
      if (!confident && !hard) { return; }
      if (now - guardState.at > GUARD_WINDOW_MS) { guardState.n = 1; } else { guardState.n += 1; }
      guardState.at = now;
      try { localStorage.setItem('mg-guard', JSON.stringify(guardState)); } catch (eSS) {}
      if (guardState.n > GUARD_MAX_FIRE) {
        probe('guard', 'giveup=1&n=' + guardState.n + '&frozen=' + frozenMs + '&pos=' + t.toFixed(3));
        return;
      }
      guardReloading = true;
      // fix(v11-fix2): 记录断点供重载后续播(仅首次; 多次触发以最初断点为准)
      if (guardPendingSeek <= 0 && t > 5) {
        guardPendingSeek = t;
        guardSeekTries = 0;
        try { sessionStorage.setItem('mg-guard-pos', String(t)); } catch (eSP) {}
      }
      probe('guard', 'fired=1&n=' + guardState.n + '&frozen=' + frozenMs + '&rs=' + rs + '&pos=' + t.toFixed(3));
      setTimeout(function () {
        try { location.reload(); } catch (eRL) { guardReloading = false; probe('guard', 'reload_err'); }
      }, 300);
    }

    // ---- fix(v12): 形态B(起播失败)自愈 T-GUARD-B ----
    // 说明见头部 v12 注释段。轻量: 每秒读 video 几个属性 + 时间戳比较; 输入监听为被动
    // passive 监听(仅在用户操作时更新一个时间戳); 每视频最多 play() 2 次。
    // fix(v12.2, 2026-11-27): 阈值收紧 15s→6s。日志实证(logs/export-20261127-213647 21:26:38):
    // 起播卡死时只是"没人再踢它一脚"——一次 v.play() 立刻恢复, 却白等 15 秒。
    // 原有安全门全部保留(paused / pos<1 / rs≤2 / complete / visible / hasFocus / 最近输入静默),
    // 已排除"用户刚点开还没缓冲"的误判, 缩阈值不会误伤慢网。
    var GB_FROZEN_MS = 6000;    // 起播等待阈值(原 15000)
    var GB_MAX_TRIES = 2;       // 每视频最多自动尝试次数
    var GB_GAP_MS = 4000;       // 两次尝试最小间隔(原 10000)
    var gbIsPlayer = false;
    try { gbIsPlayer = /player\.html/.test(String(location.href)); } catch (eGP0) {}
    var gbLastSrc = '';
    var gbEverPlayed = false;   // 本视频曾起播(>0.5s)?
    var gbPosAt = 0;            // paused+pos<1 计时起点
    var gbTries = 0;
    var gbLastTryAt = 0;
    var gbLastInputAt = 0;      // 最近用户输入时刻
    var gbLastPos = -1;
    try {
      ['keydown', 'mousedown', 'touchstart', 'wheel'].forEach(function (ev) {
        document.addEventListener(ev, function () { gbLastInputAt = Date.now(); },
          { passive: true, capture: true });
      });
    } catch (eGIB) {}

    function gbReset() {
      gbLastSrc = ''; gbEverPlayed = false; gbPosAt = 0;
      gbTries = 0; gbLastTryAt = 0; gbLastPos = -1;
    }

    function guardRecoverTick() {
      if (!gbIsPlayer) { return; }
      var v = hooked;
      if (!v || guardReloading) { return; }
      var now = Date.now();
      var src = '', pos = 0, paused = true, rs = 0;
      try {
        src = v.currentSrc || v.src || '';
        pos = v.currentTime || 0;
        paused = !!(v.paused || v.ended);
        rs = v.readyState;
      } catch (eGB0) { return; }
      // 换视频检测: 源变化 或 pos 从远处突降到开头
      if (src !== gbLastSrc) { gbReset(); gbLastSrc = src; }
      if (gbLastPos > 30 && pos < 1 && paused) { gbEverPlayed = false; gbPosAt = 0; gbTries = 0; }
      if (!paused && pos > 0.5) { gbEverPlayed = true; gbPosAt = 0; }
      gbLastPos = pos;
      if (gbEverPlayed) { return; }
      if (!paused || pos >= 1) { gbPosAt = 0; return; }
      // fix(v12.1): 必须"无可用画面"才算起播失败——用户点开就暂停时 readyState=4
      // (有当前帧), 不加此判据会把"刚打开就按暂停"误判成卡死并自动播放。
      if (rs > 2) { gbPosAt = 0; return; }
      if (document.readyState !== 'complete') { return; }
      try {
        if (document.visibilityState && document.visibilityState !== 'visible') { gbPosAt = 0; return; }
        // fix(guard v13, 2026-12-05): 删掉 hasFocus() 硬门禁。
        // 病根：托盘恢复、点「稍后再看」新开视频时播放窗常拿不到焦点 ⇒ 直接 return，
        //   于是唯一管「起播卡加载」的 mode=B 全程 0 次触发
        //   （12-05 日志 mode=B 计数 = 0，而主人明确报告该场景卡加载）。
        // 改法：焦点降级为"软判据"——无焦点时阈值放宽 3 倍（见下方 gbFrozenNeed），
        //   真正把关的是「末位输入静默 + paused + pos<1 + rs≤2」四条。
      } catch (eGB1) {}
      if (gbLastInputAt && now - gbLastInputAt < GB_FROZEN_MS) { return; }
      if (!gbPosAt) { gbPosAt = now; return; }
      var frozen = now - gbPosAt;
      // fix(guard v13): 无焦点窗口放宽到默认阈值 3 倍（6s→18s），仍能救但不激进。
      var gbFrozenNeed = GB_FROZEN_MS;
      try {
        if (typeof document.hasFocus === 'function' && !document.hasFocus()) { gbFrozenNeed = GB_FROZEN_MS * 3; }
      } catch (eGBF) {}
      if (frozen < gbFrozenNeed) { return; }
      if (gbTries >= GB_MAX_TRIES) { return; }
      if (gbLastTryAt && now - gbLastTryAt < GB_GAP_MS) { return; }
      gbTries += 1;
      gbLastTryAt = now;
      gbPosAt = now;
      probe('guard', 'mode=B&n=' + gbTries + '&frozen=' + Math.round(frozen / 1000) + '&rs=' + rs);
      // fix(guard v13, 2026-12-05): 起播卡住时单靠 play() 常无效（解码器没被唤醒）。
      // 追加一次极小 seek——与 v11-nudge 同思路（强制重新请求关键帧），
      // 但起播场景 pos≈0，用前向微调而非原地跳。
      try {
        var gbSeekTo = pos < 0.5 ? 0.2 : pos + 0.15;
        var gbDur = v.duration || 0;
        if (gbDur <= 0 || gbSeekTo < gbDur - 1) { v.currentTime = gbSeekTo; }
      } catch (eGBSeek) {}
      try {
        var pr = v.play();
        if (pr && typeof pr.catch === 'function') { pr.catch(function () {}); }
      } catch (eGB2) {}
    }


    // ===== feat(share-card): 页面信息轮询 (2026-10-18) =====
    // 为什么单独上报：空间页 / 直播页 / 全屏图片**没有 video 元素**，
    // report() 在 `if (!v) return` 处早退，ArkTS 永远收不到"用户在哪一页"。
    // 这里 1s 检查一次，只在 (kind|id|img|url) 变化时 POST /share/page，开销可忽略。
    var lastPageSig = '';

    // feat(share-window): ArkTS 侧在加载 URL 时追加的窗口 id（`__arkwid=<windowId>`）。
    // 为什么需要：碰一碰回调是**按 windowId 分发**的，但页面状态是按 iid 上报的，
    // 两者对不上号 → 同时开播放页 + 直播页时只能"猜最新的"，必然串（实测 2026-10-18）。
    // 读一次就缓存：页面内部路由跳转（hash 变化）保留 query，但导航到别的 URL 可能丢，缓存兜住。
    var ARK_WID = (function () {
      try {
        var m = /[?&]__arkwid=(\d+)/.exec(String(location.search || ''));
        if (m) { return m[1]; }
        m = /[?&]__arkwid=(\d+)/.exec(String(location.href || ''));
        if (m) { return m[1]; }
      } catch (eW) {}
      return '';
    })();
    try {
      if (ARK_WID) { window.__biliArkWid = ARK_WID; }
    } catch (eW2) {}

    function isBiliImg(src) {
      return /^https?:\/\/[^\/]*hdslb\.com\//.test(src) || /^https?:\/\/[^\/]*bilibili\.com\//.test(src);
    }

    // ===== 全屏图片识别 =====
    // B1 修复（2026-10-18 实测）：B 站评论图片查看器是 Gallery 组件，图片挂在
    // `.v_gallery--screen--pic` 的 **background-image** 上（不是 <img>），
    // 上一版只找 <img> 永远命中不了，于是碰一碰仍然分享当前视频。
    // 元素及其祖先链是否"此刻真的显示在屏幕上"。
    // 为什么必须查祖先：B 站查看器关闭时**不销毁 DOM**，只把外层容器隐藏/透明，
    // 于是 `.v_gallery--screen--pic` 依然存在、background-image 依然在 —— 只看元素自身会一直命中
    // （实测 2026-10-18：已退出全屏仍传图片）。display / visibility / opacity / 尺寸四项都查。
    function chainVisible(el) {
      var e = el;
      for (var d = 0; e && d < 12; d++, e = e.parentElement) {
        try {
          var st = getComputedStyle(e);
          if (!st) { continue; }
          if (st.display === 'none' || st.visibility === 'hidden') { return false; }
          if (parseFloat(st.opacity || '1') < 0.05) { return false; }
          if (st.pointerEvents === 'none' && d === 0) {
            // 查看器遮罩层通常带 pointer-events:none 的只是内部装饰，不据此判死；
            // 这里仅记录（真正的判据是尺寸与可见性）。
          }
          if (e.getBoundingClientRect) {
            var r0 = e.getBoundingClientRect();
            if (r0.width <= 1 || r0.height <= 1) { return false; }
          }
        } catch (eV) {
          return false;
        }
      }
      return true;
    }

    function galleryImageUrl() {
      try {
        var g = document.querySelector('.v_gallery');
        if (!g) { return ''; }
        var pic = g.querySelector('.v_gallery--screen--pic');
        if (!pic) { return ''; }
        // 【关键】必须确认查看器此刻真的盖在屏幕上：
        //   ① 自身与祖先链可见（display/visibility/opacity/尺寸）
        //   ② 图片层矩形覆盖屏幕中心（查看器必然盖住中心；关闭后矩形塌陷或移走）
        if (!chainVisible(pic)) { return ''; }
        var vw0 = window.innerWidth || 0;
        var vh0 = window.innerHeight || 0;
        if (vw0 <= 0 || vh0 <= 0) { return ''; }
        try {
          var rp = pic.getBoundingClientRect();
          var cx0 = vw0 / 2;
          var cy0 = vh0 / 2;
          if (!(rp.left <= cx0 && cx0 <= rp.right && rp.top <= cy0 && cy0 <= rp.bottom)) {
            return '';
          }
        } catch (eRect) { return ''; }
        var bg = '';
        try { bg = getComputedStyle(pic).backgroundImage || ''; } catch (eBg) {}
        var m = /url\(\s*["']?(.*?)["']?\s*\)/.exec(bg);
        if (m && m[1] && m[1].indexOf('data:') !== 0) { return m[1]; }
        var im = pic.querySelector('img');
        if (im) {
          var s1 = im.currentSrc || im.src || '';
          if (s1) { return s1; }
        }
      } catch (eG) {}
      return '';
    }

    // 兜底：屏幕中心命中（O(1)，不遍历 DOM）。放大图必然盖住屏幕中心，
    // 从命中的元素向上找 8 层，接受 <img> 或 background-image。
    function pickImgFromElement(start) {
      var e = start;
      for (var d = 0; e && d < 8; d++, e = e.parentElement) {
        try {
          // 排除播放器自身的封面海报/视频层（那也是大 <img>，但不是"用户点开的大图"）
          if (e.closest && e.closest('.bpx-player-container, .app_player--wrap, .bpx-player-video-wrap')) {
            return null;
          }
          if (e.tagName === 'IMG') {
            var s2 = e.currentSrc || e.src || '';
            if (s2 && isBiliImg(s2)) { return { el: e, src: s2 }; }
            continue;
          }
          var bg2 = '';
          try { bg2 = getComputedStyle(e).backgroundImage || ''; } catch (eBg2) {}
          var m2 = /url\(\s*["']?(.*?)["']?\s*\)/.exec(bg2);
          if (m2 && m2[1] && m2[1].indexOf('data:') !== 0 && isBiliImg(m2[1])) {
            return { el: e, src: m2[1] };
          }
        } catch (eP) {}
      }
      return null;
    }

    function fullscreenImageUrl() {
      try {
        var g = galleryImageUrl();
        if (g) { return g; }
        var vw = window.innerWidth || 0;
        var vh = window.innerHeight || 0;
        if (vw <= 0 || vh <= 0) { return ''; }
        if (document.visibilityState && document.visibilityState !== 'visible') { return ''; }
        var cand = null;
        try {
          var els = document.elementsFromPoint ? document.elementsFromPoint(vw / 2, vh / 2) : [];
          for (var i = 0; i < els.length && !cand; i++) { cand = pickImgFromElement(els[i]); }
        } catch (eEfp) {}
        if (!cand) { return ''; }
        var r = cand.el.getBoundingClientRect();
        if (r.width <= 0 || r.height <= 0) { return ''; }
        // 面积 ≥40% 视口，或单边覆盖 ≥85%（竖图在宽屏上面积占比天然很小）
        var big = (r.width * r.height >= vw * vh * 0.40) ||
          (r.height >= vh * 0.85) || (r.width >= vw * 0.85);
        if (!big) { return ''; }
        var st = null;
        try { st = getComputedStyle(cand.el); } catch (eSt) {}
        if (st && (st.visibility === 'hidden' || st.display === 'none')) { return ''; }
        if (st && parseFloat(st.opacity || '1') < 0.5) { return ''; }
        return cand.src;
      } catch (eFs) {
        return '';
      }
    }

    // 顶层页面 URL：pageUrl() 取的是"被 hook 的 video 所在文档"，直播页/播放页
    // 有时视频在 iframe 里 → 拿到 iframe 地址；反之顶层又可能是 universal.html。
    // 所以下面**两个都算一遍**，取更具体的那个（见 kindRank）。
    function topUrl() {
      try {
        var u = String(location.href || '');
        if (u.length > 0) { return u.slice(0, 300); }
      } catch (eTU) {}
      return pageUrl();
    }

    function kindRank(k) {
      if (k === 'image') { return 6; }
      if (k === 'season' || k === 'live' || k === 'space' || k === 'read' ||
        k === 'search' || k === 'dynamic') { return 5; }
      if (k === 'video') { return 4; }
      return 0;
    }

    // 单个 URL 的类型判定（url 已含 query；hash 只在顶层有效）
    function classifyUrl(url, hash) {
      var q = url + ' ' + hash;
      var kind = 'other';
      var id = '';

      // ① 播放页（player.html）——最优先，其余都是主窗 hash 路由
      if (url.indexOf('player.html') >= 0) {
        kind = 'video';
        var mb = /[?&]bvid=(BV[0-9A-Za-z]{10})/.exec(q);
        if (mb) {
          id = mb[1];
        } else {
          var mb2 = /BV[0-9A-Za-z]{10}/.exec(q);
          if (mb2) { id = mb2[0]; }
        }
      // ② UP主空间
      } else if (hash.indexOf('/page/space') >= 0) {
        kind = 'space';
        var ms = /[?&]mid=(\d+)/.exec(q);
        if (ms) { id = ms[1]; }
      // ③ 番剧 / 影视详情（season-details，或 bangumi 的 ss/ep 链接）
      } else if (hash.indexOf('/page/season-details') >= 0 || url.indexOf('bangumi.bilibili.com') >= 0 ||
        /bangumi\/play\/(?:ss|ep)\d+/.test(q)) {
        kind = 'season';
        var mss = /[?&]season_id=(\d+)/.exec(q);
        if (mss) { id = mss[1]; }
        if (id.length === 0) {
          var mse = /[?&]ep_id=(\d+)/.exec(q);
          if (mse) { id = 'ep' + mse[1]; }
        }
        if (id.length === 0) {
          var msp = /bangumi\/play\/(ss|ep)(\d+)/.exec(q);
          if (msp) { id = (msp[1] === 'ep' ? 'ep' : '') + msp[2]; }
        }
      // ④ 搜索页
      } else if (hash.indexOf('/search') >= 0 || url.indexOf('search.bilibili.com') >= 0) {
        kind = 'search';
        var mk = /[?&]keyword=([^&#\s]+)/.exec(q);
        if (mk) {
          try { id = decodeURIComponent(mk[1]); } catch (eK) { id = mk[1]; }
        }
      // ⑤ 专栏
      } else if (hash.indexOf('/page/read') >= 0 || url.indexOf('read.bilibili.com') >= 0 ||
        /\/read\/cv\d+/.test(q)) {
        kind = 'read';
        var mr = /(?:cvid=|cv=|\/read\/cv|\/cv)(\d+)/.exec(q);
        if (mr) { id = mr[1]; }
      // ⑥ 动态（聚合页无 id 也可分享；详情弹窗拿不到 id，按聚合页处理）
      } else if (hash.indexOf('/page/dynamic') >= 0) {
        kind = 'dynamic';
        var md = /[?&](?:dynamic_id|id)=(\d+)/.exec(q);
        if (md) { id = md[1]; }
      // ⑦ 直播：live.bilibili.com/{desktop|blanc}/<roomId> 与 /<roomId>、?room_id=
      } else if (hash.indexOf('/page/live') >= 0 || url.indexOf('live.bilibili.com') >= 0) {
        kind = 'live';
        var ml = /live\.bilibili\.com\/(?:[A-Za-z0-9_\-]+\/)*(\d+)/.exec(url);
        if (!ml) { ml = /[?&]room_id=(\d+)/.exec(q); }
        if (!ml) { ml = /live\.bilibili\.com\/(?:[A-Za-z0-9_\-]+\/)*(\d+)/.exec(hash); }
        if (ml) { id = ml[1]; }
      // ⑧ 主窗内的视频详情页
      } else if (hash.indexOf('/page/video') >= 0) {
        kind = 'video';
        var mv = /BV[0-9A-Za-z]{10}/.exec(q);
        if (mv) { id = mv[0]; }
      }
      return { kind: kind, id: id };
    }

    function pageKindInfo() {
      var url = topUrl();
      var alt = '';
      try { alt = pageUrl(); } catch (eAlt) {}
      var hash = '';
      try { hash = String(location.hash || ''); } catch (eH) {}
      var main = classifyUrl(url, hash);
      var sub = (alt.length > 0 && alt !== url) ? classifyUrl(alt, '') : { kind: 'other', id: '' };
      var pick = kindRank(main.kind) >= kindRank(sub.kind) ? main : sub;
      var img = fullscreenImageUrl();
      var kind = img ? 'image' : pick.kind;
      return { kind: kind, id: pick.id, img: img, url: url };
    }

    // B2 修复：页面状态必须能分辨"是哪个窗口"。每次 POST 都带 iid（本窗口唯一），
    // ArkTS 侧按 iid 分桶；再配合 5s 心跳判断窗口是否还活着。
    //
    // 「心跳」= 页面每隔几秒喊一声"我还在"。ArkTS 和网页是两个进程，ArkTS 拿不到
    // "这个网页窗口被关了"的回调（页面里的 iid 是网页自己生成的，ArkTS 对不上号），
    // 所以用"多久没喊话"来反推窗口是否已关。
    //
    // 但干等超时太笨：**关窗瞬间网页自己最清楚**，所以加了快速通道——
    //   点右上角 ×、Ctrl+W、terminateSelf、Alt+F4 …… 都会触发 pagehide/beforeunload，
    //   这里立刻发一条 kind='gone'，ArkTS 收到就把该窗口的页面状态删掉（0 延迟）。
    // 心跳只剩"兜底"作用：进程被强杀/崩溃时不会触发 pagehide，才靠超时兜。
    var lastPageSentAt = 0;

    function postPage(payload, cb) {
      try {
        var body = JSON.stringify(payload);
        var req = http.request({
          host: '127.0.0.1', port: PORT, path: '/share/page', method: 'POST', agent: agent,
          headers: { 'Content-Type': 'application/json', 'Content-Length': byteLen(body) }
        }, function (res) {
          res.resume();
          if (cb) { try { cb(); } catch (eCb) {} }
        });
        req.on('error', function () { if (cb) { try { cb(); } catch (eCb2) {} } });
        req.end(body);
        return true;
      } catch (e) {
        return false;
      }
    }

    function visibilityFlag() {
      try { return (document.visibilityState === 'hidden') ? 1 : 0; } catch (e) { return 0; }
    }

    // feat(share-rect): 窗口几何（**物理像素**），用来把"这一页"对上"被碰的那个窗口"。
    // 背景：碰一碰回调按 windowId 分发，但网页侧拿不到 ArkTS 窗口 id（URL 注入实测无效：
    //   窗口 URL 由 libelectron 内部决定，ArkTS 的 startUri 恒为空，__arkwid 注不进去）。
    //   而几何两边都有：renderer 的 screenX/screenY × dpr ↔ ArkTS 的 windowRect（同为物理像素）。
    // 无装饰窗口（本工程已隐藏系统标题栏）下两者左上角重合，所以可直接比对。
    function winGeom() {
      try {
        var dpr = window.devicePixelRatio || 1;
        var sx = (typeof window.screenX === 'number') ? window.screenX : (window.screenLeft || 0);
        var sy = (typeof window.screenY === 'number') ? window.screenY : (window.screenTop || 0);
        var ow = window.outerWidth || 0;
        var oh = window.outerHeight || 0;
        if (ow <= 0 || oh <= 0) { return null; }
        return {
          sx: Math.round(sx * dpr),
          sy: Math.round(sy * dpr),
          ow: Math.round(ow * dpr),
          oh: Math.round(oh * dpr)
        };
      } catch (e) {
        return null;
      }
    }

    function pageTick() {
      var info = pageKindInfo();
      var geom = winGeom();
      var sig = info.kind + '|' + info.id + '|' + info.img + '|' + info.url + '|' + visibilityFlag() +
        '|' + (geom ? (geom.sx + ',' + geom.sy + ',' + geom.ow + 'x' + geom.oh) : 'nog');
      var now = Date.now();
      var changed = sig !== lastPageSig;
      // 未变化也要每 5s 发一次心跳（窗口存活信号，ArkTS 侧据此兜底判定窗口是否已关）
      if (!changed && (now - lastPageSentAt < 5000)) { return; }
      lastPageSig = sig;
      lastPageSentAt = now;
      postPage({
        iid: IID,
        url: info.url,
        kind: info.kind,
        id: info.id,
        img: info.img,
        title: pageTitle(),
        vis: visibilityFlag(),
        awid: ARK_WID,
        sx: geom ? geom.sx : -1,
        sy: geom ? geom.sy : -1,
        ow: geom ? geom.ow : -1,
        oh: geom ? geom.oh : -1
      });
    }

    // 快速通道：页面要走了 → 立刻告诉 ArkTS"这个 iid 没了"，不用等超时
    var goneSent = false;
    function reportGone() {
      if (goneSent) { return; }
      goneSent = true;
      postPage({ iid: IID, url: topUrl(), kind: 'gone', id: '', img: '', title: '', awid: ARK_WID });
    }
    try { window.addEventListener('pagehide', reportGone); } catch (ePh) {}
    try { window.addEventListener('beforeunload', reportGone); } catch (eBu) {}
    // 最小化/切到后台：立即补报一次（带 vis=1），ArkTS 侧会让它**直接出局**
    // （碰一碰语义 = 碰哪个传哪个，碰不到的窗口不该参与候选）
    try {
      document.addEventListener('visibilitychange', function () {
        lastPageSig = '';
        pageTick();
        // fix(hide-pause v2): 窗口重新可见 = 这一轮"关闭引起的隐藏"结束
        try {
          if (document.visibilityState !== 'hidden') { closePausePending = false; }
        } catch (eCP) {}
        try { pauseOnHidden(); } catch (ePP) {}
      });
    } catch (eVis) {}

    // ---- 启动 ----
    // fix(perf-v10): 定时器合并——原 5 条 setInterval(1s ensureHook / 2s report /
    // 15s diagnose / 1s poll / 2s checkUnread)合并为单一 1s 主循环 + 计数器分频。
    // report 自节流(播放 5s / 暂停 30s / 事件强制), 长轮询自带服务端挂起。
    ensureHook();
    // fix(pad-pause): 启动即问一次设备形态(延迟 800ms 避开桥启动窗口), 6s 再兜一次
    setTimeout(function () { try { fetchDeviceInfo(); } catch (eD0) {} }, 800);
    setTimeout(function () { try { if (!isTabletDevice) { fetchDeviceInfo(); } } catch (eD1) {} }, 6000);
    setTimeout(function () { try { capsProbe(); } catch (eD2) {} }, 3000);   // fix(pad-pause v2)
    var tick = 0;
    setInterval(function () {
      tick += 1;
      try { ensureHook(); } catch (eT1) {}
      try { report(false); } catch (eT2) {}
      try { pauseOnHidden(); } catch (eT8) {}      // fix(pad-pause): 隐藏态兜底暂停
      try { guardTick(); } catch (eT5) {}   // fix(v11): 断流自愈哨兵
      try { guardRecoverTick(); } catch (eT6) {}   // fix(v12): 形态B 起播自愈
      try { pageTick(); } catch (eT7) {}          // feat(share-card): 页面信息上报
      try { warmShowTick(); } catch (eT9) {}      // fix(warm-show v1): 裸播放页误显示自愈
      try { posWatchTick(); } catch (eTA) {}      // fix(guard v16): 位置丢失自动续播
      // fix(quickbar-reap v2, 2026-11-06): goneSent 是一次性标记，可播放窗是 hidden 复用、
      //   页面根本不销毁 —— 第二次关窗起就不再发 kind='gone'，任务栏进度条只能等 12s 心跳超时
      //   （实测 6 次关窗只有第 1 次清掉）。只要页面还可见，就说明这一轮还活着，重新武装。
      try { if (document.visibilityState !== 'hidden') { goneSent = false; } } catch (eRG) {}
      if (tick % 2 === 0) { try { checkUnread(); } catch (eT3) {} }
      if (tick % 15 === 0) { try { diagnoseNow(); } catch (eT4) {} }
    }, 1000);
    // ===== feat(mini-ctrl v2, 2026-11-06): 小窗系统三键跟随播放控件显隐 =====
    // v1 靠"鼠标 3s 无操作"猜控件是否收起 —— 实测收得晚约 2s、出得晚约 1s，跟控件不同步。
    // 播放器自己就在根节点标了状态（player.fe08700c.css 实证）：
    //   .app_player.screen_mini            → 当前是小窗
    //   .app_player--active / --deactive   → 控件显示中 / 已收起（B站自己按 2s 无操作切）
    // 直接观察这个 class，就能与控件完全同步，并且顺手把小窗状态一起报上去。
    try {
      if (isPlayerPageNow()) {
        var ctrlEl = null, ctrlMo = null, ctrlSig = '';
        var ctrlRead = function () {
          try {
            if (!ctrlEl || !ctrlEl.isConnected) { ctrlEl = document.querySelector('.app_player'); }
            if (!ctrlEl) { return; }
            var cl = ctrlEl.classList;
            var mini = cl.contains('screen_mini') ? 1 : 0;
            var v = cl.contains('app_player--deactive') ? 0 : 1;
            var sig = v + ':' + mini;
            if (sig === ctrlSig) { return; }
            ctrlSig = sig;
            try { probe('ctrlvis', 'v=' + v + '&mini=' + mini); } catch (eC) {}
          } catch (eR) {}
        };
        var ctrlBind = function () {
          try {
            if (!ctrlEl || !ctrlEl.isConnected) { ctrlEl = document.querySelector('.app_player'); }
            if (!ctrlEl || !window.MutationObserver) { return; }
            if (ctrlMo) { try { ctrlMo.disconnect(); } catch (eD) {} }
            ctrlMo = new MutationObserver(ctrlRead);
            ctrlMo.observe(ctrlEl, { attributes: true, attributeFilter: ['class'] });
            ctrlSig = '';   // 换了节点就重报一次
            ctrlRead();
          } catch (eB) {}
        };
        ctrlBind();
        setTimeout(ctrlBind, 1200);
        setTimeout(ctrlBind, 3000);
        // 兜底：节点被路由重建时重新挂；顺便每秒对一次账（漏事件也不会长期跑偏）
        setInterval(function () { if (!ctrlMo || !ctrlEl || !ctrlEl.isConnected) { ctrlBind(); } else { ctrlRead(); } }, 1000);
        window.addEventListener('hashchange', function () { ctrlMo = null; ctrlEl = null; setTimeout(ctrlBind, 400); });
      }
    } catch (eMC) {}

    scheduleNextPoll(80);
    // fix(perf-v10.1): 诊断采样启动(临时)——/proc 线程采样 5s 后首采(建基线), 此后每 15s;
    // 媒体能力探测 8s 后一次。
    // 2026-11-05: 临时诊断总开关（华为新版本系统风扇已明显改善，受控 A/B 取消）。
    // 默认关闭，避免每个渲染进程每 15s 同步遍历 /proc 全表；需要复测时改 true，重拼 preload 即可。
    var PERF_DIAG = false;
    if (PERF_DIAG) {
      setTimeout(function () { try { sampleProc(); } catch (eP0) {} }, 5000);
      setInterval(function () { try { sampleProc(); } catch (eP1) {} }, 15000);
      setTimeout(function () { try { mediaCapsProbe(); } catch (eP2) {} }, 8000);
    }

    try {
      window.addEventListener('beforeunload', function () {
        // fix(v3.5): 卸载前暂停视频——防御"关闭播放窗后音频悬挂"
        try { if (hooked && !hooked.paused) { hooked.pause(); } } catch (e13) {}
        probe('unload', '');
      });


    } catch (e) {}

    // ===== fix(blank-diag v1, 2026-11-06): 播放页 / 精选页静默失败取证 =====
    // 现象: 播放页 DOM 只有 51 个节点、从不请求 assets/lib/core.js；精选页空白。
    // 页面自己会把 console 换成空函数，所以只能从 DOM 事件层捞错误；只报前 8 条。
    try {
      (function () {
        var errN = 0, resN = 0;
        var send = function (k, v) { try { probe('perr', k + '=' + v); } catch (eS) {} };
        window.addEventListener('error', function (ev) {
          try {
            var t = ev && ev.target;
            if (t && t !== window && t.tagName) {
              if (resN >= 8) { return; } resN += 1;
              send('res', (t.tagName || '') + ':' + String(t.src || t.href || '').slice(0, 150));
            } else {
              if (errN >= 8) { return; } errN += 1;
              send('err', String((ev && ev.message) || '').slice(0, 160) + '@' +
                String((ev && ev.filename) || '').slice(-40) + ':' + ((ev && ev.lineno) || 0));
            }
          } catch (e1) {}
        }, true);
        window.addEventListener('unhandledrejection', function (ev) {
          try {
            if (errN >= 8) { return; } errN += 1;
            var r = ev && ev.reason;
            send('rej', String((r && (r.message || r)) || '').slice(0, 180));
          } catch (e2) {}
        });
        var snap = function (tag) {
          try {
            var app = document.getElementById('app');
            probe('psnap', tag + '&rs=' + document.readyState + '&app=' + (app ? app.children.length : -1) +
              '&n=' + document.getElementsByTagName('*').length + '&sc=' + document.scripts.length +
              '&href=' + location.href.slice(0, 110));
          } catch (e3) {}
        };
        setTimeout(function () { snap('t4'); }, 4000);
        setTimeout(function () { snap('t10'); }, 10000);
      })();
    } catch (eBD) {}

    // ===== feat(adblock v2, 2026-11-11): 首页推荐流「广告」卡片屏蔽 =====
    // 需求（主人 11-10 / 11-11 截图）：推荐流里混着带「广告」角标的卡片。
    //
    // 🔴 v1 / v1.1 都错了，错法记在这里免得再犯：
    //   v1   拿**线上网页版**的 `.feed-card`/`info--ad` 当判据 → 本版（PC 客户端前端）
    //        这两个类在 asar 里 0 次 / 只在 CSS 里不渲染，等于没装。
    //   v1.1 换成 `stats--adicon`（确实在 isAd 分支渲染），但 **pickHost 找错了容器层级**：
    //        它从标记向上找 `.bili-video-card` 就停了，把**卡片本身**藏了，
    //        外层 `.app_home--video-item`（带 mb_x40 外边距）还在 → 留空白；
    //        而真正的广告卡根是 `.picture-ad-card`，压根没被碰到。
    //
    // ✅ 正确的结构（主人 11-11 给的 Element 面板实拍，一图定案）:
    //   <div class="app_home--video-item col_3 col_sm_1_5 mb_x40">   ← 栅格项 = **要藏的就是它**
    //     <div class="bili-video-card"  data-report="b_xxxx...">     ← 正常视频
    //     <div class="picture-ad-card"  data-v-2a136f62>             ← 广告（独立组件）
    //   </div>
    //   CSS 佐证: `.app_home--video-item{position:relative}` + `.app_home--video-item .bili-video-card__info--tit`
    //            `.picture-ad-card[data-v-2a136f62]{--title-font-size:…--cover-radio:56.25%}`（独立 SFC）
    //   即：**母容器统一是 `.app_home--video-item`，里面要么 video-card、要么 picture-ad-card**。
    //   所以判据只认 `.picture-ad-card`，隐藏目标是它的母容器 —— 两者都不碰视频卡。
    //
    // 为什么 display:none 而不是删节点:
    //   列表是 Vue 渲染的，删节点会让客户端 diff 找不到 vnode（节点被重建 = 广告复活）；
    //   而 `.app_home--video-item` 是栅格项，display:none 后父级自动补位、连 mb_x40 外边距一起消失。
    //
    // 时机: MutationObserver 回调跑在**渲染前**的微任务里 → 不会闪一帧；
    //   另注入一条 :has() CSS，让首屏直出的广告连第一帧都不给（Chromium 105+ 支持）。
    // 自愈: Vue 若按 index 复用元素，'广告位↔正常位'互换会残留旧标记（误藏正常视频）。
    //   每 5s 只校验打过标的少数节点，广告卡没了就还原 —— 成本约等于零。
    // 范围: 只在主窗 index.html 生效（播放窗/内置浏览器不装观察器，避免弹幕 DOM 抖动白扫）。
    // 关闭: localStorage.__bili_adblock_off = '1' 后刷新（留个排障口子）。
    try {
      (function () {
        try {
          if (location.pathname.indexOf('index.html') < 0) { return; }
        } catch (eAB0) { return; }
        // 开关单独 try：file:// 下若 localStorage 被拒（SecurityError），不能连累主功能
        try {
          if (localStorage.getItem('__bili_adblock_off') === '1') { return; }
        } catch (eAB1) {}

        // 判据只认这一个（广告卡独立组件的根，绝不与视频卡重名）
        var AD_SEL = '.picture-ad-card';
        // 母容器：装卡的栅格项。找不到就退化隐藏广告卡本身（宁可留缝，不可漏）。
        var HOST_RE = /(^|\s)app_home--video-item(\s|$)/;
        var ATTR = 'data-bili-ad-hidden';
        var hiddenN = 0, lastRep = 0;

        // 从广告卡向上找母容器（实拍是直接父元素，给 4 层余量）
        var pickHost = function (mark) {
          var el = mark;
          for (var i = 0; i < 4 && el; i++) {
            el = el.parentElement;
            if (!el) { break; }
            var cn = '';
            try { cn = el.getAttribute('class') || ''; } catch (eC) { continue; }
            if (cn && HOST_RE.test(cn)) { return el; }
          }
          return mark;
        };

        var hideHost = function (host) {
          if (!host || !host.style) { return; }
          try {
            if (host.getAttribute(ATTR) === '1') { return; }
            host.setAttribute(ATTR, '1');
            host.style.setProperty('display', 'none', 'important');
            hiddenN += 1;
          } catch (eH) { return; }
          // 上报节流：前 10 张**逐张报**（首屏一屏就能看出命中几张广告），之后 15s 最多一条
          var now = 0;
          try { now = Date.now(); } catch (eT) {}
          if (hiddenN <= 10 || now - lastRep > 15000) {
            lastRep = now;
            try { probe('adblock', 'hidden=' + hiddenN); } catch (eP) {}
          }
        };

        var scan = function (root) {
          if (!root || !root.querySelectorAll) { return; }
          var marks = null;
          try { marks = root.querySelectorAll(AD_SEL); } catch (eS0) { return; }
          // fix(self-match v2): querySelectorAll **不含自身**。Vue 直接插入广告卡节点时
          //   addedNodes 就是 .picture-ad-card 本身，只查后代会漏掉它，这里补一刀。
          try {
            if (root.nodeType === 1 && root.matches && root.matches(AD_SEL)) {
              hideHost(pickHost(root));
            }
          } catch (eSelf) {}
          // 注意：不给广告卡打"已处理"标 —— Vue 复用元素时标记会跟着旧节点跑到新卡片上，
          //   打标会永久漏检。这里每轮重新判定，hideHost 用 ATTR 做幂等。
          for (var i = 0; i < marks.length; i++) {
            hideHost(pickHost(marks[i]));
          }
        };

        // 自愈：被藏过的项若已不含广告卡（元素被复用成正常视频）就还原
        var verify = function () {
          var list = null;
          try { list = document.querySelectorAll('[' + ATTR + '="1"]'); } catch (eV0) { return; }
          for (var i = 0; i < list.length; i++) {
            var h = list[i], stillAd = false;
            try { stillAd = !!h.querySelector(AD_SEL); } catch (eV1) { continue; }
            if (stillAd) { continue; }
            try {
              h.style.removeProperty('display');
              h.removeAttribute(ATTR);
            } catch (eV2) {}
          }
        };

        var boot = function () {
          // :has() 兜底：首帧就藏掉，不必等 observer 回调
          try {
            if (!document.getElementById('__bili_adblock_css')) {
              var st = document.createElement('style');
              st.id = '__bili_adblock_css';
              st.textContent = '.app_home--video-item:has(' + AD_SEL + '),'
                + AD_SEL + '{display:none!important}';
              (document.head || document.documentElement).appendChild(st);
            }
          } catch (eCss) {}
          scan(document.documentElement);
          try {
            var mo = new MutationObserver(function (muts) {
              var pend = [], i = 0, j = 0;
              for (i = 0; i < muts.length; i++) {
                var added = muts[i].addedNodes;
                for (j = 0; j < added.length; j++) {
                  var nd = added[j];
                  if (nd && nd.nodeType === 1) { pend.push(nd); }
                }
              }
              if (pend.length === 0) { return; }
              // 大批量（切 tab / 整屏补货）退化成整页扫一次，避免 N 次 querySelectorAll
              if (pend.length > 40) { scan(document.documentElement); return; }
              for (i = 0; i < pend.length; i++) { scan(pend[i]); }
            });
            mo.observe(document.documentElement, { childList: true, subtree: true });
          } catch (eMO) {}
          try { setInterval(verify, 5000); } catch (eIV) {}
        };

        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', boot, { once: true });
        } else {
          boot();
        }
      })();
    } catch (eAB) {}

    // ===== fix(hide-pause v2): 关闭流程里立即暂停（保留） =====
    // 历史：这块曾经还负责"全屏时先退全屏 + 补一次 forceClose"（close-fullscreen v1/v2）。
    // 2026-11-06 起该职责搬进主进程 close 处理器（fix(close-owner v1)）：先退全屏 → 补发
    // window/leaveFullScreen → 1200ms 看门狗。页面侧只留"关闭即暂停"。
    try {
      (function () {
        var elC = null;
        try { elC = require('electron'); } catch (e0) {}
        if (!elC || !elC.ipcRenderer) { return; }
        var ipc = elC.ipcRenderer;
        ipc.on('window/willClose', function () {
          // fix(hide-pause v1): 关闭流程一开始就暂停。实测视频会在 willClose 之后
          //   0.07s 起播（2026-11-05 17:18:00.788 willClose → 00.878 playing），
          //   等 hideAbility 再暂停就漏出 0.2~1s 声音。
          try {
            if (isPlayerPageNow()) {
              // v2: 标记"这次隐藏是关闭引起的"，后续隐藏期起播才拦（最小化不置位）
              closePausePending = true;
              if (hooked && !hooked.paused) {
                hooked.pause();
                probe('hidepause', 'reason=willClose&pos=' +
                  ((hooked.currentTime || 0).toFixed(1)));
              }
            }
          } catch (eP0) {}
          // fix(close-owner v1, 2026-11-06): 退全屏 + 补发 leaveFullScreen + 补关，全部搬到
          //   主进程 close 处理器（含 1200ms 看门狗）。页面侧不再代劳关窗，避免竞态与重复 forceClose。
        });
      })();
  
    // fix(player-nav v1, 2026-11-06): 裸页不再由页面自我恢复 —— 主进程 createOrFocusPlayerWindow
    //   的复用分支会 loadURL 到目标视频（根治）。原 fix(player-blank v1) 会让"隐藏的预热窗"
    //   自动加载上一个视频（起播 / 占带宽 / 可能漏音），已撤除。

    // ===== feat(winprobe): 窗口操作调用栈探针 (2026-11-06) =====
    // 背景: 11:48:05 播放窗打开 0.6s 后自己被关、11:48:11 又从全屏变浮动窗口。
    //   日志只有 `window/forceClose` 和 `FLOATING(4)`，看不到是谁下的令 ——
    //   index.js 里 BrowserWindow.prototype.close 的 hook 只打 "close window []"（无参、无栈）。
    // 做法: 包一层 ipcRenderer 的 invoke/send/sendSync，命中白名单时把调用栈前 3 帧经
    //   /probe 上报（渲染进程的 console 不进 hilog：全库 CONSOLE=0 实测）。
    // 开销: 只在通道名命中时才算栈，正常路径零成本；白名单外一律直通。
    try {
      (function () {
        var elecW = null;
        try { elecW = require('electron'); } catch (eW0) {}
        if (!elecW || !elecW.ipcRenderer) { return; }
        var ipcW = elecW.ipcRenderer;
        var WATCH = {
          'window/forceClose': 1,
          'window/catchClose': 1,
          'window/setFullScreen': 1,
          'window/closeWindow': 1,
          'window/setPlayerVideoSize': 1,
          'window/playerWindowMiniChange': 1
        };
        var stackOf = function () {
          try {
            var arr = String(new Error().stack || '').split('\n');
            var out = [];
            for (var i = 2; i < arr.length && out.length < 3; i++) {
              var t = arr[i].trim();
              if (t.length > 0) { out.push(t.replace(/^at\s+/, '')); }
            }
            // probe 只替换非 ASCII，& 和 = 会破坏查询串，这里先压掉
            return out.join(' << ').replace(/&/g, ',').replace(/=/g, ':');
          } catch (eS) { return 'nostack'; }
        };
        var wrapW = function (name) {
          var orig = ipcW[name];
          if (typeof orig !== 'function') { return; }
          ipcW[name] = function () {
            try {
              var ch = arguments.length > 0 ? String(arguments[0]) : '';
              if (WATCH[ch] === 1) {
                probe('winop', 'op=' + name + '&ch=' + ch + '&stk=' + stackOf());
              }
              // feat(quickbar-reap-v2): `window/forceClose` 是**真正要关窗**的信号
              // （catchClose 不算：打开播放窗时它也会被调，实测 12:05 / 14:5x 都有）。
              // 关播放窗时 libelectron 直接销毁 webview、pagehide 不触发，所以只能在这里补一枪，
              // 让 ArkTS 立刻把任务栏进度条收掉（主人要求"关闭后立刻回收"）。
              if (ch === 'window/forceClose') {
                try { reportGone(); } catch (eG) {}
              }
            } catch (eCall) {}
            return orig.apply(ipcW, arguments);
          };
        };
        wrapW('invoke');
        wrapW('send');
        wrapW('sendSync');
      })();
    } catch (eWinProbe) {}
  } catch (eCF) {}

    // ===== fix(fs-exit v1, 2026-11-28): 退出网页全屏 → 主动还原窗口（顽疾） =====
    // 现象：播放页双击退出全屏后，网页层确实不是全屏形态了，但窗口仍停在整屏尺寸不缩小
    //   （主人长期反馈；2026-11-04 日志同一现象：只退网页层、无人退窗口）。
    // 根因：B 站播放器用 HTML5 Fullscreen API（render/assets/lib/core.js 的
    //   requestFullscreen/exitFullscreen），移植层把网页全屏实现成"窗口 FULL_SCREEN"，
    //   而退出链路里没有任何一方调用 AppWindow.SetFullscreen(false)。
    // 做法：渲染进程监听 fullscreenchange，退出瞬间显式 invoke('window/setFullScreen', false)，
    //   链：主进程 win.setFullScreen(false) → ArkTS AppWindow.SetFullscreen(false) → recover()。
    //   另在 400ms / 1200ms 回读 window/isFullScreen 上报 probe(fsexit&tag=…)，下份日志可判定。
    // 边界：只处理"网页层全屏"进出，不动 CSS 网页全屏（不触发 fullscreenchange）。
    try {
      (function () {
        var elFs = null;
        try { elFs = require('electron'); } catch (eFs0) {}
        if (!elFs || !elFs.ipcRenderer) { return; }
        var ipcFs = elFs.ipcRenderer;
        var fsNow = function () {
          try {
            return !!(document.fullscreenElement || document.webkitFullscreenElement);
          } catch (eQ) { return false; }
        };
        var lastFs = fsNow();
        var fsTimer = 0;
        var fsReport = function (tag) {
          var winFs = 'err';
          try { winFs = ipcFs.sendSync('window/isFullScreen') ? '1' : '0'; } catch (eR) { winFs = 'err'; }
          probe('fsexit', 'tag=' + tag + '&page=' + (fsNow() ? '1' : '0') + '&win=' + winFs);
        };
        var onFsChange = function () {
          var cur = fsNow();
          if (cur === lastFs) { return; }
          lastFs = cur;
          if (cur) {
            fsReport('enter');
            return;
          }
          fsReport('exit');
          try { ipcFs.invoke('window/setFullScreen', false); } catch (eI0) {}
          if (fsTimer) { clearTimeout(fsTimer); }
          fsTimer = setTimeout(function () { fsTimer = 0; fsReport('after400'); }, 400);
          setTimeout(function () { fsReport('after1200'); }, 1200);
        };
        try {
          document.addEventListener('fullscreenchange', onFsChange, true);
          document.addEventListener('webkitfullscreenchange', onFsChange, true);
        } catch (eAdd) {}
      })();
    } catch (eFsExit) {}
    // ===== fix(warm-show v1, 2026-12-03): 预热播放窗「裸页误显示」自愈 =====
    // 现象（2026-12-03 主人报）：从系统托盘恢复应用时先蹦出一个白屏播放窗，随后主窗才出来。
    // 取证（logs/export-20261203-160058，事后抓取，应用行 214 条）：
    //   ① 该窗口就是播放窗：pfsnap/diag 的 id=5otv4e.l7iy，href=player.html?isWindowNewOpen=true；
    //   ② 页面是"裸页"：t10 快照 rs=complete/n=527/sc=11 但 title=undefined，diag video=0
    //      → Vue 已挂载、无任何播放参数（这是客户端 createOrFocusPlayerWindow(false) 预热窗的正常形态）；
    //   ③ 页面加载完成 ~10s 后窗口才被显示（16:00:06.531 t10 快照 ↔ 16:00:06.670 WINDOW_SHOWN），
    //      且整份日志没有一条 ArkTS `showAbility success`/`showWindow` —— 不是我们的 show 路径，
    //      是系统恢复会话时把"留着预热"的隐藏播放窗直接端了出来；
    //   ④ 与之对照：主窗 16:00:09 显示、页面同刻重新加载（found/hooked 10.43）→ 主窗才是正常的。
    // 结论：裸页被系统显示 = 白屏播放窗。裸页本身无害（正常应一直隐藏），所以修复只做一件事：
    //   一旦发现「播放页裸页 + 窗口可见」，就按用户点 X 的同一路径关窗（window/forceClose →
    //   close-owner v3 → hideAbility），把窗口藏回去并留 probe 取证。
    // 判据收得极窄，正常看视频不受影响：
    //   ① 只认 player.html 且 URL 上没有任何播放参数（bvid/type/aid/mediaList…）；
    //   ② 从未收到 events/playerParamsChange（= 客户端从没要求这个页面播视频）；
    //   ③ 没有任何带 src 的 <video>；
    //   ④ 页面已存在 >5s（排除刚创建、参数还在路上的正常打开）；
    //   ⑤ 连续 2 个 tick（≈2s）都满足"窗口真可见"，用 window/isVisible 同步问主进程；
    //   ⑥ 单窗模式（播放器嵌在主窗里）整个跳过。
    // 误伤防护：打开视频时客户端一定先下发 events/playerParamsChange（参数先于 show），
    //   收到即永久放弃本页自愈；每次自愈后有 30s 冷却，防系统反复恢复导致抖。
    var wsIpc = null;
    try { wsIpc = require('electron'); } catch (eWs0) { wsIpc = null; }
    var wsBornAt = Date.now();
    var wsGotParams = false;
    var wsVisTicks = 0;
    var wsWasVisible = false;
    // fix(guard v15, 2026-12-07): 上限 5 → 20，轮询间隔 1s → 3s。
    // 病根（12-07 10:41 现场）：裸页创建于 10:41:18.67，但窗口直到 10:41:25 才 WINDOW_SHOWN，
    //   而 isVisible 全程只被问了 1 次 —— 1s×5 次预算在窗口可见前就耗光了，自愈从未开火。
    // 改法：给足 60s 窗口（20 次 × 3s），覆盖"创建后隔几秒才显示"这种托盘重启形态。
    var wsProbeLeft = 0;
    var wsSingleMode = null;      // null=未知 / true=单窗模式 / false=多窗
    var wsSinglePending = false;
    var wsFiredAt = 0;
    var wsLastProbeAt = 0;
    var wsBareUrl = false;
    try {
      wsBareUrl = /\/player\.html/.test(String(location.href)) &&
        !/[?&](bvid|aid|type|seasonId|epId|mediaList)=/.test(String(location.search || ''));
    } catch (eWs1) { wsBareUrl = false; }
    try {
      if (wsIpc && wsIpc.ipcRenderer && wsIpc.ipcRenderer.on) {
        wsIpc.ipcRenderer.on('events/playerParamsChange', function () { wsGotParams = true; });
      }
    } catch (eWs2) {}
    function wsHasVideoSrc() {
      try {
        var vs = document.querySelectorAll('video');
        for (var i = 0; i < vs.length; i++) {
          if (vs[i].currentSrc || vs[i].src) { return true; }
        }
      } catch (eWs3) {}
      return false;
    }
    function wsAskSingleMode() {
      if (wsSinglePending) { return; }
      wsSinglePending = true;
      try {
        var p = wsIpc.ipcRenderer.invoke('config/getWindowModeInfo');
        if (p && typeof p.then === 'function') {
          p.then(function (r) {
            wsSingleMode = !!(r && String(r.mode) === 'single');
            wsSinglePending = false;
          }).catch(function () { wsSingleMode = false; wsSinglePending = false; });
          return;
        }
      } catch (eWs4) {}
      wsSingleMode = false;
      wsSinglePending = false;
    }
    function wsFireWarmShow(reason) {
      wsFiredAt = Date.now();
      wsVisTicks = 0;
      wsProbeLeft = 0;
      var n = -1, sc = -1, q = '';
      try { n = document.getElementsByTagName('*').length; } catch (eWs5) {}
      try { sc = document.scripts.length; } catch (eWs6) {}
      try { q = String(location.search || ''); } catch (eWs7) {}
      try {
        probe('warmshow', 'hide=1&why=' + reason + '&age=' +
          Math.round((wsFiredAt - wsBornAt) / 1000) + 's&n=' + n + '&sc=' + sc +
          '&q=' + encodeURIComponent(q.slice(0, 60)));
      } catch (eWs8) {}
      setTimeout(function () {
        try { wsIpc.ipcRenderer.invoke('window/forceClose'); } catch (eWs9) {}
      }, 150);
    }
    function warmShowTick() {
      try {
        if (!wsIpc || !wsIpc.ipcRenderer || wsGotParams || !wsBareUrl) { return; }
        if (!isPlayerPageNow()) { return; }
        if (Date.now() - wsBornAt < 5000) { return; }
        // ① 免费判据：页面自身可见性。隐藏期一律不探测（hideAbility 会让页面 visibility 变 hidden）。
        var vis = '';
        try { vis = String(document.visibilityState || ''); } catch (eWsA) {}
        if (vis === 'hidden') { wsWasVisible = false; wsVisTicks = 0; return; }
        // ② 只有"不可见 → 可见"跳变才开一次探测预算（上限 5 次 sendSync，防隐藏期空转）。
        if (!wsWasVisible) { wsWasVisible = true; wsVisTicks = 0; wsProbeLeft = 20; }
        if (wsFiredAt && Date.now() - wsFiredAt < 30000) { return; }
        if (wsHasVideoSrc()) { wsVisTicks = 0; return; }
        if (wsSingleMode === null) { wsAskSingleMode(); return; }
        if (wsSingleMode) { return; }
        if (wsProbeLeft <= 0) { return; }
        if (Date.now() - wsLastProbeAt < 3000) { return; }
        wsLastProbeAt = Date.now();
        wsProbeLeft -= 1;
        // ③ 权威判据：窗口是否真的可见（主进程 getSenderWindow().isVisible()）。
        var winVis = false;
        try { winVis = !!wsIpc.ipcRenderer.sendSync('window/isVisible'); } catch (eWsB) {
          winVis = (vis === 'visible');
        }
        if (!winVis) { wsVisTicks = 0; return; }
        // fix(guard v15, 2026-12-07): 连续 2 次 → 1 次。
        // 病根：托盘重启时裸页创建(10:41:18) 与窗口显示(10:41:25) 相隔 7 秒，
        //   原"连续 2 次确认"要在 1s 预算内凑齐，实际凑不齐 → 自愈从不触发。
        // 安全性由「isVisible 为真 + 无 video src + 从未收到带参 params + 页面>5s」共同保证。
        wsVisTicks += 1;
        wsFireWarmShow('visible');
      } catch (eWsC) {}
    }

    // ===== fix(guard v16, 2026-12-08): 位置丢失自动续播 =====
    // 现场（export-20261208-120732，22:28）：
    //   音频渲染器崩坏（`PumpSamples failed, callback_ is nullptr` + `ohos audio render error`）
    //   → 同一视频 pos 从 551.766 直接归零到 0，停在 0.048 长达 31 秒无人接管。
    //   整份日志 56 次音频错误，2 次真实位置丢失；而 guard 的 nudge/reload 判据完全不覆盖这条路。
    // 对照：另一份日志里 guard 主动重载后 `seek_restore=1315.4` 3 秒恢复 → 断点续播机制本身有效。
    // ⇒ 本补丁：把"位置突然掉到开头"这个事件也接上同一套断点恢复。
    var pwLastGoodPos = 0;      // 最近一次健康位置（>5s 且在推进）
    var pwLastGoodAt = 0;
    var pwLastSrc = '';
    var pwLastPos = 0;
    var pwSeekedAt = 0;         // 用户拖动时间戳（排除"用户自己跳回开头"）
    var pwLastInputAt = 0;
    var pwFixCount = 0;         // 本视频已救次数（每视频上限 3）
    var pwLastFixAt = 0;        // 上次救的时刻（间隔 >=2s）
    var pwFixed = 0;            // 统计：累计救回次数（用于 probe）

    try {
      ['keydown', 'mousedown', 'touchstart', 'wheel'].forEach(function (ev) {
        document.addEventListener(ev, function () { pwLastInputAt = Date.now(); },
          { passive: true, capture: true });
      });
    } catch (ePWI) {}

    function pwOnSeeked() {
      try { pwSeekedAt = Date.now(); } catch (e0) {}
      // 用户主动 seek 到别处（含回开头）→ 重置健康位置基线，不救
      try {
        var v = hooked;
        if (v && (v.currentTime || 0) < 2) {
          pwLastGoodPos = 0; pwLastGoodAt = 0;
        }
      } catch (e1) {}
    }

    function posWatchTick() {
      try {
        var v = hooked;
        if (!v || guardReloading) { return; }
        var now = Date.now();
        var pos = 0, paused = true, src = '';
        try {
          pos = v.currentTime || 0;
          paused = !!(v.paused || v.ended);
          src = v.currentSrc || v.src || '';
        } catch (e2) { return; }

        // 换视频：重置全部基线（换源不算位置丢失）
        if (src !== pwLastSrc) {
          pwLastSrc = src;
          pwLastGoodPos = 0; pwLastGoodAt = 0;
          pwLastPos = 0; pwFixCount = 0; pwLastFixAt = 0;
          return;
        }

        // ① 维护"健康位置"：在推进 且 >5s，才值得记
        if (!paused && pos > 5 && pos > pwLastPos - 0.5) {
          pwLastGoodPos = pos;
          pwLastGoodAt = now;
        }

        // ② 检测"位置突然掉到开头"
        var dropped = (pwLastPos > 30) && (pos < 2);
        var hasGood = (pwLastGoodPos > 30) && (pwLastGoodAt > 0) &&
                      (now - pwLastGoodAt < 120000);   // 2 分钟内的健康位置才用

        if (dropped && hasGood) {
          // ③ 排除用户主动 seek / 刚有输入
          var userSeeked = (now - pwSeekedAt < 3000);
          var userInput = (now - pwLastInputAt < 3000);
          if (!userSeeked && !userInput &&
              pwFixCount < 3 && (now - pwLastFixAt) > 2000) {
            pwFixCount += 1;
            pwLastFixAt = now;
            pwFixed += 1;
            var target = pwLastGoodPos;
            try { v.currentTime = target; } catch (e3) {}
            try {
              probe('guard', 'posfix=1&from=' + pwLastPos.toFixed(1) +
                '&to=' + target.toFixed(1) + '&n=' + pwFixCount);
            } catch (e4) {}
            // 恢复后要求重新播（音频崩可能连带把 paused 置真）
            if (paused) {
              try {
                var pr = v.play();
                if (pr && typeof pr.catch === 'function') { pr.catch(function () {}); }
              } catch (e5) {}
            }
            pwLastPos = pos;
            return;
          }
        }

        // ④ 首次运行 / 归零后重建基线
        if (pos >= 0) { pwLastPos = pos; }
      } catch (e6) {}
    }

    // seeked 事件绑定：挂到全局 hooked 变化上（hook() 里已绑定其它事件，这里独立挂）
    try {
      document.addEventListener('seeked', pwOnSeeked, true);
    } catch (ePWSeek) {}

  } catch (e) {
    try { console.warn('[media-bridge] init failed', e); } catch (e2) {}
  }
})();
