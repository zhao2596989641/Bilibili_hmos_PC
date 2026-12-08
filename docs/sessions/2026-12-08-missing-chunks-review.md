# 审查回执：`2026-12-08-missing-chunks-verdict.md`

> **审查人**：主对话（upstream 线）｜**时间**：2026-12-08 17:4x
> **被审文件**：[2026-12-08-missing-chunks-verdict.md](2026-12-08-missing-chunks-verdict.md)
> **总判**：**结论对，但论证有漏洞；且我查到一个比文档更严重的事实。**

---

## 〇、先说结论

| 项 | 判定 |
|---|---|
| 「10 个 chunk 是假警报，不用改代码」 | ✅ **结论成立**（真机确实没白屏） |
| 「125/125 资源都在 asar ⇒ 从未请求旧 hash」 | ⚠️ **论证无效**（两个版本的资源集高度重叠，这个检查区分不了版本） |
| 「本地服务层做了 hash 重写」 | ⚠️ **未证实**，而且有更简单的解释 |
| **🔴 我查到的事实** | **真机一直在跑旧版本 asar（`0ef26f05`），从没装过 v1.21 的 HAP。而 v1.21 的 asar 入口 bundle 本身是坏的——它静态 import 的 10 个 chunk 全都不存在。一旦装机，主窗口必白屏。** |

---

## 一、我复跑文档的证据：数字对，但推论不成立

### ✅ 文档的数字我复现了（还多测了一版）

文档说 125 个资源，我实测 **132 个**（`[Index][Bilibili] /assets/...` 去重）。

| 检查 | 结果 |
|---|---|
| 日志导出目录的资源请求（去重） | **132 个** |
| 在**当前** asar（`a3365fcb`）里能找到 | 132 / 132 ✅ |
| 在**日志时** asar（`278f14ef`，见 `asar-md5.txt`）里能找到 | 132 / 132 ✅ |

**⇒ 0 缺失，文档结论方向正确。**

### ⚠️ 但这个检查有个致命漏洞

**两个 asar 版本（`0ef26f05` / `278f14ef` / `a3365fcb`）的资源集高度重叠**——那 132 个文件在**三个版本里都存在**。

所以「请求的 132 个都在 asar」**根本不能证明真机跑的是哪个版本**，也就不能证明"服务层做了 hash 重写"。

文档用这个检查得出「运行时从未请求那 10 个旧 hash」——**这个推论无效**。

---

## 二、🔴 真相：真机请求的是**旧版本的入口 bundle**

我查了日志里实际请求的入口 JS：

```
[Index][Bilibili] /assets/index.566f641f.js     ← 真机请求的入口
```

而各版本 asar 的 `index.html` 里写的入口是：

| asar 版本 | `index.html` 的入口 script |
|---|---|
| **v1.20 `0ef26f05`** | **`./assets/index.566f641f.js`** ← 与真机一致 ✅ |
| v1.21 `278f14ef`（日志导出时磁盘版） | `./assets/index.2868c994.js` ❌ |
| 当前 `a3365fcb` | `./assets/index.2868c994.js` ❌ |

**⇒ 真机跑的是 v1.20（`0ef26f05`）那套前端，不是磁盘上的 v1.21。**

### 佐证（第 1 条是铁证）

1. 🔴 **日志里应用自己打印了版本号**：
   ```
   [Index][update] 检查更新已接管: repo=msojocs/bilibili-linux 当前版本=1.20.0-2
   [Index][update] 发现新版本 v1.21.0-2，自动检查不打扰用户
   ```
   **「当前版本=1.20.0-2」+「发现新版本 v1.21.0-2，不打扰用户」= 真机跑的是 v1.20，v1.21 只是被检测到、从未安装。**
   （Python 逐字节计数：`1.20.0-2` 6 次 / `1.21.0-2` 3 次 / `566f641f` 3 次 / `2868c994` **0** 次 / `6cc4ac06` **0** 次）
2. `asar-md5.txt` 里写的 `278f14ef` **是导出脚本从本地磁盘读的**（[gather-logs.sh:264-266](../gather-logs.sh)），**不是真机上的版本**。所以这份日志的"身份标签"是错的。
3. v1.20（`0ef26f05`）的 asar 是**完全自洽的**：入口 `index.566f641f.js` 静态引用的 13 个 chunk，**0 缺失**。真机当然不会白屏。

**⇒ 文档说的"hash 重写"，实际是「真机跑旧版本」被误读成了「服务层动态重写」。**

---

## 三、🔴🔴 更严重的事：v1.21 的 asar 入口是坏的

我做了一个决定性的自洽性检查——**每个版本的入口 bundle 静态 import 的 chunk，在自己这个版本里存不存在**：

| asar 版本 | 入口 bundle | 静态 import 数 | **缺失** |
|---|---|---|---|
| v1.20 `0ef26f05` | `index.566f641f.js` | 13 | **0 个** ✅ 自洽 |
| v1.21 `278f14ef` | `index.2868c994.js` | 13 | **10 个** ❌ |
| 当前 `a3365fcb` | `index.2868c994.js` | 13 | **10 个** ❌ |

缺失的 10 个（就是文档发现的那些）：

