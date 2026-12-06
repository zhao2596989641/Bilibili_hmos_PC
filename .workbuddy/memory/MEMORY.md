# bilibili_hmos 项目记忆（长期）

> 🟥 **接手请先读 `docs/STATUS.md`（唯一状态源）+ `docs/PLAYBOOK.md`（红线与环境坑）。**
> 本文件是记忆索引，基线数字可能落后，**以 docs/STATUS.md 为准**。
> 完整交接 → `share/HANDOFF-DSH-2026-11-27.md`；专题报告见根目录与 `share/` 的 `REPORT-*.md`。

## 一、项目一句话
鸿蒙 PC 版哔哩哔哩（electron 移植）。上游 `msojocs/bilibili-linux` → 鸿蒙壳 `5-Super-Rookie-5/…`。三层：ArkTS 壳 + asar 前端 + libelectron.so（155.8MB 黑盒）。

## 二、指针表（未列＝未登记）
| 主题 | 文件 |
|---|---|
| **状态源 / 经验 / 上游 / 台账** | **`docs/STATUS.md`·`docs/PLAYBOOK.md`·`docs/UPSTREAM.md`·`docs/TASKS.md`·`docs/LOGBOOK.md`** |
| 总交接（架构/构建/补丁/SOP） | `share/HANDOFF-DSH-2026-11-27.md` |
| 上游跟进 / asar 对账 | `topics/upstream-handoff.md`（⚠️ 基线过期，见 docs/STATUS.md） |
| bug 线补丁账 + 未解 bug | `topics/bugfix-handoff.md` |
| 性能（零拷贝结论 + 卡顿交接） | `topics/性能优化交接.md`·`share/HANDOFF-PERF-2026-11-28.md` |
| 功能（碰一碰/接续/下载/主题） | `topics/feature-handoff.md` |
| 补丁审计 / 归属（删前必读） | `topics/补丁审计-2026-11-05.md`·`topics/补丁归属与排查交接-2026-11-05.md` |
| 构建后验证清单 | `topics/构建后验证清单-2026-11-05.md` |
| 断流 v11/v12 | `topics/断流排查报告-2026-10-16.md` |
| 平板（801/交互/版本号） | `topics/平板模式闪退-2026-10-18.md`·`topics/平板交互适配-2026-10-18.md` |
| HDR（已结案：无解） | `topics/HDR-结案报告-2026-10-17.md` |
| 广告卡片屏蔽 | `topics/adblock-2026-11-10.md` |
| 记忆规范 / 图片约定 | `topics/记忆规范.md`·`topics/图片协作约定.md` |

## 三、🔴 版本号铁律（只有主人能下令改）
`versionName=1.20.0.2101` / `versionCode=102002101`（唯一源 `AppScope/app.json5`，name/code 同步）。自编译段 `2101`＝大｜中｜小。细则 → `topics/平板交互适配-2026-10-18.md` §四

## 四、构建与补丁纪律
- 构建前 `unset NODE_OPTIONS`；改 JS 先 `node --check`
- **改 asar 前后必跑 `verify_patches.py`（55 项 + preload 构建链 + md5；改完仍 55/55）**
- 写 asar `patch_asar.py`、只读 `read_asar.py`、**构建后必跑 `verify_hap.py`**（见 `tools/README.md`）
- preload = header 61,267 + snippet 108,952 = **170,219B**；改 snippet 必须增量重拼并同步磁盘副本；构建源禁 `.bak`
- 🔴 preload 是隔离世界：改页面 JS 对象（`HTMLVideoElement.prototype` 等）无效，只有 DOM 事件跨世界
- **抓日志必须流式**：`sh tools/gather-logs.sh --start` → 用 → `--stop`；事后 `hilog -x` 只有 ~10 秒（本机缓冲 ~1MB / 117KB/s）
- hmdfs 三硬边界（chmod/硬链接/flock）；大文件比对禁 `SequenceMatcher`；grep 禁 `\|`（用单关键词或 Python）
- `status received` 播放中本就 5s 节流，**禁用其间隔判断卡顿**；真卡顿只看 `probe=guard`
- grep 禁 `\|` 交替（toybox 静默漏报）；事后抓取缓冲仅 ~53s，复现期用 `--start/--stop`
- **能自己构建**：`node <devecocli>/cli.js build`（2026-11-27 实测成功）；`hdc` 沙箱内不可用 → 装机/抓日志找主人

## 五、当前 asar 基线
**`5e5c635d`**（12-06 / 63/63）＝`17f4565d`+`fix(guard v14)`；HAP 已核。回滚 `bak-17f4565d`。
- DevEco 已升 26.0.1 → `compileSdkVersion` 必须 26.0.1（target 仍 26.0.0），否则 hvigor 00303313。
- 上游两处运行时改动：`global.APP_HASH_CODE`（治 `token=undefined` 白屏根因）+ `contentView bounds-changed` 单窗布局；`fix(player-core-url)` 已撤 → `REPORT-UPSTREAM-2026-11-27.md`
- **卡顿专项：不是网络慢，是 OHOS 解码器僵死**（`DequeueOutput failed`+`wait for key`；paused=false 但 currentTime 冻结、rs=1、**buffered 覆盖**）。v11 加 seek 轻推（4s 触发/3s 无效才 reload）+ v12 阈值 15s→6s → `REPORT-STALL-2026-11-27.md`
- bug 对话 23:20 只改 ArkTS：托盘图标 v2/v3（`desiredSize`+`sourceDensity`+48px；v1 的 `scale()` 未生效）+ 菜单去重 + `moduleName` 修正 + ShareMeta 预热带 30s 节流 → `REPORT-REVIEW-2026-11-27.md`

## 五之二、系统三键尺寸
`DecorButtonStyle`：28vp / 间距 12vp / 右距 20vp；`getTitleButtonRect()`=140vp=3×32+2×12+20。CSS 让位以 140 为准。

## 六、环境与协作
- git 在 `~/.harmonybrew/bin/`；API 26 以官方 d.ts 为准（离线文档 `docs search`）
- **不画蛇添足**：没证据不改；只改被日志/代码证实的错误路径；说清"不修会坏在哪"
- **跨线协作**：`share/README.md` 是唯一状态源；不并发改同一文件；谁改 asar 谁登记 md5

## 七、近期状态
- 关窗 v3：非主窗无条件补发 `leaveFullScreen`，主窗不退不补；看门狗 1200ms
- 播控封面 `mediaImage` 只认本地 uri → PixelMap