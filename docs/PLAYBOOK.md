# PLAYBOOK · 经验与坑

> **踩过一次就别踩第二次。** 本文件只收"可复用的操作知识"：命令、环境坑、纪律、测量陷阱。
> 不写项目状态（去 [STATUS.md](STATUS.md)），不写单轮过程（去 `sessions/`）。
>
> 最后更新：**2026-12-06**

---

# 一、🔴 红线（违反会毁掉项目）

1. **禁止 `git checkout -- .` / `reset --hard` / `clean -fd`**。
   这个仓库没有别的备份，**ArkTS 两个月的改动只存在于工作区**。要回退就精确 `git checkout <commit> -- <file>`。
2. **`libelectron.so` 不可改**（155.8MB C++ 黑盒）。瓶颈在它就记"需上游配合"，不要尝试逆改。
3. **构建源目录禁止出现 `.bak`**：`patch_asar.py` 的自动备份默认落在 `resources/`，
   **会把两份 asar（155MB）打进 HAP**（曾出现 470MB 的包）。包里 patch 完先把 `app.asar.bak-*` 移走再 build。
4. **版本号只有主人能下令改**。唯一源 `AppScope/app.json5`，`versionName` / `versionCode` 必须同步。
5. **一次只让一条线动 asar**。谁要动先去 `share/README.md` 报「线名 + 目标文件 + 预计改动」。
6. **迁移上游必须做完整 diff**，不能只按 `fix(`/`feat(` 标记挑补丁——
   2026-11-05 因此漏掉 5 处**无标记暗补丁**（`app/getTheme`、A3 `getAllWindows`、`window/sendKey`、
   `debug/openUrl`、`renderLimit`）。
7. **不画蛇添足**：主人没报的问题可能根本不存在。没有日志/代码证据不改；
   只改被证实的错误路径；改完要能说清"不修会坏在哪"。

---

# 二、环境坑（本机特有，每条都踩过）

## 2.1 git

```bash
# ❌ 错的：PATH 里的 git 是 Alpine 包装器，execve 被系统策略拒（rc=126）
git status

# ✅ 对的：
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser          # ← 不设这个，SSH 找不到 ~/.ssh → publickey denied
git status
```

| 现象 | 原因 | 对策 |
|---|---|---|
| `该设备系统策略禁止运行第三方原生二进制（execve 被拒）` | `~/bin/git` 是 shell 垫片，真 git 在 `~/.harmonybrew` | 用 harmonybrew 的 git |
| `Permission denied (publickey)` 但 `~/.ssh/id_ed25519` 存在 | `HOME` 指向应用沙箱，不是 `/storage/Users/currentUser` | `export HOME=/storage/Users/currentUser` |
| 推送卡在 `Uploading LFS objects` 好几分钟 | `app.asar` 78MB 走 LFS | 正常，等；速度约 0.4–0.8 MB/s |
| `gitcode` 报 `Locking support detected` | 无害提示 | 可忽略 |

## 2.2 Python（DSHM 内嵌 CPython）

```bash
# ❌ 直接跑会报「python3：桥调用失败（端点不可达或 token 失效）」
python3 tools/verify_patches.py --expect-md5 5e5c635d

# ✅ 变通（内嵌 Python 只放行 $HOME 下脚本，所以用 -c + runpy 绝对路径）
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
python3 -c "import os,runpy,sys
os.chdir('/storage/Users/currentUser/Documents/codes/bilibili_hmos')
sys.argv=['x','--expect-md5','5e5c635d']
runpy.run_path('tools/verify_patches.py', run_name='__main__')"
```

- **Python 是宿主进程内运行、同步阻塞**：脚本跑多久，Web UI 就卡多久。大 asar 扫描不要并发跑。
- 不支持 stdin 模式（`python3 - < x.py`），必须传脚本路径或用 `-c`。
- 第三方 C 扩展不可用（numpy/PIL 等）；标准库齐全。

## 2.3 Node