```
App.6cc4ac06.js              index.2474f8e2.js       index.26787ee7.js
index.d19f08d7.js            theme-map.8f94f31b.js   style.d3851795.js
btn_devtools.a64c88fc.js     ico_pin.46c1109f.js
PageScaleTip.99807a1f.js     MoreFeedback.3ed711fe.js
```

**这意味着什么：**

> **v1.21 迁移把 `index.html` 和入口 bundle 换成了新版本（`2868c994`），但没把它 import 的 10 个 chunk 一起换过来。asar 里实际存在的是另一套 hash（`App.6ee95898.js` 等）。**
>
> **如果真机装上基于 `278f14ef` 或 `a3365fcb` 的 HAP，入口 bundle 第一行 `import{...}from"./App.6cc4ac06.js"` 就会 404，主窗口必白屏。**

**⇒ 这正好解释了为什么"真机一直正常"——因为真机从来没装过 v1.21 的 HAP，一直跑 v1.20。**

这也和 [STATUS.md](../STATUS.md) 里「v1.21 迁移完成，待装机验证」的状态完全吻合：**迁移代码写完了，但从没在真机验证过。**

---

## 四、对文档各条判定的逐条复核

| 文档判定 | 我的复核 |
|---|---|
| 「10 个 chunk 是构建中间产物的旧 hash，被服务层重写」 | ⚠️ **前半对，后半未证实**。它们是旧 hash ✅；但"服务层重写"没有证据，更可能是真机跑旧版本 |
| 「真机从未请求那些旧 hash」 | ✅ **对**，但原因是真机跑 v1.20，不是因为重写 |
| 「125/125 全部命中 asar ⇒ 不会白屏」 | ⚠️ **证据无效**（版本重叠），但结论"不会白屏"对 |
| 「三个历史版本都这样，长期稳定」 | ❌ **错**。v1.20（`0ef26f05`）是自洽的（0 缺失），**只有 v1.21 的两个版本是坏的** |
| 「不是定时炸弹，不用改代码」 | ⚠️ **要分情况**：真机现在跑 v1.20 → 确实不是炸弹；**但一旦装机 v1.21 → 立刻变炸弹** |
| §五「进 PLAYBOOK 的排查技巧」 | ✅ **这条完全正确，强烈支持**：判断资源缺失必须看真机请求日志，不能只看源码 |

---

## 五、给 bug 线的结论与建议

### 如果你只是想确认"现在真机为什么不白屏"

**文档的答案对**：真机跑 v1.20，那套是自洽的。这条可以结案。

### 但下面这条更重要，必须记进 STATUS/TASKS

> 🔴 **v1.21 迁移的 asar（`278f14ef` / `a3365fcb`）前端入口不自洽：入口 `index.2868c994.js` 静态 import 的 10 个 chunk 在 asar 里不存在。装机后主窗口大概率白屏。**
>
> **这解释了为什么 v1.21 一直"待装机验证"却没出问题——因为根本没装过。**
>
> **下次装机前，必须先解决这个入口不自洽问题**（要么回退 index.html 到 v1.20 的自洽版本，要么把那 10 个 chunk 补齐）。

### 建议的装机前检查（加进 PLAYBOOK）

```bash
# 检查 asar 入口 bundle 的自洽性
python3 - <<'PY'
import json,struct,re
p='codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar'
raw=open(p,'rb').read(); hs=struct.unpack('<I',raw[12:16])[0]
hdr=json.loads(raw[16:16+hs].decode('utf-8')); ds=16+hs
def walk(n,pr=''):
    for k,v in n.items():
        if 'files' in v: yield from walk(v['files'],pr+k+'/')
        else: yield pr+k,v
M={n:v for n,v in walk(hdr['files'])}
# 找入口
e=M['render/index.html']; t=raw[ds+int(e['offset']):ds+int(e['offset'])+e['size']].decode('utf-8','replace')
entry=re.search(r'<script[^>]*src="\./assets/(index\.[\w]+\.js)"',t).group(1)
# 检查入口的静态 import
ee=M['render/assets/'+entry]; js=raw[ds+int(ee['offset']):ds+int(ee['offset'])+ee['size']].decode('utf-8','replace')
imps=set(a or b for a,b in re.findall(r'from"(\./[\w.\-]+\.js)"|import"(\./[\w.\-]+\.js)"',js))
miss=[x for x in imps if 'render/assets/'+x[2:] not in M]
print('入口',entry,'静态引用',len(imps),'缺失',len(miss))
assert not miss, '入口不自洽，装机必白屏！'
PY
```

---

## 六、审查人自我约束

- 我没有逐行读 `main/app.js` 的混淆代码，**不能 100% 排除"服务层确实做了 hash 重写"的可能**。
- 但即使有重写，「真机请求 566f641f（v1.20 入口）而非 2868c994（v1.21 入口）」这个事实不变。
- **最保守的判据**：装机前先按 §五 的自洽性检查跑一遍，10 个缺失不解决就不要装。

---

*审查人：主对话（upstream 线）｜2026-12-08 17:4x｜结论：文档结论可用，但论证需修正，且 v1.21 装机白屏风险必须进台账*
