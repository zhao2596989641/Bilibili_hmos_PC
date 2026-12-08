# 半迁移 bug：定位与修复（2026-12-08 19:0x）

> 起因：审查回执 `2026-12-08-missing-chunks-review.md` §三 发现「v1.21 装机必白屏」。
> **本轮亲自复核：审查方对"风险"的判断正确，但对"归因"错了 —— 不是 v1.21 上游坏，是我们迁移做了一半。**
> **已生成自洽 asar（67/67 补丁 + 入口 0 缺失），待主人确认后提升主线。**

---

## 一、审查方的判断 vs 实测

| 审查方说 | 实测 | 裁决 |
|---|---|---|
| 「v1.21 的 asar 入口是坏的」 | v1.21 **上游原版**入口自洽（13 import / 0 缺失） | ❌ **归因错** |
| 「装机必白屏」 | 当前 a3365fcb 确实缺 10 个 chunk | ✅ **风险对** |
| 「真机跑 v1.20，没装过 v1.21」 | 日志「当前版本=1.20.0-2」铁证 | ✅ **对** |

**⇒ 真相：不是上游坏，是**我们的迁移只做了一半** —— 入口换成了 v1.21，assets 目录没跟着换。**

---

## 二、实测证据（三版本对照）

| asar | 入口 bundle | 静态 import | 缺失 | `App.6cc4ac06.js` | `App.6ee95898.js` |
|---|---|---|---|---|---|
| v1.20 上游 | `index.566f641f.js` | 13 | **0** ✅ | 无 | 有 |
| **v1.21 上游原版** | `index.2868c994.js` | 13 | **0** ✅ | **有** | 无 |
| **当前 a3365fcb** | `index.2868c994.js` | 13 | **10** ❌ | **无** | **有** |

- 两个版本 assets 各 **353** 文件，**79 个互不相同**
- 当前包 = v1.21 的入口 + v1.20 的 assets ⇒ 那 10 个 chunk 找不到

**为什么会这样**：v1.21 迁移（commit `278f14ef`）按 7 个补丁文件做了三方合并，
但 `render/assets/` 目录下 79 个 hash 文件名变了的文件**没有被同步替换**——
因为 verify_patches 从 html 反查文件名，只要入口 chain 对就绿灯，
**没有检查入口 bundle 静态 import 的 chunk 是否都还在**。这是一个验证体系的盲点。

---

## 三、修复

### 工具：`tools/rebuild_selfconsistent_asar.py`

思路：**以 v1.21 上游原版 asar 为基底**（它完全自洽），
只把我们真正改过的 7 个补丁文件覆写上去：

```
index.js                                  根 entry（is-ohos backport）
main/app.js                               主进程（fs-exit v3 等）
main/assets/bili-preload.js               preload（media-bridge snippet）
render/index.html                         主窗口 HTML（hooks patch）
render/assets/index.2868c994.js           主入口 bundle（A4/winbtn 等）
render/assets/player.85126c77.js          播放器 bundle
render/assets/player.23a71ce3.css         播放器 CSS
```

**踩的坑（已修）**：第一版脚本构造 header 时沿用了旧的 `offset`，
导致内容错位（index.html 读出来 18274B 而非 19300B）。
**已在脚本里改为按 keys 排序累加重算 offset**，这是 ASAR 重建的铁律。

### 产物

| 项 | 值 |
|---|---|
| 路径 | `tools/backups/app.asar.selfconsistent` |
| md5 | **`7f783cf8`** |
| 大小 | 78,563,051 B |
| 文件数 | 7,848 |

### 验证（全绿）

| 检查 | 结果 |
|---|---|
| 入口自洽 | ✅ `index.2868c994.js` 静态 import 13 / 缺失 **0** |
| 补丁锚点 | ✅ **67/67 全过**（含 guard v16 / warm-show / fs-exit v3 / theme / A4 / winbtn） |
| preload 构建链 | ✅ header+snippet 精确还原 |

---

## 四、待办（需主人确认后执行）

1. 把 `tools/backups/app.asar.selfconsistent` 提升为主线 `app.asar`
2. 重新编译 HAP
3. **用新 HAP 替换桌面备份**（当前桌面那份 a3365fcb 是白屏的，不能作为回退包）
4. 装机验证：主窗口不白屏 + 我们的补丁仍在

**⇒ 这一步跨过「改生产代码」门槛，所以先停在备份区，等主人拍板。**

---

## 五、顺带：验证体系盲点（建议进 PLAYBOOK）

`verify_patches.py` 从 `index.html` 反查入口文件名，**只检查入口 chain 的锚点**，
**不检查入口 bundle 静态 import 的 chunk 是否都在**。
⇒ v1.21 这种「入口换了、chunk 没换」的半迁移状态能通过 67/67，却会白屏。

**建议加一条断言**：
```python
# 解析 index.html 的入口 script → 读入口 bundle → 提取静态 import → 逐个确认在 asar 里
```
（审查回执 §五 已给了可直接用的脚本。）

---

*修复人：bug 线｜2026-12-08 19:0x｜产物待主人确认后提升主线*
