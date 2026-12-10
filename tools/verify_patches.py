#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""verify_patches.py — asar 补丁锚点自检（只读，不改任何文件）

为什么有这个工具（2026-11-05 教训）：
    1.20 迁移时只按「有 fix/feat 标记的补丁」挑着迁，漏了 5 处**无标记暗补丁**
    （app/getTheme、A3 getAllWindows、window/sendKey、debug/openUrl、renderLimit），
    由主人复核才发现。根因是「没有一次可重复的全量断言」。
    本工具把全部补丁锚点（2026-11-27 为 45 条 + 4 条构建链）固化成断言，迁移前后各跑一次，缺一项就非零退出。

用法：
    python3 tools/verify_patches.py                      # 校验当前构建源 asar
    python3 tools/verify_patches.py --expect-md5 e1b59324 # 顺便核对基线 md5 前 8 位
    python3 tools/verify_patches.py --asar /tmp/x.asar   # 校验别的包（如刚重建的）
    python3 tools/verify_patches.py --base <上游原始 asar> # 额外比对「只有 7 个文件不同」
    python3 tools/verify_patches.py --quiet              # 只打失败项 + 汇总

退出码：0 = 全过；1 = 有锚点缺失/校验失败；2 = asar 无法解析

设计原则（重要）：
    · **只读**：只 parse/read，绝不写 asar、绝不改磁盘副本。
    · **不绑死混淆名**：render 资产的 hash 文件名每次上游发版都会变，
      所以从 render/index.html、render/player.html 的 <script>/<link> 反查真实文件名。
    · **失败要能定位**：每项打印「文件 + 命中次数 + 期望」，缺了就直说缺哪个。
