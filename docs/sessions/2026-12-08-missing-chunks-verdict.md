# 排查结论：index.html 的 10 个「缺失 chunk」是**假警报**

> 起因：核验回执 §七 留的待确认项 —— `render/index.html` 引用的 10 个 JS chunk 在 asar 里不存在，
> 怀疑是「随时可能白屏的定时炸弹」。
> **结论：不是隐患。已证实本地服务层做了 hash 重写，真机从未请求那些旧 hash。**

---

## 一、现象（回执观察到的，属实）

`render/index.html` 引用 19 个 JS，其中 **10 个本地 chunk 在 asar 里找不到**：

```
App.6cc4ac06.js              index.26787ee7.js       index.2474f8e2.js
index.d19f08d7.js            theme-map.8f94f31b.js   style.d3851795.js
btn_devtools.a64c88fc.js     ico_pin.46c1109f.js
PageScaleTip.99807a1f.js     MoreFeedback.3ed711fe.js
```

而且入口 bundle `render/assets/index.2868c994.js` 里是**静态 import**（不是动态），
例如 `import{...}from"./App.6cc4ac06.js"` —— 按常理主窗口应该直接白屏。

三个 asar 版本（v1.20 `0ef26f05` / v1.21 `278f14ef` / 当前 `a3365fcb`）**全都没有**这 10 个文件。

---

## 二、决定性反证：真机日志里，请求的是**另一套 hash**

日志里 B 站前端自己会打印每条资源请求：

```
[Index][Bilibili] Bilibili server is running on https://localhost:3031
[Index][Bilibili] /index.html
[Index][Bilibili] /assets/index.566f641f.js       ← 注意这个 hash
[Index][Bilibili] /assets/App.6ee95898.js         ← 不是 App.6cc4ac06.js
```

**实测比对（2026-12-08 17:1x）：**

| 项 | 值 |
|---|---|
| 日志中 `[Index][Bilibili]` 去重后的资源请求 | **125 个** |
| 其中在 asar 里能找到的 | **125 个（125/125，100%）** |
| 不在 asar 里的 | **0 个** |

**⇒ 真机实际加载的 125 个资源，全部存在于 asar 中。运行时从未请求那 10 个旧 hash。**

---

## 三、机制推断（有证据支持，但未逐行读混淆代码）

```
磁盘/asar 里的 index.html + index.2868c994.js
   └─ 引用旧 hash（App.6cc4ac06.js 等）
        ↓  本地服务 https://localhost:3031 做 hash 重写
浏览器实际收到
   └─ 新 hash（App.6ee95898.js 等，都在 asar 里）
```

支持证据：

1. `main/app.js` 里定义：
   ```
   ep = "bilipc.bilibili.com"
   eq = "https://" + ep
   er = resolve(__dirname, "../render/")      // RENDER_FILE_BASE
   en = 3031                                   // RENDER_PORT
   mainUrl = LOCAL_FILE_HOST + "/index.html"
   ```
2. 日志明确写着 `Bilibili server is running on https://localhost:3031`，
   以及主窗口 `href=https://bilipc.bilibili.com/index.html#/page/dynamic`（探针 `event=found/hooked`）。
3. 日志里 `404` 的命中全是媒体解码器的误匹配（数字串里含 404），**没有任何资源加载失败**：
   - `Failed to load resource` → 0
   - `ChunkLoadError` → 0
   - `net::ERR_*` → 0
4. 应用一直在真机正常跑（我们一直在收播放日志），没有白屏症状。

---

## 四、判定

| 问题 | 判定 |
|---|---|
| 10 个 chunk 是真缺失吗？ | **否**。是构建中间产物的旧 hash，被服务层重写 |
| 会引发白屏吗？ | **不会**。真机 125/125 资源全部命中 asar |
| 是定时炸弹吗？ | **不是**。三个历史版本都这样，且长期稳定运行 |
| 需要处理吗？ | **不需要**。写进文档，以后别再排查 |

**⇒ 回执 §七 的担心可以消除。这条不用改代码。**

---

## 五、顺带记一个排查技巧（进 PLAYBOOK）

**判断前端资源是否「真的缺失」，不要只看源文件引用，要看真机实际请求日志。**

```bash
# 1. 提取日志里实际请求的资源
grep -o '\[Index\]\[Bilibili\] /assets/[^ ]*' hilog-app.txt | sort -u

# 2. 与 asar 内的文件清单比对（必须递归、用 asar 权威副本）
```

B 站客户端的本地服务会重写资源 hash，源码里的引用名 ≠ 实际请求名。
**只看源码会得出完全错误的「缺失」结论**（我这次差点就误判成定时炸弹）。

---

*排查人：bug 线｜2026-12-08 17:1x｜结论：假警报，无需代码改动*
