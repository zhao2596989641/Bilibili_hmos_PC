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


---

# 一之二、🔴 测量与检索陷阱（2026-12-08 新增，两条都刚踩过）

> 这两条的代价各是一整条结论方向性错误。写在这里，别再踩。

## 1. 扫描前端资源必须**递归 + 用 asar 权威副本**

**❌ 错**：`glob.glob('*.js')` / 只看 `render/assets/` 顶层。
**✅ 对**：
```bash
python3 - <<'EOF'
import json,struct
p='codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar'
raw=open(p,'rb').read(); hs=struct.unpack('<I',raw[12:16])[0]
hdr=json.loads(raw[16:16+hs].decode('utf-8')); ds=16+hs
def walk(n,pr=''):
    for k,v in n.items():
        if 'files' in v: yield from walk(v['files'],pr+k+'/')
        else: yield pr+k,v
M={n:v for n,v in walk(hdr['files'])}
js=[n for n in M if n.startswith('render/assets/') and n.endswith('.js')]
print('js 总数',len(js))          # 正确值：82（顶层 80 + lib/ + live2d/）
EOF
```

**为什么重要**：B 站把**最重要的 10MB 播放器本体放在 `render/assets/lib/core.js`**。
只扫顶层 ⇒ 会得出「`new MediaSource` 0 次 ⇒ B 站不用 MSE」的**反向错误结论**，
进而误判「ArkWeb 重写没有 MSE 死穴」。

实测正确值：`lib/core.js` = **10,097,755 B**，内含 `new MediaSource`×1、`addSourceBuffer`×2、
`SourceBuffer`×58、`dashjs`×157、`__dashjs_factory_name`×117。
**⇒ B 站 PC 播放器 = dash.js + MSE + `blob:` URL。**

## 2. 判断前端资源「是否真缺失」——看**真机请求日志**，别只看源码引用

B 站客户端的本地服务（`https://localhost:3031`）会做**资源 hash 重写**：
源码/index.html 里引用的旧 hash（`App.6cc4ac06.js` 等），**实际请求的是新 hash**
（`App.6ee95898.js`），而且都在 asar 里。

**⇒ 只看源码引用会得出「缺失 chunk / 定时炸弹」的错误结论（我这次差点误判）。**

**✅ 正确判据**：
```bash
# 1. 提取真机日志里实际请求的资源（B 站前端自己会打印）
grep -o '\[Index\]\[Bilibili\] /assets/[^ ]*' hilog-app.txt | sort -u
# 2. 与 asar 里的文件清单比对（递归 + asar 权威副本，见本节 1）
# 实测：125 个请求 → 125/125 全在 asar 里 ⇒ 不是缺失
```

**结论**：`render/index.html` 里那 10 个「缺失 chunk」（`App.6cc4ac06.js` 等）
是构建中间产物的旧引用，**真机从未请求，不是隐患**。三个历史版本都这样。详见
`sessions/2026-12-08-missing-chunks-verdict.md`。


## 4. 迁移后必须检查「入口 bundle 的静态 import 是否自洽」

`verify_patches.py` 从 `index.html` 反查入口文件名，**只验入口 chain 的锚点，
不验入口 bundle 静态 import 的 chunk 是否都在**。
⇒ v1.21 那种「入口换了、assets 没换」的半迁移能通过 67/67，**装机却白屏**。

**✅ 每次迁移后加跑**（详见 `sessions/2026-12-08-halfmigration-fix.md`）：
```python
# 解析 index.html 入口 → 读入口 bundle → 提取静态 import → 确认都在 asar
entry = re.search(r'src="\./assets/(index\.[\w]+\.js)"', html).group(1)
js = asar_text('render/assets/'+entry)
imps = set(a or b for a,b in re.findall(r'from"(\./[\w.\-]+\.js)"|import"(\./[\w.\-]+\.js)"', js))
miss = [x for x in imps if 'render/assets/'+x[2:] not in asar_files]
assert not miss, f'入口不自洽，装机必白屏！缺 {miss}'
```