"""

import argparse
import hashlib
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import patch_asar as pa  # noqa: E402  复用已验证的 asar 解析实现

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(PROJECT, 'codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources')
DEFAULT_ASAR = os.path.join(RES, 'app.asar')
PRELOAD_HEADER = os.path.join(PROJECT, 'tools/preload_header.bin')
SNIPPET = os.path.join(RES, 'app/main/assets/media-bridge-snippet.js')


class Asar:
    def __init__(self, path):
        self.path = path
        self.raw, self.header, self.data_start = pa.parse_asar(path)
        self.files = {p.lstrip('/'): n for p, n in pa.collect_files(self.header)}
        self._cache = {}

    def md5(self):
        return hashlib.md5(self.raw).hexdigest()

    def text(self, inner):
        if inner not in self._cache:
            n = self.files[inner]
            off, size = int(n['offset']), int(n['size'])
            self._cache[inner] = self.raw[self.data_start + off:self.data_start + off + size]
        return self._cache[inner].decode('utf-8', 'replace')

    def raw_of(self, inner):
        self.text(inner)  # 填充缓存（同一份 bytes）
        n = self.files[inner]
        off, size = int(n['offset']), int(n['size'])
        return self.raw[self.data_start + off:self.data_start + off + size]

    def discover(self):
        """从 html 反查当前版本的 render 资产真名（上游发版 hash 会变）。"""
        found = {'index_chunk': None, 'player_js': None, 'player_css': None}
        try:
            html = self.text('render/index.html')
            for m in re.finditer(r'src="[^"]*?(assets/index\.[0-9a-f]+\.js)"', html):
                found['index_chunk'] = 'render/' + m.group(1)
                break
        except KeyError:
            pass
        try:
            ph = self.text('render/player.html')
            for m in re.finditer(r'src="[^"]*?(assets/player\.[0-9a-f]+\.js)"', ph):
                found['player_js'] = 'render/' + m.group(1)
                break
            for m in re.finditer(r'href="[^"]*?(assets/player\.[0-9a-f]+\.css)"', ph):
                found['player_css'] = 'render/' + m.group(1)
                break
        except KeyError:
            pass
        # 兜底：若 html 没解析到，扫目录取最大的同名资产
        if not found['index_chunk'] or not found['player_js'] or not found['player_css']:
            cands = sorted((p for p in self.files if p.startswith('render/assets/')),
                           key=lambda p: -int(self.files[p]['size']))
            for p in cands:
                base = p.rsplit('/', 1)[-1]
                if base.startswith('index.') and base.endswith('.js') and not found['index_chunk']:
                    found['index_chunk'] = p
                elif base.startswith('player.') and base.endswith('.js') and not found['player_js']:
                    found['player_js'] = p
                elif base.startswith('player.') and base.endswith('.css') and not found['player_css']:
                    found['player_css'] = p
        return found


def build_spec(asar):
    """返回 [(分组, 名称, 文件, 断言函数, 说明)]。断言函数返回 (ok, 实际描述)。"""
    assets = asar.discover()
    f_app = 'main/app.js'
    f_idx = 'index.js'
    f_pre = 'main/assets/bili-preload.js'
    f_html = 'render/index.html'
    f_ich = assets['index_chunk']
    f_pjs = assets['player_js']
    f_css = assets['player_css']

    def cnt(inner, needle):
        def _f():
            if inner is None:
                return False, '资产未定位'
            c = asar.text(inner).count(needle)
            return c > 0, f'{c} 处'
        return _f

    def exact(inner, needle, n):
        def _f():
            if inner is None:
                return False, '资产未定位'
            c = asar.text(inner).count(needle)
            return c == n, f'{c} 处（期望 {n}）'
        return _f

    def regex(inner, pattern, desc):
        def _f():
            if inner is None:
                return False, '资产未定位'
            c = len(re.findall(pattern, asar.text(inner)))
            return c > 0, f'{desc}={c}'
        return _f

    def is_ohos():
        # fix(is-ohos v1, 2026-12-07): 上游兜底 handler 硬编码 IS_LINUX:!0 且不含 IS_OHOS，
        # 渲染层 const {IS_OHOS:mS} = Mr("app/getInitInfo") 恒 undefined ⇒ 上游鸿蒙适配从未生效。
        if f_idx is None:
            return False, '资产未定位'
        t = asar.text(f_idx)
        ok = ('IS_OHOS:!0' in t) and ('platform:"ohos"' in t)
        return ok, ('已注入' if ok else '缺 IS_OHOS:!0 或 platform:"ohos"')

    def no_undefined_sM():
        """禁止在定义作用域之外引用解混淆别名 `sM`。

        2026-12-10 真机日志：
            uncaughtException ReferenceError: sM is not defined
              at N.createOrFocusPlayerWindow (main/app.js:10:142039)
        `sM` 是上游 webpack 解混淆在**某个函数局部**声明的别名（`const sM = f`）。
        我们曾把 `["configService"]["playerWindowReady$"]` 误替换成
        `[sM(620, "jx(6")]`，而那时已经跨出了声明它的函数 ⇒ 播放窗创建抛异常 ⇒ 视频页白屏。

        判据：每一处 `sM(`，其与最近一处 `const sM = f` 之间**不得跨函数边界**。
        函数边界用 `}async [` / `}[` / `}["` 这类成员方法分隔符判定。
        （实测：坏包 2 处跨界，修好后 0 处。）
        """
        if f_app is None:
            return False, '资产未定位'
        t = asar.text(f_app)
        total = 0
        bad = 0
        for m in re.finditer(r'\bsM\(', t):
            total += 1
            i = m.start()
            prev = t.rfind('const sM = f', 0, i)
            if prev < 0:
                bad += 1
                continue
            between = t[prev:i]
            # 跨函数边界标志：出现新的成员方法体起始
            if re.search(r'\}\s*(?:async\s+)?\[', between) or '}async [' in between:
                bad += 1
        return bad == 0, f'sM( 共{total}处，跨作用域={bad}（须为0）'

    def theme_fix():
        """feat(theme-fix)：浅色皮肤全屏/影院模式 letterbox 压黑。
        2026-10-17 主人两次反馈「浅色主题全屏后上下留白露白」。
        2026-12-10 发现：只断言注释标记会被「贴一行注释」骗过，
        实际 5 条 `html.bili_light ... bili_fullscreen ... {background-color:#000!important}`
        规则曾整段丢失而 verify 仍报通过。改为标记 + 规则双判。

        注：这 10 个选择器共用**一个**声明块，所以 `#000!important` 只出现 1 次；
        判据看「bili_light 选择器 + bili_fullscreen 出现次数 + 声明块存在」。
        """
        if f_css is None:
            return False, '资产未定位'
        t = asar.text(f_css)
        has_mark = 'feat(theme-fix' in t
        n_full = t.count('bili_fullscreen')
        n_light_full = len(re.findall(r'html\.bili_light[^{}]*?bili_fullscreen', t, re.S))
        has_decl = 'bpx-player-video-wrap video{background-color:#000!important}' in t
        ok = has_mark and n_full >= 5 and n_light_full >= 5 and has_decl
        return ok, (f'标记={"有" if has_mark else "无"} bili_fullscreen={n_full}（≥5） '
                    f'bili_light选择器={n_light_full}（≥5） 压黑声明={"有" if has_decl else "无"}')

    def theme_fix2():
        """feat(theme-fix2)：非全屏 letterbox 也不许白（只压 video-wrap 与 video 元素）。

        该规则块的选择器是 `html.bili_light .bpx-player-video-wrap video`
        等 5 条，权重判据同 theme_fix。
        """
        if f_css is None:
            return False, '资产未定位'
        t = asar.text(f_css)
        has_mark = 'feat(theme-fix2' in t
        n_wrap = len(re.findall(r'html\.bili_light[^{}]*?bpx-player-video-wrap video', t, re.S))
        ok = has_mark and n_wrap >= 3
        return ok, f'标记={"有" if has_mark else "无"} video-wrap选择器={n_wrap}（期望≥3）'

    def a1():
        """A1：下载路径优先 downloads（downloads 必须在 videos 之前被 try）。

        2026-12-07 v1.21 迁移：上游把初始化改写为
          try { const n = app.getPath("downloads"); ... } catch { try { ... videos ... } }
        旧断言的 `else eX = ...` 形态已不存在，改为「downloads 出现在 videos 之前」的语义判据。
        """
        t = asar.text(f_app)
        p_dl = t.find('getPath"]("downloads")')
        p_vd = t.find('getPath"]("videos")')
        if p_dl < 0:
            return False, '未找到 downloads 判定'
        ok = p_vd < 0 or p_dl < p_vd
        return ok, f'downloads@{p_dl} videos@{p_vd}（期望 downloads 在前）'

    def a5():
        """A5：所有 getCommonWebPreference 调用都挂 (!![])；不得残留无参调用。"""
        t = asar.text(f_app)
        total = t.count('getCommonWebPreference')
        mount = t.count('getCommonWebPreference"](!![])')
        bare = len(re.findall(r'getCommonWebPreference"\]\(\)', t))
        return (bare == 0 and mount > 0), f'总引用={total} 挂载={mount} 残留无参={bare}'

    def app_hash():
        """APP_HASH_CODE：播放器白屏根因（token=undefined）。

        2026-11-27 第一轮由我们 backport（`global.APP_HASH_CODE=require("crypto").randomBytes(16)`）；
        2026-11-27 迁移到上游 v1.20.0-3 后**改由上游实现承担**（`src/inject/common/electron-tool.ts`
        → `initializeGlobalData` 里的 `crypto.randomBytes(16)`），我们的 backport 已按「上游优先」撤除。
        断言语义改为：存在 `global.APP_HASH_CODE = <随机 16 字节>` 赋值（不论 require 还是解构导入）。
        """
        t = asar.text(f_idx)
        total = t.count('APP_HASH_CODE')
        assigned = re.search(
            r'global(?:\["APP_HASH_CODE"\]|\.APP_HASH_CODE)\s*=\s*[^,;]{0,100}randomBytes\(16\)', t)
        ok = assigned is not None
        return ok, (f'APP_HASH_CODE={total} 处，随机赋值={"有(上游实现)" if ok else "无"} '
                    f'（token=undefined 会导致播放器白屏）')

    def gettheme():
        """app/getTheme：必须读 nativeTheme，且支持第二参数（否则播放页主题恒错）。"""
        t = asar.text(f_idx)
        has_native = 'shouldUseDarkColors' in t
        has_param = 'PlayerWindowTheme' in t
        hard = 'r.returnValue="bili_light"' in t
        return (has_native and has_param and not hard), \
            f'nativeTheme={"有" if has_native else "无"} 二参={"有" if has_param else "无"} 硬编码={"有" if hard else "无"}'

    def a3():
        t = asar.text(f_app)
        ok = 'getAllWindows"]().length === 0' in t
        return ok, '含 getAllWindows().length === 0' if ok else '缺兜底判断'

    def renderlimit():
        t = asar.text(f_pjs)
        c = t.count('renderLimit')
        has_slice = 'slice(0,a(renderLimit))' in t or 'slice(0,renderLimit)' in t
        # fix(renderlimit v1, 2026-11-05 bug 线): 加「当前集 index>24 时抬升上限」兜底，
        # 新增 3 处引用（注释 1 + 代码 2）。断言语义由「恰好 5 处」改为
        # 「≥5 处 + 懒渲染切片在 + 兜底标记在」——删掉 renderLimit 仍会红，
        # 但允许合法增量，不必每次改补丁都回来改数字。
        has_fix = 'fix(renderlimit v1)' in t
        # 2026-12-07 v1.21 迁移：上游已移除列表懒渲染（renderLimit 常量与
        # slice(0,renderLimit) 全部消失，改为 videoList 全量渲染），"当前集被切掉"
        # 的根因不复存在。此时只要求「已记录退役标记」即可，不再要求切片存在。
        retired = has_fix and c <= 1 and not has_slice   # c=0：标记注释改措辞后不含该词；c=1：只剩标记
        if retired:
            return True, '已退役（上游移除懒渲染，仅保留标记）'
        ok = c >= 5 and has_slice and has_fix
        return ok, (f'{c} 处（期望≥5），slice={"有" if has_slice else "无"}，'
                    f'兜底={"有" if has_fix else "无"}')

    def winbtn(inner):
        def _f():
            t = asar.text(inner)
            c = t.count('feat(winbtn-v1)')
            return c == 1, f'{c} 处（期望 1）'
        return _f

    def dlnotify_port():
        """dlnotify 分身端口 + keep-alive（fix(dlnotify-port v2)）。

        旧实现 `"port":23333` 硬编码 + `agent:false` 每包新建 TCP：
        分身 N 的 ArkTS 服务在 23333+N*10，旧代码会把分身进度打到主实例（或丢掉）；
        端口现在从 BILI_BRIDGE_PORT_FILE（ArkTS filesDir/bridge_port.txt）读，连接复用共享 Agent。
        """
        t = asar.text(f_app)
        tag = 'fix(dlnotify-port v2' in t
        agent = '"agent":_dnAgent' in t
        portfile = 'BILI_BRIDGE_PORT_FILE' in t
        hard = '"port":23333,"path":"/download/progress"' in t
        ok = tag and agent and portfile and not hard
        return ok, (f'标记={"有" if tag else "无"} keepalive={"有" if agent else "无"} '
                    f'端口文件={"有" if portfile else "无"} 硬编码23333={"有" if hard else "无"}')

    return [
        # ---- 主进程 main/app.js ----
        ('main/app.js', 'A1 下载路径 downloads 优先', f_app, a1, ''),
        # 2026-12-07 v1.21 迁移：A1 改为 downloads→videos 两级回退，两处目录名都要带后缀，故期望 2。
        ('main/app.js', 'A2 下载目录名 ohos', f_app, exact(f_app, 'com.bilibili.ohos_electron', 2), ''),
        ('main/app.js', 'A3 window-all-closed 兜底', f_app, a3, ''),
        ('main/app.js', 'A4 主窗 backgroundColor', f_app, cnt(f_app, 'fix(resize-flash)'), 'resize 白闪'),
        ('main/app.js', 'A5 preload 全量挂载', f_app, a5, ''),
        ('main/app.js', 'dlnotify-v2 下载通知', f_app, cnt(f_app, 'feat(dlnotify-v2)'), ''),
        ('main/app.js', 'dlnotify 分身端口+keepalive', f_app, dlnotify_port, '端口读 bridge_port.txt；共享 Agent 复用 TCP'),
        ('main/app.js', 'mini-stale 冷启动小窗', f_app, cnt(f_app, 'fix(mini-stale v1'),
         '预创建播放窗不沿用遗留 mini 模式（白色小窗根因之一）'),
        # 2026-12-10 退役：fix(player-emit-diag) 是我们插进 createOrFocusPlayerWindow 的诊断代码，
        # 但它内部引用了一个**该作用域不存在的解混淆别名 sM**，导致
        #   uncaughtException ReferenceError: sM is not defined
        #   at createOrFocusPlayerWindow  ⇒ 播放窗创建直接抛异常 ⇒ 视频页白屏。
        # 该 bug 从 a3365fcb 一路带到 4e28bbc6，三版都中招。
        # 已整段删除并恢复上游原样；断言改为「不得再出现裸 sM( 且未定义」的语义判据。
        ('main/app.js', 'player-emit 诊断已退役', f_app, no_undefined_sM,
         '防止 createOrFocusPlayerWindow 里再出现作用域外的 sM'),
        ('main/app.js', '托盘静音音频层', f_app, cnt(f_app, 'fix(tray-mute v2'), '再叠 webContents.setAudioMuted + 命中日志'),
        ('preload', '小窗控件跟随三键', f_pre, cnt(f_pre, 'feat(mini-ctrl v2'), '观察 .app_player 的 active/deactive class，与控件同步'),
        ('preload', '三键占位按官方尺寸对齐', f_pre, cnt(f_pre, 'fix(head-mini-gap v4'), '占位=140vp(3*32+2*12+20)，不再改搜索框'),
        ('preload', '页面错误取证', f_pre, cnt(f_pre, 'fix(blank-diag'), '页面 console 被清空，只能从 error 事件捞'),
        ('preload', 'quickbar goneSent 重新武装', f_pre, cnt(f_pre, 'fix(quickbar-reap v2'), '播放窗 hidden 复用，一次性标记导致第 2 次起不清进度条'),
        ('preload', 'video-loading 灰罩屏蔽', f_pre, cnt(f_pre, 'fix(video-loading-hide v1)'), '切P/起播时整片灰白闪眼；只隐藏视觉层(.app_video--loading)，不动 v-show'),
        # ---- 主入口 index.js ----
        ('index.js', 'tray 过滤「退出应用」', f_idx, regex(f_idx, '退出应用', '命中'), '托盘去重'),
        ('index.js', 'quit-by-close 钩子', f_idx, cnt(f_idx, '_qbc'), ''),
        ('index.js', 'live-mini IPC', f_idx, cnt(f_idx, 'bili/miniToggle'), '备选小窗'),
        ('index.js', 'getTheme 读系统深色', f_idx, gettheme, '决定 splash/播放页判色'),
        ('index.js', 'sendKey 播控按键注入', f_idx, cnt(f_idx, 'window/sendKey'), '上一集/下一集'),
        ('index.js', 'openUrl 诊断通道', f_idx, cnt(f_idx, 'debug/openUrl'), '解码诊断'),
        # 2026-11-27 bug 修复轮：上游根因 backport + 分身端口文件参数
        ('index.js', 'APP_HASH_CODE 上游根因修复', f_idx, app_hash,
         '上游 5dbaed5d：token=undefined 是播放器白屏根因；v1.20.0-3 起由上游实现承担'),
        ('index.js', 'appclone 端口文件参数', f_idx, cnt(f_idx, '--bili-bridge-port-file='),
         'ArkTS filesDir/bridge_port.txt → BILI_BRIDGE_PORT_FILE'),
        ('index.js', 'tray 失效显式告警', f_idx, cnt(f_idx, 'fix(tray-warn v2)'),
         '未命中托盘菜单从 warn 改 error，并检测整体失效'),
        # 2026-12-07 feat(is-ohos v1)：补 app/getInitInfo 的 IS_OHOS 字段。
        # 上游 v1.20 有 5 处、v1.21 有 24 处 IS_OHOS 分支，但兜底 handler 硬编码 Linux
        # 且不含 IS_OHOS，导致渲染层 const {IS_OHOS:mS} 恒为 undefined —— 上游鸿蒙适配从未生效。
        ('index.js', 'IS_OHOS 下发渲染层', f_idx, is_ohos,
         '激活上游 24 处鸿蒙适配（三键/托盘/阴影/CSS）；恒 undefined 时上游全不生效'),
        # ---- preload 媒体桥 ----
        ('preload', 'S2 媒体桥', f_pre, regex(f_pre, r'media/status|biliBridgePc', '桥段'), ''),
        ('preload', 'perf-v10 采样器', f_pre, regex(f_pre, r'fix\(perf-v10', '标记'), ''),
        ('preload', '断流 v11 哨兵', f_pre, regex(f_pre, r'fix\(v11', '标记'), ''),
        ('preload', '断流 v12 自愈', f_pre, regex(f_pre, r'fix\(v12', '标记'), ''),
        # 2026-11-27 卡顿专项：解码器僵死(DequeueOutput failed)时先 seek 轻推, 3s 无效才整页重载
        ('preload', '播放冻结轻推 v11-nudge', f_pre, cnt(f_pre, 'fix(v11-nudge v1)'),
         '4s 触发 seek 微调(重建解码路径); 3s 未推进才 reload; 每视频一次'),
        ('preload', '起播卡死阈值收紧 v12.2', f_pre,
         cnt(f_pre, 'var GB_FROZEN_MS = 6000'), '起播等待 15s→6s(一次 play() 即可恢复)'),
        ('preload', 'share-card 碰一碰', f_pre, regex(f_pre, r'feat\(share-card', '标记'), ''),
        ('preload', 'pad-pause 平板暂停', f_pre, regex(f_pre, r'fix\(pad-pause', '标记'), ''),
        ('preload', 'hide-pause 关闭即暂停', f_pre, cnt(f_pre, 'closePausePending'), '关窗不关声的根治残留'),
        ('main/app.js', 'close-owner 关窗看门狗', f_app, cnt(f_app, 'fix(close-owner v3)'), '主进程接管关窗：播放窗无条件补发 + 主窗按 uncatch 判据 + 每窗去重'),
        # 2026-11-28 顽疾：播放页双击退出全屏只退网页层，窗口停在全屏不缩小
        ('main/app.js', 'fs-exit 退全屏留痕', f_app, cnt(f_app, 'fix(fs-exit v1)'),
         'window/setFullScreen 前后状态留痕 + 400ms 回读（判定移植层是否转发）'),
        ('preload', 'fs-exit 退网页全屏还原窗口', f_pre, cnt(f_pre, 'fix(fs-exit v1,'),
         'fullscreenchange 退出 → invoke window/setFullScreen(false) → ArkTS recover'),
        ('preload', 'fs-exit 取证上报', f_pre, cnt(f_pre, "probe('fsexit'"), 'exit/after400/after1200 三档，page+win 双状态'),
        # 2026-12-03 顽疾：从托盘恢复应用时，系统把"预热"的隐藏播放窗（裸 player.html）直接显示 → 白屏播放窗
        ('preload', 'warm-show 裸播放页误显示自愈', f_pre, cnt(f_pre, 'fix(warm-show v1)'),
         '裸页(无参数/无video/从未收playerParamsChange)被显示 → probe(warmshow) + window/forceClose'),
        ('preload', 'warm-show 参数到达即豁免', f_pre, cnt(f_pre, "ipcRenderer.on('events/playerParamsChange'"),
         '正常开视频必先下发参数；收到即永久放弃本页自愈（防误伤）'),
        ('preload', 'warm-show 单窗模式豁免', f_pre, cnt(f_pre, "invoke('config/getWindowModeInfo')"),
         '单窗模式下播放器嵌在主窗，不能关窗'),
        # 2026-12-05 播放线三缺陷：暂停恢复卡死 / 起播卡加载 / 全屏退出慢一拍
        ('preload', 'guard v13 暂停恢复基线', f_pre, cnt(f_pre, 'fix(guard v13, 2026-12-05): 暂停期'),
         '暂停只锚一次，恢复瞬间基线前移 2s，避免恢复后白等 4s'),
        ('preload', 'guard v13 去 hasFocus 硬门禁', f_pre, cnt(f_pre, 'gbFrozenNeed'),
         '托盘恢复/点稍后再看时播放窗常无焦点，原门禁使 mode=B 全程 0 触发'),
        ('preload', 'guard v13 起播 seek 微调', f_pre, cnt(f_pre, 'gbSeekTo'),
         '起播卡住时单靠 play() 无效，追加极小 seek 强制重取关键帧'),
        # 2026-12-05 全屏退出兜底：ArkTS 通道不可靠时，主进程侧三级复验 + 补发
        ('main/app.js', 'fs-exit v3 三级复验补发', f_app, cnt(f_app, 'fix(fs-exit v3)'),
         '700/1500/2600ms 复验；仍全屏则 setFullScreen(false)/unmaximize/强制还原尺寸'),
        # 2026-12-06 验收发现：guardMaxPos<5 挡死了"起播即卡"场景（36 次恢复里 12 次）
        ('preload', 'guard v14 起播卡顿放行', f_pre, cnt(f_pre, 'fix(guard v14, 2026-12-06)'),
         '起播(pos<5)也救：要求 buffered 覆盖 + rs<=2 + 冻结>=8s，防慢网误伤'),
        # 2026-12-07 验收发现 v14 起播分支"只检查不动作"，控制流仍被主路径挡掉
        ('preload', 'guard v15 起播独立处理路径', f_pre, cnt(f_pre, 'fix(guard v15, 2026-12-07): 起播卡顿走'),
         '起播分支直接 nudge 并 return；nudge 无效 15s 后升级 reload'),
        ('preload', 'guard v15 warm-show 延迟显示', f_pre, cnt(f_pre, 'wsProbeLeft = 20'),
         '托盘重启时裸页创建与显示相隔数秒，探测预算 5→20、间隔 1s→3s'),
        # 2026-12-08 现场：音频渲染器崩坏（PumpSamples callback_ is nullptr）导致 pos 从 551 归零
        ('preload', 'guard v16 位置丢失自动续播', f_pre, cnt(f_pre, 'fix(guard v16, 2026-12-08)'),
         '音频崩致 pos 归零时，3s 内自动恢复到掉之前的健康位置（排除用户 seek/换视频），每视频≤3次'),




        ('main/app.js', 'close-owner 去重句柄', f_app, cnt(f_app, '__closeWd'), '连点只挂一个看门狗'),
        ('main/app.js', 'close-watchdog 暂停兜底', f_app, cnt(f_app, 'fix(close-watchdog-pause)'), '接管前先暂停，防窗关了声还在'),
        ('main/app.js', 'sysfp fork 错误兜底', f_app, cnt(f_app, 'fix(sysfp-fork-err)'), '鸿蒙 fork 必 ENOENT，防 uncaughtException'),
        ('main/app.js', 'metric 空值守卫', f_app, cnt(f_app, 'perf(metric-null-guard)'), 'workingSetSize 空值'),
        ('preload', 'theme-persist 主题持久化', f_pre, regex(f_pre, r'feat\(theme-persist', '标记'), ''),
        # 2026-11-05 主题四 bug：文件/localStorage 双存储竞态 + 1.20 新增 SystemTheme + 三键颜色
        ('preload', 'theme-race 双存储竞态', f_pre, regex(f_pre, r'fix\(theme-race v1\)', '标记'), '写盘重读/路径锁定/优先级'),
        ('preload', 'theme-system SystemTheme', f_pre, cnt(f_pre, "ck === 'SystemTheme'"), '1.20 新增 key'),
        ('preload', 'decor-theme 三键颜色', f_pre, regex(f_pre, r'feat\(decor-theme v1\)', '标记'), '上报给 ArkTS'),
        # ---- render 层 ----
        ('render', 'S1 splash-v4 启动判色', f_html, cnt(f_html, 'fix(splash-v4)'), ''),
        ('render', 'winbtn 主窗按钮顺序', f_ich, winbtn(f_ich), assets['index_chunk'] or ''),
        ('render', 'winbtn 播放窗按钮顺序', f_pjs, winbtn(f_pjs), assets['player_js'] or ''),
        ('render', 'renderLimit 懒渲染', f_pjs, renderlimit, ''),
        # 2026-12-10 加固：原断言只看注释标记 ⇒ 2026-12-10 出包时标记在、CSS 规则全丢，
        # 仍然报 67/67（假绿）。改为「标记 + 真实规则」双判。
        ('render', 'theme-fix 播放页压黑', f_css, theme_fix, '标记 + 5 条 bili_fullscreen 压黑规则'),
        ('render', 'theme-fix2 浅色黑底', f_css, theme_fix2, '标记 + video-wrap 压黑规则'),
    ]


def check_chain(asar):
    """preload 构建链：header 必须是 asar 内 preload 的精确前缀，且 header+snippet 可还原。

    这条是给别人「下次重建 preload」用的安全带：一旦失败，说明有人绕过 snippet 改了
    preload 本体，此时按 README 的流程拼接会**冲掉**那处改动。
    """
    out = []
    if not os.path.exists(PRELOAD_HEADER):
        return [('preload 链', 'header 文件不存在', False, PRELOAD_HEADER)]
    hdr = open(PRELOAD_HEADER, 'rb').read()
    pre = asar.raw_of('main/assets/bili-preload.js')
    out.append(('preload 链', 'header 是 preload 精确前缀', pre[:len(hdr)] == hdr,
                f'header {len(hdr)}B / preload {len(pre)}B'))
    if os.path.exists(SNIPPET):
        snip = open(SNIPPET, 'rb').read()
        ok_tail = pre[len(hdr):] == snip
        out.append(('preload 链', 'snippet == preload 尾部', ok_tail, f'snippet {len(snip)}B'))
        out.append(('preload 链', 'header+snippet 还原 preload', (hdr + snip) == pre, ''))
    else:
        out.append(('preload 链', 'snippet 文件存在', False, SNIPPET))
    disk = os.path.join(RES, 'app/main/assets/bili-preload.js')
    if os.path.exists(disk):
        out.append(('磁盘副本', 'bili-preload.js 与 asar 一致', open(disk, 'rb').read() == pre, ''))
    return out


def compare_base(asar, base_path):
    """与上游原始 asar 比对：应只有 7 个补丁文件不同。"""
    print(f'\n--- 与上游原始包比对 ---\n  base: {base_path}')
    base = Asar(base_path)
    a, b = asar.files, base.files
    only_cur = sorted(set(a) - set(b))
    only_base = sorted(set(b) - set(a))
    changed = []
    for p in set(a) & set(b):
        na, nb = a[p], b[p]
        da = asar.raw[asar.data_start + int(na['offset']): asar.data_start + int(na['offset']) + int(na['size'])]
        db = base.raw[base.data_start + int(nb['offset']): base.data_start + int(nb['offset']) + int(nb['size'])]
        if da != db:
            changed.append(p)
    print(f'  仅当前有 {len(only_cur)}｜仅上游有 {len(only_base)}｜内容变化 {len(changed)}')
    for p in sorted(changed):
        print(f'    Δ {p}')
    for p in only_cur:
        print(f'    + {p}')
    for p in only_base:
        print(f'    - {p}')
    unexpected = [p for p in changed if not is_expected_patch(p)]
    if unexpected:
        print(f'  ⚠️ 非预期变化 {len(unexpected)} 个: {unexpected[:5]}')
        return False
    print('  ✅ 变化文件全部落在补丁白名单内')
    return True


def is_expected_patch(path):
    base = path.rsplit('/', 1)[-1]
    return (path in ('index.js', 'main/app.js', 'main/assets/bili-preload.js', 'render/index.html')
            or (path.startswith('render/assets/index.') and base.endswith('.js'))
            or (path.startswith('render/assets/player.') and (base.endswith('.js') or base.endswith('.css'))))


def main():
    ap = argparse.ArgumentParser(description='asar 补丁锚点自检（只读）')
    ap.add_argument('--asar', default=DEFAULT_ASAR, help='要校验的 asar 路径')
    ap.add_argument('--expect-md5', default=None, help='期望的 md5（可比前 8 位）')
    ap.add_argument('--base', default=None, help='上游原始 asar，用于"只有 N 个文件不同"的比对')
    ap.add_argument('--quiet', action='store_true', help='只显示失败项与汇总')
    args = ap.parse_args()

    if not os.path.exists(args.asar):
        print(f'❌ asar 不存在: {args.asar}')
        return 2
    try:
        asar = Asar(args.asar)
    except Exception as e:
        print(f'❌ asar 解析失败: {e}')
        return 2

    md5 = asar.md5()
    print(f'asar  : {args.asar}')
    print(f'大小  : {len(asar.raw):,}B | 文件 {len(asar.files)} | md5 {md5}')
    md5_ok = True
    if args.expect_md5:
        md5_ok = md5.startswith(args.expect_md5)
        print(f'基线  : {"✅" if md5_ok else "❌"} 期望 {args.expect_md5}（实际 {md5[:8]}）')

    assets = asar.discover()
    if not args.quiet:
        print(f'资产  : index_chunk={assets["index_chunk"]}')
        print(f'        player_js={assets["player_js"]}')
        print(f'        player_css={assets["player_css"]}')

    spec = build_spec(asar)
    print('\n--- 补丁锚点 ---')
    fails = []
    group = None
    for g, name, f, fn, note in spec:
        if g != group and not args.quiet:
            group = g
        try:
            ok, detail = fn()
        except Exception as e:  # 断言本身出错也算失败，不能静默
            ok, detail = False, f'断言异常: {e}'
        if not ok:
            fails.append((g, name, detail, note))
        if not args.quiet or not ok:
            mark = '✅' if ok else '❌'
            extra = f'  ← {note}' if (note and not ok) else ''
            print(f'  {mark} [{g:<12}] {name:<26} {detail}{extra}')

    print('\n--- 构建链 ---')
    chain = check_chain(asar)
    for g, name, ok, detail in chain:
        if not ok:
            fails.append((g, name, detail, ''))
        if not args.quiet or not ok:
            print(f'  {"✅" if ok else "❌"} [{g:<12}] {name:<26} {detail}')

    base_ok = True
    if args.base:
        base_ok = compare_base(asar, args.base)

    total = len(spec) + len(chain)
    print('\n' + '=' * 62)
    if fails or not md5_ok or not base_ok:
        print(f'❌ 未通过：{len(fails)} 项失败' + ('' if md5_ok else ' + md5 不符'))
        for g, name, detail, _ in fails:
            print(f'   - [{g}] {name} → {detail}')
        return 1
    print(f'✅ 全部通过：{total} 项锚点/构建链 + md5')
    return 0


if __name__ == '__main__':
    sys.exit(main())