```bash
unset NODE_OPTIONS      # ← 沙箱 node shim 会污染 hvigor / 第三方 CLI，必须清
node --version          # v26.12.0（~/.harmonybrew/bin/node）
# ⚠️ 文档里旧路径 /data/storage/el1/bundle/libs/arm64/node/bin/node 已不存在
```

## 2.4 构建

```bash
unset NODE_OPTIONS
cd codes/bilibili-electron-HarmonyOS
node /storage/Users/currentUser/.deveco/bin/devecocli build --product default --build-mode debug
# 产物：electron/build/default/outputs/default/electron-default-signed.hap
# 耗时约 25s ~ 1m24s
```

- DevEco 已升到 26.0.1 ⇒ `compileSdkVersion` 必须 `26.0.1`（target 仍 `26.0.0`），
  否则 hvigor 报 `00303313`。
- 构建后**必做** `verify_hap.py --expect-md5 <基线>`——历史上两次"代码改了但构建用了旧包"，白查一轮日志。

## 2.5 文本处理坑

| 坑 | 表现 | 对策 |
|---|---|---|
| **grep 或运算静默漏报** | `grep "a\|b"` 对确有匹配的文件返回空 | **拆成单关键词分别 grep**，或用 Python `open+count` |
| **`SequenceMatcher` O(n²)** | 对 3MB 压缩文件比对 → 18 分钟跑满 CPU、RSS 504MB | 用「公共前缀 + 公共后缀」定位差异 |
| **77MB 全文回溯正则** | 卡 1 小时 13 分 | 用 `bytes.find()`，或先按 asar header 切段 |
| **`main/app.js` 是 800KB 单行** | `node --check` 会把整行打出来 | **只看末尾的错误摘要，别 grep** |
| **hmdfs 三硬边界** | 不支持 chmod / 硬链接 / flock；`rm` 被 safe-bin 拦 | 用 Python 处理 |
| **写盘后不验证** | `getcwd` 有时报错，回执仍正确但写可能失败 | 写完必须回读 |

---

# 三、asar / 补丁操作

## 3.1 七个补丁文件

| # | 文件 | 补什么 |
|---|---|---|
| 1 | `index.js` | 托盘过滤「退出应用」/ quit-by-close / live-mini / `app/getTheme` / `window/sendKey` / `debug/openUrl` |
| 2 | `main/app.js` | 下载路径 / userData 目录名 / `getAllWindows` / 背景色 / `getCommonWebPreference` 挂 `(!![])` / dlnotify |
| 3 | `main/assets/bili-preload.js` | 注入层：媒体桥 / 主题 / 广告 / hide-pause / perf / 碰一碰 / fs-exit / guard |
| 4 | `render/index.html` | splash 启动判色 |
| 5 | `render/assets/index.<hash>.js` | 主窗三键顺序 |
| 6 | `render/assets/player.<hash>.js` | 播放窗三键 + renderLimit |
| 7 | `render/assets/player.<hash>.css` | 播放页压黑 |

- render 的 hash 名**每版都变**，`verify_patches.py` 会从 HTML 的 `<script src>` 反查，**别硬编码**。
- 磁盘 `app/` 目录**只同步这 7 个文件**，不是 asar 的镜像（376 项 vs asar 7839 项），
  **禁止用 `app/` 整目录重建 asar**。

## 3.2 preload 双段构建链（最容易踩）

```
bili-preload.js = tools/preload_header.bin (61,267B) + app/main/assets/media-bridge-snippet.js
                  ↑ 顶部主题/HDR/hook              ↑ 媒体桥/广告/perf/fs-exit/guard
```

改流程：
```bash
cd codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources
vim app/main/assets/media-bridge-snippet.js
unset NODE_OPTIONS; node --check app/main/assets/media-bridge-snippet.js
python3 -c "h=open('../../../../../../tools/preload_header.bin','rb').read(); s=open('app/main/assets/media-bridge-snippet.js','rb').read(); open('/tmp/p.js','wb').write(h+s)"
node --check /tmp/p.js
python3 ... patch_asar.py app.asar main/assets/bili-preload.js /tmp/p.js --dry-run
python3 ... patch_asar.py app.asar main/assets/bili-preload.js /tmp/p.js
cp /tmp/p.js app/main/assets/bili-preload.js        # 同步磁盘副本
python3 ... verify_patches.py                        # 必须仍全绿
mv app.asar.bak-* ../../../tools/backups/            # ⚠️ 别忘！否则打进 HAP
```