**重建 ASAR 时的铁律**：`offset` 必须按排序后的 keys **累加重算**，不能沿用旧节点值，
否则内容错位（读取大小对不上）。见 `tools/rebuild_selfconsistent_asar.py`。


## 5. ASAR 读写：只用 `tools/patch_asar.py`，**禁止手算 data_start**

2026-12-10 踩过的连环坑，一次记清：

| 我当时的错误做法 | 真相 |
|---|---|
| `data_start = 16 + json_len` | ❌ 正确是 `data_start = 8 + header_buf_len`（`raw[4:8]`） |
| 「data_start 必须 4 字节对齐」 | ❌ **上游 v1.20/v1.21 原版都不对齐**（2043603 / 2046011），照样能用 |
| 「integrity.hash 与内容不符 ⇒ 包坏了」 | ❌ **运行时不校验 integrity**，只看 size+offset |

**✅ 唯一正确姿势**：
```python
import sys; sys.path.insert(0,'tools')
import patch_asar as pa
raw, hdr, ds = pa.parse_asar(path)          # ← 权威解析，别自己算
n = pa.node_get(hdr, 'render/index.html')
data = raw[ds+int(n['offset']): ds+int(n['offset'])+int(n['size'])]
```

**重建 ASAR 时**：offset 必须按排序后的 keys **累加重算**。
头部 4 个 u32 = `4 / len(hp)+8 / len(hp)+4 / len(payload)`，其中 `hp = payload + pad`。

## 6. 迁移/重建后必须检查**两个**入口的自洽性

**只验 `index.html` 不够，`player.html` 也要验。**
2026-12-10：只验了 index 就宣布「自洽通过」，结果视频页坏——因为 player 侧有独立的 chunk 引用集。

```python
for html in ['render/index.html', 'render/player.html']:
    refs = re.findall(r'(?:src|href)="\./assets/([\w.\-]+\.(?:js|css))"', asar_text(html))
    miss = [r for r in refs if not exists('render/assets/' + r)]
    assert not miss, f'{html} 引用不全：{miss}'
```
实测基线：index 23 项 / player 29 项，均应为 0 缺失。

## 7. 换 player 外壳时，必须与 `lib/core.js` 的版本配套

2026-12-10 视频页坏的真因：**player 外壳用了 v1.20 改造来的旧版，`core.js` 却是 v1.21 的**。
- v1.20：外壳 `player.91b34bf1.js` + core.js 10,097,755
- v1.21：外壳 `player.85126c77.js` + core.js 10,098,199

**⇒ 换内核就必须换配套外壳；我们的补丁只保留注释标记即可**
（上游 v1.21 已自己实现 winbtn 排序 / 移除 renderLimit）。

## 8. 🔴 「黑屏但页面加载完了」= 查 JS 绑定函数是否注册（2026-12-10 实测）

**判断顺序（别跳步）**：

1. **先证明页面加载了**：`grep -a -E 'splashReady|probe event|csshide' logs/hilog*.txt`
   有 `splashReady broadcast` + 路由 + 标题 + `/assets/*` 持续加载 ⇒ JS 层没问题，别再查 asar。
2. **再看窗口/surface 是否建了**：`grep -E 'Main window created|Get surface id'`
   都有 ⇒ 不是「没建 surface」，是 **surface 没被填内容**。
3. **对比新旧包的 XComponent 路径**：

   | 标记 | 普通 XComponent | 同层渲染（NodeHandle） |
   |---|---|---|
   | `XComponentManager::Initialize idStr: browserN:xcomponent` | **有** | **无** |
   | `NodeHandleImpl Initialize success` | 无 | **有** |
   | 页面 | `pages/Index` | `pages/NodeHandleWindow`（`ContentSlot`） |

