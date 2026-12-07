# Bilibili_hmos_PC · 哔哩哔哩鸿蒙 PC 版（非官方移植）

> 把 **哔哩哔哩官方 Electron 桌面客户端** 移植到 **HarmonyOS PC（2in1）** 的第三方工程。
> 三层结构：**ArkTS 壳**（原生窗口/播控/托盘/碰一碰） + **app.asar**（官方前端 + 我们的补丁） + **libelectron.so**（Chromium 鸿蒙移植层，黑盒）。

⚠️ **非官方项目**，与哔哩哔哩官方无关。客户端本体版权归上海宽娱数码科技有限公司所有，详见 [NOTICE.md](NOTICE.md) 与 [LICENSE](LICENSE) 的免责声明。

---

## 一、它现在能做什么

| 功能 | 状态 |
|---|---|
| 视频播放 / 系统播控中心（上一集/下一集） | ✅ 实机验证 |
| 碰一碰 / 隔空传送（Share Kit） | ✅ |
| 应用接续（手机→PC 方向） | ✅（PC 作源端暂不可用） |
| 主题三态（深/浅/跟随系统）+ 三键配色 | ✅ |
| 托盘菜单（10 项 + 导航） | ✅ |
| 关窗行为（关播放窗不带走主窗 / 全屏关窗 / 关窗即暂停） | ✅ |
| 下载进度圆环通知 | ✅ |
| 首页推荐流广告卡片屏蔽 | ✅ |
| 应用分身（多账号） | ✅（端口分段隔离） |
| 长列表懒渲染（`renderLimit`） | ✅ |
| 播放卡顿自愈（解码器僵死时 seek 轻推 / 起播重试） | ✅ |

## 二、当前基线

> ⚠️ 本表可能落后，**以 [`docs/STATUS.md`](docs/STATUS.md) 为准**（最后核对 2026-12-06）。

| 项 | 值 |
|---|---|
| asar | `5e5c635d` / 77,809,685B / 补丁自检 **63/63** |
| 上游基线 | `msojocs/bilibili-linux` **v1.20.0-3**（⚠️ 上游已发 v1.21.0-1，见 [`docs/UPSTREAM.md`](docs/UPSTREAM.md)） |
| 版本号 | `1.20.0.2101`（`AppScope/app.json5`，唯一源） |
| 目标设备 | HarmonyOS PC（2in1，API 26，实测 MateBook Pro S 3120×2080） |
| 补丁面 | **7 个文件**：`index.js`、`main/app.js`、`main/assets/bili-preload.js`、`render/index.html`、`render/assets/index.<hash>.js`、`player.<hash>.js`、`player.<hash>.css` |

> 所有补丁都带 `// fix(tag): 原因/现象` 标记，可 grep 溯源；`tools/verify_patches.py` 把 63 条断言固化下来，删任何一条都会红。

## 三、目录结构

```
.
├── codes/bilibili-electron-HarmonyOS/   ★ 权威工程（构建的是它）
│   ├── AppScope/                        应用配置（版本号唯一源）
│   ├── electron/                        ArkTS 应用壳（EntryAbility / Index / 托盘 / Dock）
│   ├── web_engine/                      ArkTS 浏览器能力层（web_engine 117 个 .ets）
│   └── web_engine/src/main/resources/resfile/resources/
│       ├── app.asar                     ← 补丁载体（Git LFS）
│       └── app/                          解包副本（改 asar 时同步用）
├── tools/                               工具链
│   ├── verify_patches.py                补丁锚点自检（63 项 + preload 构建链 + md5）
│   ├── patch_asar.py                    单文件替换 asar（自动备份 + 全量校验）
│   ├── read_asar.py                     asar 只读工具
│   ├── verify_hap.py                    校验 HAP 内 asar == 构建源
│   ├── gather-logs.sh                   一键导出真机日志（流式，见下）
│   ├── merge3.py                        上游迁移用的三方合并器
│   └── preload_header.bin               preload 固定头部
├── docs/                                ★ 文档中枢（STATUS = 唯一状态源）
│   ├── STATUS.md                        当前基线 / 待验 / 阻塞
│   ├── PLAYBOOK.md                      红线 / 环境坑 / 测量陷阱
│   ├── UPSTREAM.md                      上游跟进与追平 SOP
│   ├── TASKS.md                         任务台账
│   ├── LOGBOOK.md                       AI 活动流水账
│   ├── reference/                       专题资料（原 .workbuddy/memory/topics）
│   └── history/daily/                   历史每日日志
├── share/                               跨线排队入口 + 历史交接/报告归档
└── LICENSE / NOTICE.md                  许可与致谢
```

## 四、构建

### 4.1 环境

- DevEco Studio（API 26）或等价的 hvigor 命令行；签名材料放 `~/.ohos/config/`（`build-profile.json5` 指向）
- 构建前**必须** `unset NODE_OPTIONS`（否则沙箱 node shim 会污染 hvigor）
- Node（校验 JS）：任意 18+ 即可

### 4.2 两条路径

```bash
cd codes/bilibili-electron-HarmonyOS

# ① DevEco Studio：Build → Build Hap(s)

# ② 命令行（实测 25s 出包）
node <devecocli>/cli.js build --product default --build-mode debug
```

产物：`electron/build/default/outputs/default/electron-default-signed.hap`

### 4.3 构建后必做

```bash
python3 tools/verify_hap.py --expect-md5 5e5c635d   # 确认包内 asar 是不是你以为的那版
```
> 本项目历史上出现过两次「代码改了但构建用了旧包」，白查一轮日志。这一步不能省。

## 五、改 asar（补丁开发）

