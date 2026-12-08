# NOTICE · 第三方组件与参考来源

本仓库是**非官方**的哔哩哔哩鸿蒙 PC 客户端移植工程。核心代码来自以下 MIT 许可项目，
本仓库在其基础上做了大量移植、修复与补丁。按 MIT 协议要求，在此保留全部版权声明。

## 一、直接上游（代码来源）

| 项目 | 许可 | 版权 | 在本仓库中的角色 |
|---|---|---|---|
| [msojocs/bilibili-linux](https://github.com/msojocs/bilibili-linux) | **MIT** | Copyright (c) 2022 msojocs | 提供 Electron 注入层（`src/inject/*`）、asar 打包产物、`cursor-tool` / `transcribe.py` 等工具。我们跟随其 v1.20.0-3 基线，并把它的 `APP_HASH_CODE` 修复作为正式实现 |
| [5-Super-Rookie-5/bilibili-electron-HarmonyOS](https://github.com/5-Super-Rookie-5/bilibili-electron-HarmonyOS) | **MIT** | Copyright (c) 2025 5superrookie5 | 鸿蒙 ArkTS 壳工程的原始版本（上游 commit `27dd60f`，已停更）。本仓库的 `codes/bilibili-electron-HarmonyOS/` 以它为底 |

## 二、参考与借鉴

| 项目 | 许可 | 用途 |
|---|---|---|
| [OpenHarmony](https://gitee.com/openharmony) / ArkWeb / ArkUI | Apache-2.0 等 | 鸿蒙系统 API、构建工具链（hvigor / DevEco） |
| [Electron](https://github.com/electron/electron) / [Chromium](https://www.chromium.org/) | MIT / BSD-3-Clause 等 | 前端运行时。本工程的 `libelectron.so`（163MB，内含 Chromium 132.0.6834.161 + Node，版本串 `0.0.0-no-git-tag-found`）**由上游壳仓库以 Git LFS 指针形式转手分发**，其实际编译者不明。同物在 [CPF-Electron](https://gitcode.com/CPF-Electron/Electron)（MIT）与 [openharmony-sig/electron](https://gitcode.com/openharmony-sig/electron) 有活跃维护的官方/社区构建，详见 `docs/UPSTREAM.md` §一之二 |
| [Node.js](https://github.com/nodejs/node) | MIT | 主进程运行时（已内置于 `libelectron.so`） |

## 三、哔哩哔哩客户端（专有软件）

* `app.asar`（含 `app/` 解包副本、`extensions/`、`*.pak`、`app.asar.unpacked/`）是**哔哩哔哩官方桌面客户端**的
  打包产物，版权归 **上海宽娱数码科技有限公司** 所有，**不在本仓库 MIT 许可范围内**。
* 本仓库仅出于「让官方客户端能在鸿蒙上运行」的兼容性目的分发它（与上游壳仓库做法一致），
  **不主张任何权利**。若版权方要求，会立即移除。
* `app.asar` 内捆绑的 npm 依赖（如 meriyah、jszip、jimp、inversify、protobuf.js 等）
  各自遵循其原始许可，其许可证文本随客户端产物一并分发。

## 四、本仓库自有内容

以下内容为本次移植新增，按 [LICENSE](LICENSE)（MIT）授权：

* `codes/bilibili-electron-HarmonyOS/` 中所有 `fix(...)` / `feat(...)` / `perf(...)` 标记的 ArkTS 与前端补丁；
* `tools/` 下的全部工具（`verify_patches.py`、`patch_asar.py`、`read_asar.py`、`verify_hap.py`、
  `png2tray.py`、`svg2traypng.py`、`gather-logs.sh` 中本仓库新增部分、`merge3.py`）；
* 全部文档（`HANDOFF-*.md`、`REPORT-*.md`、`share/`、`.workbuddy/memory/`）。

---

> 说明：本仓库**不包含** `resources/`（上游源码 clone、官方安装包）、`logs/`（真机日志）、`tools/backups/`（asar 备份链）、
> 构建产物（HAP / .app / build 目录），以控制体积并避免二次分发版权物料。获取方式见 [README.md](README.md)。