4. **查 NodeContent 的「存」和「取」两端**：
   ```bash
   grep -rn 'addNodeContent' --include='*.ets' .   # 存
   grep -rn 'getNodeContent' --include='*.ets' .   # 取
   ```
   **只存不取 = 黑屏。** 取的那一侧在上游是 `AppWindowAdapter.bind()`，
   再由 `AppWindow.Bind` / `AppWindow.UnBind` 暴露给 libadapter（C++ 侧靠这两个函数拿 NodeContent）。

**⚠️ 最毒的一点：日志里一个字报错都没有。**
因为「找不到 node content」那个 warn 在**你没搬过来的方法里** —— 函数都不存在，
C++ 调不到，自然不会打日志。**「日志没报错」≠「没出错」，缺函数是静默的。**

**批量自查命令**（找上游有、我们缺的绑定）：
```bash
P=/data/storage/el2/base/haps/entry/files/cpf_probe/libelectron/ohos_hap
O=codes/bilibili-electron-HarmonyOS
for f in $(ls "$P/web_engine/src/main/ets/jsbindings/"); do
  [ -f "$O/web_engine/src/main/ets/jsbindings/$f" ] || continue
  comm -23 \
    <(grep -o 'bindFunction("[^"]*"' "$P/web_engine/src/main/ets/jsbindings/$f" | sort -u) \
    <(grep -o 'bindFunction("[^"]*"' "$O/web_engine/src/main/ets/jsbindings/$f" | sort -u) \
  | sed "s|^|$f MISSING |"
done
```
2026-12-10 实跑结果：缺 22 个（`AppWindow.Bind`/`UnBind` 是致命的，其余不影响显示）。

## 3. `find / -xdev` 在本机**找不到用户数据**

`-xdev` = 不跨文件系统。本机实测：
```
stat -c "%d %n" /                                        → 14  /
stat -c "%d %n" $HOME                                    → 66699 ...
```
`/` 是 tmpfs（设备 14），`$HOME` 在 `/data/storage/el2/...`（设备 66699），**是两个文件系统**。
⇒ **`find / -xdev` 物理上跳不进 `$HOME`**，会返回空，误判"文件不存在"。

**✅ 正确做法**：直接查 `$HOME` 或用 `find / -xdev` **再加** `find $HOME`；
或干脆去掉 `-xdev`（慢但全）。判断"某个产物在不在"时，**先 `ls` 目标路径**，别只靠 `find`。

---

# 一之三、🆕 「装上去启动即退出」首查项（官方原文）

来自 CPF-Electron `prepare_hap_resources.sh` 注释：

> ```
> # resources/resfile/resources/app 是被 electron 加载的应用目录。漏了它，
> # electron 起来无 app 可加载 → JS 侧 app.exit(1) → appspawn 判为
> # "Unexpected call: exit(1)" 直接 SIGABRT，表现为装到设备上启动即退出。
> ```

**⇒ 看到 `Unexpected call: exit(1)` 或「装上就退出」，第一件事查
`resfile/resources/` 下有没有 `app/`（和 `app.asar`）。**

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

**先直跑，失败再变通。** 2026-12-06 实测 `python3 tools/verify_patches.py` **直跑成功**（rc=0，63/63），
`verify_hap.py` / `read_asar.py` / `asar_grep.py` 也都正常。早前记录的"桥调用失败"是**偶发**
（内嵌运行时重启/token 失效期间），不是常态。

```bash
# 先这样跑（大多数时候没问题）
python3 tools/verify_patches.py --expect-md5 5e5c635d

# 报「python3：桥调用失败（端点不可达或 token 失效）」时，用 runpy 变通：
cd /storage/Users/currentUser/Documents/codes/bilibili_hmos
python3 -c "import os,runpy,sys
os.chdir('/storage/Users/currentUser/Documents/codes/bilibili_hmos')
sys.argv=['x','--expect-md5','5e5c635d']
runpy.run_path('tools/verify_patches.py', run_name='__main__')"
```

> ⚠️ `sys.argv[0]` 要填个占位（`'x'`），**不要把脚本名塞进 argv[0] 后面的位置**，
> 那会被 argparse 当成位置参数。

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

