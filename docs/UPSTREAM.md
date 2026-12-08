# UPSTREAM · 上游跟进

> **本文件归属：上游跟进对话。** 记录"我们跟到哪个版本、上游又发了什么、下次怎么迁"。
> 基线数字（asar md5 等）**不写在这里**，写在 [STATUS.md](STATUS.md)。
>
> 最后核对：**2026-12-06 14:1x**（现场查 GitHub API）

---

## 一、上游链

```
B 站官方 Windows 客户端前端
   └─ msojocs/bilibili-linux          ← 我们跟这条（活跃）
        └─ 5-Super-Rookie-5/bilibili-electron-HarmonyOS   ← 只取工程壳（停更 27dd60f）
             └─ codes/bilibili-electron-HarmonyOS          ← 我们的工程
```

- 上游仓库：https://github.com/msojocs/bilibili-linux （MIT）
- 我们跟的是**它的 release asar 包**，不是源码——只取 `bilibili-asar-vX.tar.gz`（~60MB），
  免啃 AppImage / deb。
- **直连 GitHub 可用，无需代理**；镜像备用：给 URL 加 `https://ghfast.top/` 前缀。

---

## 一之二、🔴 `libelectron.so` 的真实来源（2026-12-08 补，此前是盲点）

> 这个组件占 HAP 体积的一半、决定了项目的性能天花板，但以前文档只写了「上游壳仓库分发」，
> **没说清它到底谁做的、还在不在维护**。本轮做了二进制实测 + 来源核查，结论如下。

### 它是什么（二进制实测，不是猜）

| 项 | 实测值 | 方法 |
|---|---|---|
| 大小 | 163,343,192 B | `ls -la` |
| `.text` 段 | **126,301,076 B（120.4 MB）** | `readelf -S` |
| 内核版本 | **Chromium 132.0.6834.161** | `strings \| grep 'Chrome/'` |
| Electron 版本串 | **`0.0.0-no-git-tag-found`** | 同上 |
| 动态导出 / 导入 | 1,942 / 1,331 | `nm -D` |
| 依赖鸿蒙 NDK 库 | **33 个** | `readelf -d \| grep NEEDED` |

**结论：这不是「鸿蒙适配薄层」，是一整套自编译的 Electron 运行时**
（Chromium + V8 + Node 全部在里面，还能看到明文的内置 JS bundle）。

`0.0.0-no-git-tag-found` 是 `git describe` 在**没打 tag 的源码树**上生成的 ——
典型症状：某人拿源码编了一份、没发版本、然后就不管了。

### 谁在维护

| 项 | 值 |
|---|---|
| 分发仓库 | `5-Super-Rookie-5/bilibili-electron-HarmonyOS`（GitHub）/ `gitee.com/sunshuyu/bilibili-electron-harmony-os` |
| 维护者 | **sunshuyu**（GitHub id 52561947，个人账号），`1582956180@qq.com` |
| 最后 push | **2026-03-07**（`27dd60f`，"update Bilibili to 1.17.5.4682"） |
| commit 数 | 9（GitHub API）/ 14（Gitee 镜像，含 6 个 tag，最新 `v1.17.5-1`） |
| 状态 | 未归档但实质停更 |
| **`libelectron.so` 在该仓库里** | **134 字节的 Git LFS 指针**（连他自己都是转手分发） |

### ⚠️ 最重要的纠正：**官方/社区那份一直在维护**

以前本项目（包括本文件）隐含一个假设：「libelectron 没人维护，所以只能等上游」。
**这个假设只对了一半** —— 没人维护的是**我们手上这一份**，不是这个技术路线。

| 资源 | 地址 | 状态 |
|---|---|---|
| CPF-Electron（社区主力） | `gitcode.com/CPF-Electron/Electron` | 活跃，MIT，54 提交，有 2027 路线图 |
| OH SIG 官方仓 | `gitcode.com/openharmony-sig/electron` | 71 提交 |
| **Electron 34 鸿蒙化（最稳）** | `zhangqingnan_codeing/Electron_CPF` `v34.0.2-openharmony` | 维护中，**Chromium 132.0.6834** |

**决定性事实（已用 Electron 官方 releases API 核实）**：
`34.5.8` / `34.5.7` … `34.4.1` 全系 `chrome=132.0.6834.210`，`v34.0.2` 的 DEPS 是 `132.0.6834.159`。
**我们这份是 `132.0.6834.161` —— 同一个 Chromium 主版本、同一个 patch 线。**

→ **换运行时不需要跨内核大版本，不需要重测前端。** 详细评估见
[sessions/2026-12-08-libelectron-alternatives.md](sessions/2026-12-08-libelectron-alternatives.md)。