```bash
cd codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources

# 改 preload（媒体桥/注入逻辑）
vim app/main/assets/media-bridge-snippet.js
node --check app/main/assets/media-bridge-snippet.js
python3 -c "h=open('/path/to/tools/preload_header.bin','rb').read(); s=open('app/main/assets/media-bridge-snippet.js','rb').read(); open('/tmp/p.js','wb').write(h+s)"
node --check /tmp/p.js
python3 /path/to/tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/p.js --dry-run
python3 /path/to/tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/p.js
cp /tmp/p.js app/main/assets/bili-preload.js        # 同步磁盘副本
python3 /path/to/tools/verify_patches.py            # 必须仍 63/63
```

- `preload = preload_header.bin + media-bridge-snippet.js`（当前 61,267 + 118,859 = 180,126B），**必须增量改**；
- 构建源目录**禁止**放 `.bak`（会整目录进 HAP，曾多带 72MB）。

## 六、抓真机日志（重要）

本机（HarmonyOS PC）的 hilog 环形缓冲只有约 1MB / 10 秒，**事后导出只能拿到最后几秒**。必须流式抓：

```sh
sh tools/gather-logs.sh --start     # 开始抓（后台）
# … 复现问题 / 正常使用 …
sh tools/gather-logs.sh --stop      # 停止 + 打包
```
产出 `logs/export-<时间戳>/`：
- `hilog-app.txt` —— 自动筛出的应用相关行（先看这个）
- `hilog-full.txt` —— 原始全量
- 应用私有 `main.log` / `.runtime` / `bridge_port.txt` 等（能读到的话）

> `hdc` 需要用户域权限，不能在应用沙箱内跑；本工具需在系统终端执行。

## 七、文档索引

> 🔴 **接手项目请先读 [`docs/STATUS.md`](docs/STATUS.md)** —— 那是当前状态的唯一真相源。
> 本 README 里的数字可能过期，`docs/` 里的不会。

| 文档 | 内容 |
|---|---|
| **[`docs/STATUS.md`](docs/STATUS.md)** | ⭐ **当前基线 / HAP / 待验项 / 阻塞**（唯一真相源） |
| **[`docs/PLAYBOOK.md`](docs/PLAYBOOK.md)** | 红线 / 环境坑 / asar 操作 / 测量陷阱 / 合法探针清单 |
| [`docs/UPSTREAM.md`](docs/UPSTREAM.md) | 上游版本对照与追平 SOP |
| [`docs/TASKS.md`](docs/TASKS.md) | 任务台账 |
| [`docs/LOGBOOK.md`](docs/LOGBOOK.md) | AI 活动流水账 |
| [`docs/`](docs/) | 文档中枢说明与接手清单 |
| [`share/reports/`](share/reports/) | ⭐ **单轮专题报告**（按时间倒序索引，证据价值最高） |
| `share/HANDOFF-DSH-2026-11-27.md` | 总交接（历史快照）：架构 / 构建 / 补丁体系 / 功能台账 / SOP |
| `share/HANDOFF-PERF-2026-11-28.md` | 性能优化交接（卡顿/反应慢的靶子与测量方法） |
| `share/REPORT-UPSTREAM-2026-11-27.md` | 上游 v1.20.0-1 → v1.20.0-3 迁移记录 |
| `share/REPORT-STALL-2026-11-27.md` | 播放卡顿根因分析（解码器僵死）+ 自愈方案 |
| `share/REPORT-BUGFIX-2026-11-27.md` / `REPORT-BUGFIX2-*` | bug 修复两轮 |
| `share/REPORT-REVIEW-2026-11-27.md` | 全篇复核 |
| `share/README.md` | 跨线排队入口（谁在改 asar）；状态以 `docs/STATUS.md` 为准 |
| `docs/reference/` | 专题资料：断流排查、补丁审计、HDR 结案等 17 份 |
| `docs/history/` | 历史日志（daily 23 份 + full 完整版） |

## 八、本仓库不包含的内容

为控制体积、避免二次分发版权物料，以下目录已 gitignore：

| 目录 | 用途 | 获取方式 |
|---|---|---|
| `resources/` | 上游源码 clone、官方安装包、图标素材 | 从 `msojocs/bilibili-linux` 与官方客户端自行获取 |
| `logs/` | 真机 hilog 导出 | 用 `tools/gather-logs.sh` 自行采集 |
| `tools/backups/` | asar 备份链（本地回滚用） | 每次改 asar 时 `patch_asar.py` 自动生成 |
| 构建产物 | HAP / .app / `build/` 缓存 | 自行构建 |

`app.asar` 与 `libelectron.so` 使用 **Git LFS**（与上游壳仓库一致），克隆前请先安装 Git LFS：

```bash
git lfs install
git clone git@github.com:zhao2596989641/Bilibili_hmos_PC.git
```

## 九、致谢

- [msojocs/bilibili-linux](https://github.com/msojocs/bilibili-linux) —— Electron 注入层与打包产物（MIT）
- [5-Super-Rookie-5/bilibili-electron-HarmonyOS](https://github.com/5-Super-Rookie-5/bilibili-electron-HarmonyOS) —— 鸿蒙 ArkTS 壳（MIT）
- OpenHarmony / ArkWeb / Electron / Chromium 及所有开源依赖的作者

完整许可与版权声明见 [NOTICE.md](NOTICE.md)。

## 十、免责声明

- 本项目**非官方**，与哔哩哔哩官方及华为无关；
- 仅供学习与个人使用，**不得用于商业用途**；使用产生的任何后果（账号封禁、数据丢失等）由使用者自负；
- 若版权方认为内容不当，请联系仓库所有者，会立即删除相关物料。