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

## 二、版本对照（🔴 2026-12-06 更新：我们落后一代）

| 上游版本 | 发布日期 | 前端版本 | 我们 | 备注 |
|---|---|---|---|---|
| v1.20.0-1 | 2026-11-01 | 1.20.0.5175 | ✅ 曾用（11-05 迁移） | — |
| v1.20.0-2 | 2026-11-05 | 1.20.0.5175 | ⏭ 跳过 | 含 APP_HASH_CODE 修复，已含在 -3 |
| **v1.20.0-3** | **2026-11-20** | **1.20.0.5175** | ✅ **当前基线**（11-27 迁移） | — |
| **v1.21.0-1** | **2026-11-27** | **1.21.0.5258** | ❌ **未跟（最新）** | 前端大版本升级 |

> ⚠️ **2026-12-06 发现：v1.21.0-1 已发布 9 天，而当时全部项目文档（HANDOFF / upstream-handoff /
> share/README）都停在 v1.20.0-3，没有任何一处提到 v1.21。** 本文件是第一个记录。
> （README.md / STATUS.md 现已同步提及。）

### v1.21.0-1 具体信息（2026-12-06 现场查证）

| 项 | 值 |
|---|---|
| tag | `v1.21.0-1` |
| 发布 commit | `051d2ec0b66eea37554fa752241f8a1f2c010ae5` |
| 发布时间 | 2026-11-27 19:38（本地）/ 11:38 UTC |
| 纯 asar 包 | `bilibili-asar-v1.21.0-1.tar.gz` · 62,570,316 B |
| sha256 | `1084adb4308fab2fe0e5181b918e40a9539a6c53055a2df6f3f8fee3828390bf` |
| 相对 v1.20.0-3 的 commit 数 | **4 个** |

### v1.20.0-3 → v1.21.0-1 的全部 4 个 commit

| commit | 时间 | message | 影响 |
|---|---|---|---|
| `6e82dc0d` | 11-27 13:46 | `update: bilibili to v1.21.0.5252` | **前端升级**（进 asar） |
| `cde17105` | 11-27 18:44 | `fix: e2e` | 测试，不进包 |
| `9cf910de` | 11-27 18:48 | `update: bilibili to v1.21.0.5258` | **前端再升一次**（进 asar） |
| `051d2ec0` | 11-27 19:15 | `chore: 移除icursor-tool` | 移除光标工具，不进 asar |

**CHANGELOG 原文**：
```
# v1.21.0-1 / 2026-11-27
- bilibili: update to v1.21.0.5258
- chore: 移除icursor-tool
```

### ⚠️ 迁移风险预判（**尚未验证，下一轮只读预演确认**）

1. **前端大版本升级**：1.20.0.5175 → 1.21.0.5258，**渲染层 hash 名全部会变**
   （`index.<hash>.js` / `player.<hash>.js/css`）——好消息是 `verify_patches.py` 从 HTML 反查，
   不用手改；坏消息是 3 个 render 补丁要重落锚点。
2. **`main/app.js` 混淆变量名变了**：上游自己的 `tools/fix-other.sh` 里，检测锚点从
   `if (!k9` 改成 `if (!mn`（`sed -i 's#if (!k9#if(false\&\&!k9#' → `if (!mn`）。
   ⇒ 我们 `main/app.js` 里的补丁锚点（A1 下载路径 / A3 getAllWindows / A5 getCommonWebPreference
   等）**大概率要重新定位**。
3. **icursor-tool 被移除**：我们 `resfile/resources/cursor-tool` 有 1.6MB 的二进制。若上游包不再带，
   `main/app.js` 里若引用它可能报错——需在预演时 grep 确认。
4. **`package.json` 版本号不一致的历史遗留**：-3 时上游误写 1.20.0-2，asar 自报 -2。
   v1.21 是否修正需预演确认（只影响我们判断，不影响功能）。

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

1. **何时迁 v1.21.0-1？** 现在有 3 个"待验"和 1 个"在验"的补丁堆在队列里，
   迁移会重落全部 7 个文件，**建议先把现有待验项清干净再迁**（否则出问题分不清是迁移还是补丁）。
2. **迁移后版本号怎么办？** 铁律：只有主人能下令改。当前 `1.20.0.2101`，
   前三段跟上游，若迁到 1.21 则应为 `1.21.0.2101`。
3. **上游后续是否频繁迭代？** v1.20 → v1.21 间隔不到一个月，若节奏维持，
   需要考虑"轻量跟法"（只跟 asar 里真正跑的部分）而不是每次全量重落。