### 预编译包可匿名下载（实测 HTTP 头）

```
curl -sI https://gitcode.com/CPF-Electron/Electron/releases/download/v40.0.1/v40.0.1.20261028.2-release.zip
→ HTTP/1.1 200 OK, Content-Length: 385446137 (367.6 MB), Last-Modified: 2026-10-28
```

不需要华为账号。老资料里「需登录 CodeHub 下载」的说法已过时。

---

## 二、版本对照（🔴 2026-12-06 更新：我们落后一代）

| 上游版本 | 发布日期 | 前端版本 | 我们 | 备注 |
|---|---|---|---|---|
| v1.20.0-1 | 2026-11-01 | 1.20.0.5175 | ✅ 曾用（11-05 迁移） | — |
| v1.20.0-2 | 2026-11-05 | 1.20.0.5175 | ⏭ 跳过 | 含 APP_HASH_CODE 修复，已含在 -3 |
| **v1.20.0-3** | **2026-11-20** | **1.20.0.5175** | ✅ **当前基线**（11-27 迁移） | — |
| v1.21.0-1 | 2026-11-27 | 1.21.0.5258 | ❌ 未跟 | 前端大版本升级 + 移除 icursor-tool |
| **v1.21.0-2** | **2026-12-05** | **1.21.0.5282** | ✅ **已迁移（2026-12-07）** | asar `278f14ef` / 66/66 |

> ⚠️ **2026-12-06 发现：v1.21.0-1 已发布 9 天，而当时全部项目文档（HANDOFF / upstream-handoff /
> share/README）都停在 v1.20.0-3，没有任何一处提到 v1.21。** 本文件是第一个记录。
> （README.md / STATUS.md 现已同步提及。）

### v1.21.0-2 具体信息（2026-12-06 实测校验）

| 项 | 值 |
|---|---|
| tag | **v1.21.0-2**（最新） |
| 发布 commit | `61aa4fabcd7bfa37fade17660c917299c90f936a` |
| 发布时间 | 2026-12-05 16:51（本地）/ 08:51 UTC |
| 纯 asar 包 | `bilibili-asar-v1.21.0-2.tar.gz` · **62,636,765 B** |
| sha256 | `f2f23eb4f8aa975d0c10b135a25aec4ecf9629ebf1072640574d502a5c76bd4e` ✅ 实测一致 |
| 解出 asar | **78,392,599 B** / **7,848 文件**（我们 77,809,685 / 7,839，**+582,914B / +9 文件**） |
| asar 内 package.json | `1.21.0` |
| 相对 v1.20.0-3 的 commit 数 | **5 个** |

### v1.20.0-3 → v1.21.0-2 的全部 5 个 commit

| commit | 时间 | message | 进 asar |
|---|---|---|---|
| `6e82dc0d` | 11-27 13:46 | `update: bilibili to v1.21.0.5252` | ✅ |
| `cde17105` | 11-27 18:44 | `fix: e2e` | ❌ |
| `9cf910de` | 11-27 18:48 | `update: bilibili to v1.21.0.5258` | ✅ |
| `051d2ec0` | 11-27 19:15 | `chore: 移除icursor-tool` | ❌ |
| **`61aa4fab`** | **12-05 16:51** | **`update: bilibili to v1.21.0.5282`** | ✅ |

**CHANGELOG 原文**：
```
# v1.21.0-2 / 2026-12-05
- bilibili: update to v1.21.0.5282

# v1.21.0-1 / 2026-11-27
- bilibili: update to v1.21.0.5258
- chore: 移除icursor-tool
```

---

## 二之二、✅ 迁移已完成（2026-12-07）

> **asar `278f14ef`**（79,226,226B / 7,842 文件）/ verify **66/66** / HAP 317,924,613B
> 版本号 **`1.21.0.2101`**（主人令改）
> 详细交接 → [`sessions/2026-12-07-migration-done.md`](sessions/2026-12-07-migration-done.md)

### 迁移结果速览

| 项 | 结果 |
|---|---|
| 7 个补丁载体 | ✅ 全部重落，**0 丢失** |
| `main/app.js` 16 处 | ✅ 手工逐段（merge3 对该文件失效） |
| preload | 新上游 35,121 + 我方 23,975 + snippet 120,733 = 179,953B |
| 3 个补丁改标记 | `winbtn` / `renderLimit`（上游已实现同款） |
| 新功能 | 旅行足迹地图、页面缩放提示（随上游自动获得） |

---

## 二之三、📋 迁移前评估（2026-12-06，已执行完毕）