## 3.0 🔴 上游迁移三条硬教训（2026-12-07 v1.21 迁移实测）

### ① `merge3.py` 对 `main/app.js` **完全不可用**

```
现象：15 处 MISS，5 个补丁标记全部丢失
根因：app.js 是 814,130 字符 / 只有 10 行。merge3 靠"按 ;{}> 和换行切伪行"，
      这种形态下上下文窗口（K=14）完全失效，整个文件被当成 1 个大块。
```

**⇒ `main/app.js` 必须手工逐段重落**，不能用三方合并。
这就是 11-27 那次静默丢 5 个补丁的同一个坑。

**防呆**：不看 MISS 数，看**每个补丁标记的出现次数**（`grep -c 'fix(xxx)'`）。

### ② 提取补丁块必须包含 `catch`

只截 `try{...}` 会丢后面的 `catch(e){}` ⇒ `SyntaxError: Missing catch or finally after try`。

**正确做法**：配平 `}` 后**向后看是否紧跟 `catch`/`finally`**，一并纳入。

### ③ 注释里别照抄被断言的代码原文

退役注释里写 `slice(0,renderLimit)`，会被 `verify_patches` 当成真实代码匹配到，
导致"明明已移除却断言通过/失败"的误判。

### ④ `patch_asar.py` 只能替换、不能新增

上游版本升级时 render 的 hash 文件名会变 ⇒ 是新文件，`patch_asar.py` 报 `KeyError`。
需要另写能新增文件的脚本（2026-12-07 临时版在 `/tmp/mig121/asar_add.py`，
待并入 `tools/`）。asar 格式见 `tools/patch_asar.py` 头注释。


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
export PROJ=/storage/Users/currentUser/Documents/codes/bilibili_hmos
cd $PROJ/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources

vim app/main/assets/media-bridge-snippet.js
unset NODE_OPTIONS; node --check app/main/assets/media-bridge-snippet.js

# 拼装：用绝对路径，别数 ../ 层数（从 resources/ 到 tools/ 要 8 层，数错就是 FileNotFound）
python3 -c "
h=open('$PROJ/tools/preload_header.bin','rb').read()
s=open('app/main/assets/media-bridge-snippet.js','rb').read()
open('/tmp/p.js','wb').write(h+s)
print('preload =', len(h), '+', len(s), '=', len(h)+len(s), 'B')"
node --check /tmp/p.js

python3 $PROJ/tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/p.js --dry-run
python3 $PROJ/tools/patch_asar.py app.asar main/assets/bili-preload.js /tmp/p.js
cp /tmp/p.js app/main/assets/bili-preload.js        # 同步磁盘副本
python3 $PROJ/tools/verify_patches.py                # 必须仍全绿（当前 63/63）