- **改哪段必须回源哪段**，否则下次重建会冲掉（10-17 踩过一次）。
- `verify_patches.py` 的 4 条构建链断言会抓：header 是否 preload 精确前缀、snippet 是否等于尾部、
  能否逐字节还原、磁盘副本是否一致。**任一失败 = 有人绕过 snippet 改了 preload。**

## 3.3 asar 修改的三条铁律

1. 改前后都跑 `verify_patches.py`，绿了才动、绿了才收工。
2. `patch_asar.py` 会整包重写全部 offset + integrity（**未改文件只随机抽 3 个校验**），
   所以改完必须自己再跑一次全量 `verify_patches`。
3. 备份链在 `tools/backups/app.asar.bak-<md5前8>`（已 6.5GB / 147 文件），**不要擅自删**。

---

# 四、日志与测量（**踩坑最密集的领域**）

## 4.1 抓日志必须流式

```bash
sh tools/gather-logs.sh --start     # 在系统终端跑（hdc 需用户域权限，沙箱内不可用）
# … 复现问题 …
sh tools/gather-logs.sh --stop
```

- 本机 hilog 环形缓冲只有 ~1MB / 10 秒，**事后 `hilog -x` 只能拿到最后几秒**。
- **抓完必须验证**：`wc -l` + 核对**尾部时间戳是否接近当前时间**。
  12-06 之前多次出现"看着是 3 小时，其实 19:19 就断了"。
- 🔴 **`hilog-app.txt` 有观测盲区**：漏掉渲染子进程 `os_electron:Native_libadapter*`（见 §4.2）。
  要看解码器 / GPU / 卡顿证据，**必须 `grep hilog-full.txt`**。

```bash
# 看渲染子进程日志（app 日志里没有！228MB 文件，每次十几秒到两分钟）
timeout 200 grep -m 20 'os_electron:Native_libadapter' hilog-full.txt
# 解码器僵死分布
timeout 180 grep 'DequeueOutput' hilog-full.txt | awk '{print $2}' | cut -c1-5 | sort | uniq -c
```

## 4.2 🔴 测量陷阱（三个，每个都造成过误判）

| 陷阱 | 说明 |
|---|---|
| **`status received` 不能用来判断卡顿时长** | 播放中它本来就是 **5 秒节流上报**（实测 5s:674 / 6s:509 = 95%）。量到的"5~6 秒"是上报周期，不是卡顿。真实卡顿只看 `probe=guard`（nudge/fired/giveup）与 `probe=perr/psnap` |
| **`hilog-app.txt` 看不到渲染子进程（🔴 2026-12-06 新发现）** | 渲染子进程名是 **`os_electron:Native_libadapter1`**，行首 `E A00000/os_electron:Native_libadapter1/chromium:`，**不含 "bilibili" 也不含 "Electron"**，被 `gather-logs.sh:139` 的 grep 全部丢弃。实测：同一份日志，原模式 55,248 行，加上 `os_electron` 后 **547,696 行**。`DequeueOutput failed` 在 app 日志 **0 次**、full 日志 **115 次**。**⇒ 以后排查解码/GPU/卡顿必须同时 grep `hilog-full.txt`** |
| **探针 0 次 ≠ 没执行** | 可能被开关关掉了（`METHOD_LOG_ENABLED=false` / `PERF_DIAG=false` / `PERF_SAMPLE_ENABLED=false` / `DL_PROBE=false`），也可能**这个探针名根本不存在**（见下） |

### 🔴 合法探针名清单（**只有这 27 个，2026-12-06 核对源码**）

```
adblock  bridgeport  caps  csshide  ctrlvis  cvr  diag  exec  found  fsexit  guard
hidepause  hooked  httperr  mcap  paths  perr  procfs  procperf  procpid  psnap
send  splash  theme  unload  warmshow  winop
```