> **详细报告 → [`sessions/2026-12-06-upstream-migration-assessment.md`](sessions/2026-12-06-upstream-migration-assessment.md)**
> 本节只放结论速查。

### 结论速查

| 项 | 结论 |
|---|---|
| 可行性 | ✅ **可行**，工作量约 1–2 个工作日 |
| 7 个补丁载体 | 🔴 **全部重编译，无一可沿用** |
| 文件差异 | 新增 88 / 删除 79 / 内容变化 64（共 7,760 个共有文件） |
| 锚点存活 | 🟡 **主体存活**，但 3 处需重做（见下） |
| 新功能 | 2 个：**UP主旅行足迹地图**、**页面缩放提示** |

### 🔴 三个必须重做的地方

| # | 问题 | 说明 |
|---|---|---|
| 1 | **`getCommonWebPreference` 语义被上游改了** | 新版变成 `(U = ![]) => { preload: U ? "bili-preload.js" : 混淆名 }`。**无参调用会拿到错误 preload**，上游没修这个 bug。我们的 A5 补丁仍必须做，但**从 17 处变 14 处（6 处无参）** |
| 2 | **`ico_max_exit.*.js` 消失** | 旧包 1 个，新包 0 个。三键顺序补丁的图标引用要重新定位 |
| 3 | **preload header 结构澄清** | 我们的 header(61,267B) **比新上游 preload(35,121B) 还大**。真实结构 = 上游前 245B + 我们插入的 ~24KB 主题段。✅ **已实测：245B 插入点在新包完全存活** |

### ✅ 已排除的风险

- render hash 全变 → **工具自动反查，不用手改**（实测已识别 `index.2868c994` / `player.85126c77` / `player.23a71ce3`）；
- `index.js` 的 `openExternal` / `loadURL` / `ipcMain` / `app/getTheme` 锚点 **全存活**；
- `main/app.js` 的 `defaultDownloadPath` / `getAllWindows` / `window-all-closed` /
  `getIsQuitByCloseMain` / `window/setFullScreen` / `download/progressChange` **全存活**。

### ⚠️ 迁移前必须由 bug 线核验的 5 个问题

见报告 §7。最关键是 **Q1（preload 选择逻辑）** 与 **Q2（三键图标）**。

---

## 三、追平 SOP（下次照这个做）

### 第 0 步：查有没有新版（每周一次即可）

```bash
curl -s "https://api.github.com/repos/msojocs/bilibili-linux/releases?per_page=5" | head -c 3000
# release notes 恒为空（自动构建），要看变化用 compare：
curl -s "https://api.github.com/repos/msojocs/bilibili-linux/compare/v1.20.0-3...v1.21.0-1"
```

### 第 1 步：下载纯 asar 包

```bash
curl -L -o /tmp/bili-asar-121.tar.gz \
  "https://github.com/msojocs/bilibili-linux/releases/download/v1.21.0-1/bilibili-asar-v1.21.0-1.tar.gz"
sha256sum /tmp/bili-asar-121.tar.gz   # 期望 1084adb4...
mkdir -p .workbuddy/tmp/asar_v1210 && tar -xzf /tmp/bili-asar-121.tar.gz -C .workbuddy/tmp/asar_v1210
```

### 第 2 步：⭐ 只读预演（**不改任何东西**）

```bash
# a) 新原包自己长什么样、补丁锚点还剩几个
python3 -c "import os,runpy,sys; os.chdir('$PWD'); sys.argv=['x','--asar','.workbuddy/tmp/asar_v1210/app/app.asar']; runpy.run_path('tools/verify_patches.py', run_name='__main__')"

# b) 关键：当前构建源 vs 旧上游原包，确认只有 7 个文件不同
python3 -c "import os,runpy,sys; os.chdir('$PWD'); sys.argv=['x','--asar','<当前构建源>','--base','.workbuddy/tmp/asar_1203/app/app.asar']; runpy.run_path('tools/verify_patches.py', run_name='__main__')"
```

**这一步的产出应该是"锚点存活率表"**，比如：

| 补丁文件 | 锚点存活 | 需要重落的部分 |
|---|---|---|
| `index.js` | ?/? | ? |
| `main/app.js` | ?/? | ? |
| preload snippet | ?/? | ? |
| render ×3 | ?/? | hash 名已变，需重定位 |

### 第 3 步：三方合并（不是整包替换，也不是按标记挑）

```bash
# A=旧上游原版  B=我们现在的补丁版  C=新上游原版  →  D=C+补丁
python3 tools/merge3.py <A> <B> <C> <D> <文件名>
# ⚠️ 第 5 个参数 <文件名> 是必填的！tools/README 里只写了 4 个参数，照抄会 unpack 报错
```