# ⚠️ 别忘！patch_asar 的自动备份落在构建源目录，不清走会打进 HAP（曾多带 155MB×2）
mv app.asar.bak-* $PROJ/tools/backups/ 2>/dev/null || true
```

- **改哪段必须回源哪段**，否则下次重建会冲掉（10-17 踩过一次）。
- `verify_patches.py` 的 4 条构建链断言会抓：header 是否 preload 精确前缀、snippet 是否等于尾部、
  能否逐字节还原、磁盘副本是否一致。**任一失败 = 有人绕过 snippet 改了 preload。**

## 3.3 asar 修改的三条铁律

1. 改前后都跑 `verify_patches.py`，绿了才动、绿了才收工。
2. `patch_asar.py` 会整包重写全部 offset + integrity（**未改文件只随机抽 3 个校验**），
   所以改完必须自己再跑一次全量 `verify_patches`。
3. 备份链在 `tools/backups/app.asar.bak-<md5前8>`（2026-12-06 实测 **6.9GB / 181 文件，其中 asar 整包 99 份**），**不要擅自删**——这是唯一回滚手段。

## 3.4 🔴🔴 `patch_asar.py` 的备份会留在 resfile 里，必须手动移走

`patch_asar.py` 把备份写在**同目录**：`resfile/resources/app.asar.bak-<md5>`。
**这个目录整个会被打进 HAP。**

2026-12-10 实测：没移走的情况下构建，HAP 从 **317MB 涨到 395MB**（+78MB，等于多塞了一份 asar）。
`verify_hap.py` **查不出来**（它比的是 HAP 内 `resources/app.asar` 与构建源，多出来的 `.bak` 它不管）。

```bash
# 构建前必须做
find codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile -name '*.bak*' -exec mv {} tools/backups/ \;
# 构建后核对体积（正常约 317MB；>330MB 说明塞了多余 asar）
ls -la codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap
unzip -l .../electron-default-signed.hap | grep -c bak   # 必须是 0
```

## 3.5 🔴 断言要断言「行为」，不能断言「我说我做了」

2026-12-10 实测事故：`verify_patches.py` 里 `theme-fix` / `theme-fix2` 只检查注释标记
`feat(theme-fix` 是否存在。结果出包时**标记在、1,538 字节的真实 CSS 规则全丢**，
`verify_patches` 照样报 **67/67 通过（假绿）**。

症状：浅色主题下播放页全屏/留白区重新露白（主人 10-17 反馈过两次的老问题复发）。

**已加固**（`tools/verify_patches.py`）：改为「标记 + 规则」双判

```python
# 坏
regex(f_css, r'feat\(theme-fix', '标记')
# 好：同时要求选择器数量 + 声明块存在
has_mark and t.count('bili_fullscreen') >= 5 and 'bpx-player-video-wrap video{background-color:#000!important}' in t
```

**通用原则**：凡"我们插入了一段代码/样式"的补丁，断言必须检查**那段代码/样式本身的特征**，
而不是只检查旁边那行说明文字。注释是零成本的，谁都能贴。

## 3.6 入口自洽检查要**递归**，不能只查 HTML 直接引用

白屏排查的三层检查，缺一层都可能误判「绿」：

| 层级 | 查什么 | 2026-12-10 教训 |
|---|---|---|
| L1 | `index.html` / `player.html` 直接引用的资源是否存在 | 交接只查了 index.html，漏了 player.html |
| L2 | 入口 JS 的**静态 import** 是否都存在 | 半迁移 bug 就死在这层（`index.2868c994.js` import 了 10 个不存在的 chunk） |
| L3 | 入口 JS 里 `"./xxx.js"` 形式的**动态 chunk 提示**是否都存在 | 本层目前两个入口都是 0 缺失 |

⚠️ **别把 vite 的预加载提示数组当成依赖**。`import("./Foo.js")` 后面跟的
`["assets/Foo.js","assets/Foo.css",...]` 是**预加载提示**，里面的 hash 可能本就不存在
（那是构建期名单，不是运行时必需）。按它判会得到一堆假"缺失"——
我第一次扫就误报了 70 个。

**正确做法**：只认 `from"./x.js"` / `import"./x.js"` / `import("./x.js")` 三种形态。

---

# 四、日志与测量（**踩坑最密集的领域**）

## 4.0 🔴🔴 崩溃排查第一原则：**先看 cppcrash / jscrash，再看 hilog**

2026-12-10 惨痛教训：主人导出的日志包里**一直同时包含**
`cppcrash-*.log`（C++ 崩溃，含完整堆栈）和 `jscrash-*.log`（JS 崩溃，含 JS 栈 + HybridStack），
而我连续 4 轮只看 `This PC-*-hilog.txt`，靠零散日志猜，浪费了主人大量时间。

```bash
# 第一步，永远是这个
ls -t logs/cppcrash-*.log logs/jscrash-*.log 2>/dev/null | head -3
# 看关键行
grep -a -E 'Reason:|LastFatalMessage:|^#[0-9]' <最新那个> | head -20
```

| 文件 | 内容 | 何时用 |
|---|---|---|
| `cppcrash-*.log` | C++ 崩溃：`Reason:`（信号）、`LastFatalMessage:`、**完整 native 堆栈（带 so 名 + BuildID）**、内存映射 | 进程直接没了 / SIGSEGV / SIGABRT / SIGTRAP |
| `jscrash-*.log` | JS 异常：`Error name/message`、**完整 JS 堆栈（带 .ets 行号）**、HybridStack | 页面崩 / 服务找不到 / 未捕获异常 |
| `This PC-*-hilog.txt` | 运行日志 | **只在上面两个看不出问题时**用来补充上下文 |

**判据速查**：
- `SIGTRAP(5)` → 通常是 `CHECK()` / 断言（Chromium 侧）
- `SIGABRT(6)` + `std::__libcpp_verbose_abort` → libc++ 硬断言
- jscrash + `Error message: No matching bindings found for serviceIdentifier: X` → **Inversify DI 没注册 X**

## 4.0.1 反汇编要对 BuildID

崩溃堆栈里 so 后面括号内是 BuildID，**必须**与 unstripped 参照版一致才能对着看：

```bash
readelf -n <unstripped.so> | grep 'Build ID'
# 与堆栈里 libadapter.so(312b4460...) 的括号值比对
```

本项目的 unstripped 参照版：
`/data/storage/el2/base/haps/entry/files/cpf_probe/libelectron/lib.unstripped/{libelectron,libadapter}.so`

## 4.0.2 别用 `find / -xdev`

`/storage` 与 `/data` 是**不同挂载点**，`-xdev` 会漏搜 `/data` 下的 DSH 私有目录
（v34.8.6 的解包产物就一直在 `/data/storage/el2/base/haps/entry/files/cpf_probe/`）。
我曾因此误判"包不存在、数据是编的"，白写一份错误回执。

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
| **`hilog-app.txt` 看不到渲染子进程（🔴 2026-12-06 新发现）** | 渲染子进程名是 **`os_electron:Native_libadapter1`**，行首 `E A00000/os_electron:Native_libadapter1/chromium:`，**不含 "bilibili" 也不含 "Electron"**，被 `gather-logs.sh:139` 的 grep 全部丢弃。实测：同一份日志，原模式 55,248 行，加上 `os_electron` 后 **547,696 行**。`DequeueOutput failed` 在 app 日志 **0 次**、full 日志 **101 次**。**⇒ 以后排查解码/GPU/卡顿必须同时 grep `hilog-full.txt`** |
| **探针 0 次 ≠ 没执行** | 可能被开关关掉了（`METHOD_LOG_ENABLED=false` / `PERF_DIAG=false` / `PERF_SAMPLE_ENABLED=false` / `DL_PROBE=false`），也可能**这个探针名根本不存在**（见下） |
| 🔴 **解码器报错 ≠ 用户卡顿**（2026-12-07 实测） | `DequeueOutput failed` 94 次里**只有 5 次**对应真卡死（位置冻结）。其余 89 次位置持续推进（每 5s +5~6s），用户无感。**判真卡顿要看 guard 探针命中（nudge/fired），不是看解码器报错数** |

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

## 5.0 硬性约束（不可违反，来自实测）

| 项 | 约束 |
|---|---|
| **版本号** | 🔴 **只有主人能下令改**。`versionName=1.20.0.2101` / `versionCode=102002101`，唯一源 `AppScope/app.json5`，name/code 必须同步。规则：前三段跟上游，第四段 `2101`＝大｜中｜小。细则 → [`reference/平板交互适配-2026-10-18.md`](reference/平板交互适配-2026-10-18.md) §四 |
| **DevEco 版本** | 已升到 **26.0.1** ⇒ `compileSdkVersion` 必须 `26.0.1`（target 仍 `26.0.0`），否则 hvigor 报 `00303313` |
| **系统三键尺寸** | `DecorButtonStyle`：28vp / 间距 12vp / 右距 20vp；`getTitleButtonRect()` = **140vp** = 3×32 + 2×12 + 20。**CSS 让位以 140 为准** |
| **播控封面** | `mediaImage` **只认本地 uri** → 必须转成 PixelMap |
| **libelectron.so** | 155.8MB C++ 黑盒，**不可改**。瓶颈在它（如零拷贝缺失）就记"需上游配合" |

## 5.0.5 应用分身 userData 在哪看（主人 2026-12-07 问过）

应用分身（`feat(appclone)`）的 userData 路径形如：

```
/data/app/el2/100/base/com.bilibili.ohos_electron/files       ← 主应用
/data/app/el2/100/base/com.bilibili.ohos_electron1/files      ← 分身 1
/data/app/el2/100/base/com.bilibili.ohos_electron2/files      ← 分身 2
```

（App 视角是 `/data/storage/el2/base/files`，hdc 视角是上面那个绝对路径。）

**三种查看方式，按易用度排**：

1. **看日志（最简单，不用连设备）**：抓一次日志，在 `hilog-app.txt` 里搜
   `probe event: event=paths`，它会打出 `ud=` 和 `home=` 字段，直接显示该进程用的 userData 路径；
2. **看端口文件**：各分身的 `haps/electron/files/bridge_port.txt` 内容不同
   （主 23333、分身 +10 递增），侧面证明是独立进程独立沙箱；
3. **hdc 直接看**（需用户域权限，DSH 沙箱内不可用）：
   ```bash
   hdc shell ls /data/app/el2/100/base/ | grep bilibili
   ```

**判定标准**：两个分身若 userData 路径**相同**，Cookie/登录态会打架——
那时需要 `app.setPath('userData', ...)` 加分身后缀（属 asar 改动）。

> 2026-12-07 主人反馈「下载目录、软件内单独设置都正常」⇒ **大概率已隔离**，
> 但未逐项核对过 `probe=paths` 的实际路径值。

---


## 5.1 API 与陷阱

- **API 用法一律以 API 26 官方文档 / 本地 d.ts 为准**，禁止凭记忆写：
  `/storage/Users/currentUser/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/ets/api/*.d.ts`
- 已知 SDK 陷阱：
  - `getWindowStatus()` **同步**返回；
  - **没有 `setWindowRect`**，用 `moveWindowTo + resize`；
  - 避免 `arr.sort(回调)` / `TypedArray.slice` / `Map.forEach`（改手写循环）；
  - 不要依赖 socket `clientId` 唯一性（自己自增编号）。
- 改完至少做：`tsc` 增量检查（预存 TS2307/TS2552 是噪音，看 **TS1xxx** 与新增错误）+ 剥注释后括号平衡。

## 5.2 关键模块

| 文件 | 行数 | 负责 |
|---|---|---|
| `WebAbility.ets` | 1097 | n8/13/17/18/21/25 防护、`fix(s1)` 轮询上限、n26/n27 尺寸节流、close-scope |
| `AppWindowAdapter.ets` | 1383 | `fix(boot-smooth)` 15s 几何锁、`fix(live-center v3/v3.1)` 死区+限次、`fix(center-up v4)`、`fix(pad-crash-*)`、`fix(fs-exit)` 系列、`dropWindowCaches` |
| `MediaSessionAdapter.ets` | 1930 | 媒体桥服务端、端口分段、长轮询、hidebug/PERF_SAMPLE、DL_PROBE |
| `ShareMetaService.ets` | 1502 | 碰一碰元数据/缩略图（**在 utils/ 不是 adapter/**） |
| `SystemFloatingWindowAdapter.ets` | 389 | n27 浮动窗节流 |
| `ContinuationShareAdapter.ets` | — | 应用接续 / 分享投递 |
| `electron/pages/Index.ets` | 356 | splash 层、400ms 交接定时器 |
| `QuickBarProgress.ets` / `QuickBarTasks.ets` | — | Dock 进度条 / 快捷任务 |

**规模**：`.ets` 共 **145 个**（`web_engine` 117 / `electron` 16 / 其它 12）。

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