**不存在但常被误写成探针的名字**（写报告时不能把它们 0 次当失效证据）：
`stall`、`v11`、`v12`、`share`、`pad-pause`、`boot-stale`、`renderlimit`、
`player-info`、`currentTime`、`buffered`、`paused=`。

> 这些名字只出现在 `fix(...)` 注释或 pageTick/CSS 字符串里，源码中没有对应 `probe()` 调用。

## 4.3 已知噪音（别当 bug 查）

| 来源 | 表现 | 判定 |
|---|---|---|
| `Ace` / `FeatureManager` | 上万条 W 级 | 系统侧，应用不可控 |
| `NETSTACK` | 均匀少量 E/W | 正常；若与 TCP churn 一起暴增才是问题 |
| `PERF_SERVICE` | XPERF 噪音 | 系统侧 |
| `not have subMenuItems` | 托盘菜单提示 | 功能正常 |
| `Multi-instance is not supported` | 状态栏 / 托盘 | libelectron 单实例语义 |

---

# 五、ArkTS 侧

- **API 用法一律以 API 26 官方文档 / 本地 d.ts 为准**，禁止凭记忆写：
  `/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/*.d.ts`
- 已知 SDK 陷阱：
  - `getWindowStatus()` **同步**返回；
  - **没有 `setWindowRect`**，用 `moveWindowTo + resize`；
  - 避免 `arr.sort(回调)` / `TypedArray.slice` / `Map.forEach`（改手写循环）；
  - 不要依赖 socket `clientId` 唯一性（自己自增编号）。
- 改完至少做：`tsc` 增量检查（预存 TS2307/TS2552 是噪音，看 **TS1xxx** 与新增错误）+ 剥注释后括号平衡。
- 关键模块：`WebAbility.ets`（n8/13/17/18/21/25 防护、close-scope）、
  `AppWindowAdapter.ets`（boot-smooth 几何锁、live-center、fs-exit、pad-crash）、
  `MediaSessionAdapter.ets`（媒体桥服务端、端口、长轮询）、`ShareMetaService.ets`（碰一碰）。

---

# 六、协作纪律

1. **`docs/STATUS.md` 是唯一状态源**；`share/README.md` 退化为跨线排队入口 + 镜像。
2. 每轮结束：`LOGBOOK.md` 加一行 + `sessions/` 写过程 + `STATUS.md` 更新 + `git commit` + push。
3. 不并发改同一文件。跨线文件（`preload` / `index.js` / `app.js`）尤其要排队。
4. 交接用文件说话：写明身份 / 时间 / 诉求，对方文末回复或另建文件留指针。
5. **注释即证据**：每处补丁带 `// fix(tag): 原因/现象`，tag 可 grep 溯源。

---

# 七、快速命令卡

```bash
export PATH=/storage/Users/currentUser/.harmonybrew/bin:$PATH
export HOME=/storage/Users/currentUser
export PROJ=/storage/Users/currentUser/Documents/codes/bilibili_hmos
cd $PROJ

# 基线自检
md5sum codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar
python3 -c "import os,runpy,sys; os.chdir('$PROJ'); sys.argv=['x','--expect-md5','5e5c635d']; runpy.run_path('tools/verify_patches.py', run_name='__main__')"
python3 -c "import os,runpy,sys; os.chdir('$PROJ'); sys.argv=['x','--expect-md5','5e5c635d']; runpy.run_path('tools/verify_hap.py', run_name='__main__')"

# 只读看 asar
python3 -c "import os,runpy,sys; os.chdir('$PROJ'); sys.argv=['x','<asar>','ls','render/assets']; runpy.run_path('tools/read_asar.py', run_name='__main__')"
python3 -c "import os,runpy,sys; os.chdir('$PROJ'); sys.argv=['x','<asar>','logger']; runpy.run_path('tools/asar_grep.py', run_name='__main__')"

# 语法检查
(unset NODE_OPTIONS; node --check <file>)

# 备份链
ls -lat tools/backups/app.asar.bak-* | head

# git
git add -A && git commit -m "..." && git push github main; git push gitcode main
```