工具原理：按 `;{}>` 与换行切伪行（latin-1 无损往返），K=14 上下文，回退 14/10/8/6/4/2，
仅唯一命中才替换，多义/无命中记 MISS 且不动 C。

### 第 4 步：防呆检查（**这一步比合并本身重要**）

```bash
# 空跑自检：C←A，D 必须与 B 逐字节相同
# 逐标记计数：每个补丁标记的出现次数，ours 与 merged 必须相等
# ❌ 不要只看 MISS 数！
```

> **历史教训（2026-11-27）**：MISS 的那个 hunk 里同时装着 `APP_HASH_CODE` 与 `_initBridgePortFile`
> 的定义，整体 MISS → 定义丢了但调用点还在 → 启动 `ReferenceError`，
> **`node --check` 语法合法，抓不到**。只有核对标记出现次数才暴露。

### 第 5 步：重建 asar + 全量自检

```bash
# node --check 所有改过的 JS（先 unset NODE_OPTIONS）
unset NODE_OPTIONS
~/.harmonybrew/bin/node --check <file>   # v26.12.0（旧路径 el1/bundle/.../node 已不存在）
python3 -c "... verify_patches.py --expect-md5 <新md5>"            # 必须全绿
python3 -c "... verify_patches.py --asar <当前构建源> --base <旧原包>"  # 仍只 7 文件不同
# 同步磁盘 app/ 副本
```

### 第 6 步：构建 + 核验 + 装机

```bash
unset NODE_OPTIONS
node /storage/Users/currentUser/.deveco/bin/devecocli build --product default --build-mode debug
python3 -c "... verify_hap.py --expect-md5 <新md5>"
```

### 第 7 步：落地记录

更新 **STATUS.md §一** → **LOGBOOK.md 追加一行** → **本文件 §二 版本表** → `sessions/` 写预演过程。

---

## 四、上游遗留项（**记录，不擅改**）

| 项 | 位置 | 结论（已核实） |
|---|---|---|
| UA 硬编码 `bilibili_pc/1.9.1` | `index.js` 的 `BrowserWindow.prototype.loadURL` 包装 | **上游原样**，不是我们的补丁 → 不动 |
| 启动图全尺寸 PixelMap（3120×2080，理论 ~24MB/次） | `AppWindowAdapter.ets:325-350` | 上游原样，我们只加 catch 降级 → 不碰 |
| `onDestroy` 250×10ms 轮询 | `WebAbility.ets:730-762` | 上游设计 + 我方 `fix(s1)` 只加上限 → 不做 |

---

## 五、上游已经替我们解决/需要重新评估的

| 项 | 状态 |
|---|---|
| `global.APP_HASH_CODE` 缺失导致播放器白屏 | ✅ 上游 v1.20.0-2 修复；我们 v1.20.0-3 迁移时**已撤掉**自己的 `fix(player-core-url)` 绕行 |
| `contentView bounds-changed` 单窗布局同步 | ✅ 上游 v1.20.0-3；与我们的 `fix(boot-smooth)` 15s 几何锁有交集，**需实机回归**（至今无记录） |

---

## 六、待决问题（需要主人拍板）

> **2026-12-06 状态**：评估已完成（[报告](sessions/2026-12-06-upstream-migration-assessment.md)），
> **等 bug 线核验 §7 的 5 个问题**，核验后主人拍板才动手。

1. **何时迁 v1.21.0-2？**
   现在队列里还压着 guard v14 等待验项，迁移会重落全部 7 个文件，
   **建议先把待验项清干净再迁**（否则出问题分不清是迁移还是补丁）。
2. **迁移后版本号怎么办？** 铁律：只有主人能下令改。当前 `1.20.0.2101`，
   前三段跟上游，若迁到 1.21 则应为 `1.21.0.2101`。
3. **两个新功能跟不跟？**
   - **UP主旅行足迹地图**（`travel-trace-map` + 加密的 15KB JS）：未知鸿蒙能否跑（地图/Canvas 类）；
   - **页面缩放提示**（`PageScaleTip`，7.3KB Vue 组件）：纯渲染层，风险低。
   建议：先跟包，实机验证后再决定要不要为它们单独补救。
4. **上游后续是否频繁迭代？** v1.20→v1.21 间隔 15 天，且 12-05 又发了热修（-2）。
   若节奏维持（半个月一版），需要考虑"轻量跟法"（只跟 asar 里真跑的部分）
   而不是每次全量重落 7 个文件。**这可能是更根本的问题。**
