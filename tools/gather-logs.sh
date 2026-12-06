#!/bin/sh
# gather-logs.sh — 一键导出 bilibili_hmos 真机诊断日志（本项目自研）
#
# 为什么必须在你自己的系统终端里跑：
#   hdc 需要用户域/USB 权限，DSH 沙箱里起不来（会报 usb/uds 相关错误）。
#
# 用法（在项目根目录）：
#   sh tools/gather-logs.sh                 # 事后抓（默认输出到 logs/export-<时间戳>/）
#   sh tools/gather-logs.sh /path/to/out    # 指定输出目录
#   TAIL=60000 sh tools/gather-logs.sh      # 拉更多 hilog（默认 40000 行）
#   HDC=/path/to/hdc sh tools/gather-logs.sh
#
# ⭐ **要看一整段使用会话，必须用流式模式**（2026-11-27 实测教训）：
#   sh tools/gather-logs.sh --start         # 开始后台流式抓（边用边抓）
#   ... 正常用 B 站（看视频、切窗、托盘…）...
#   sh tools/gather-logs.sh --stop          # 停止 + 打包
#   为什么：本机 hilog 环形缓冲只有 ~1MB（约 10 秒！），事后 `hilog -x` 只能拿到
#   最后几秒；20:37 那份导出 7293 行里应用日志只有 3 行，等于没抓。
#
# 采集内容：
#   1) hilog（流式模式：整段会话；事后模式：环形缓冲最后 ~10 秒）
#      → hilog-full.txt（原始）
#      + hilog-app.txt（主进程/ArkTS，推荐先看这个）
#      + hilog-render.txt / hilog-render-err.txt（渲染子进程，解码器/GPU，卡顿看这个）
#   2) Electron 主进程日志：<userData>/logs/main.log（electron-log）+ 轮转文件
#   3) 状态文件：.runtime / bilibili-flags.conf / bridge_port.txt / logs 目录清单
#   4) 设备与版本信息
#   5) 整个目录打 tar.gz，路径最后打印
#
# 复现“冷启动白色小窗”时：冷启动 → 看到小窗 → 立刻跑本脚本（hilog 会保留启动段）。

BUNDLE=com.bilibili.ohos_electron
PROJECT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
MODE=once
case "${1:-}" in
  --start) MODE=start; shift ;;
  --stop)  MODE=stop;  shift ;;
esac
OUT=${1:-"$PROJECT/logs/export-$(date +%Y%m%d-%H%M%S)"}
TAIL=${TAIL:-40000}
LIVE_DIR="$PROJECT/logs/.live"

HDC=${HDC:-$(command -v hdc 2>/dev/null || true)}
if [ -z "$HDC" ] || [ ! -x "$HDC" ]; then
  for c in "$HOME/.harmonybrew/bin/hdc" \
           /data/service/hnp/hmos-clt.org/hmos-clt_1.0.0/sdk/default/openharmony/toolchains/hdc; do
    if [ -x "$c" ]; then HDC=$c; break; fi
  done
fi
if [ -z "$HDC" ] || [ ! -x "$HDC" ]; then
  echo "!! 找不到 hdc。请显式指定：" >&2
  echo "   HDC=<命令行工具>/sdk/default/openharmony/toolchains/hdc sh tools/gather-logs.sh" >&2
  exit 2
fi

# ---- 流式模式：--start ----
if [ "$MODE" = start ]; then
  mkdir -p "$LIVE_DIR" || exit 2
  if [ -f "$LIVE_DIR/pid" ] && kill -0 "$(cat "$LIVE_DIR/pid")" 2>/dev/null; then
    echo "!! 已经在抓取中（PID $(cat "$LIVE_DIR/pid")）。结束请先跑： sh tools/gather-logs.sh --stop" >&2
    exit 1
  fi
  : >"$LIVE_DIR/hilog-live.txt"
  # setsid：脱离当前终端的会话，关掉终端也不会断（没有 setsid 就用 nohup 兜底）
  if command -v setsid >/dev/null 2>&1; then
    setsid nohup "$HDC" shell "hilog" >>"$LIVE_DIR/hilog-live.txt" 2>&1 &
  else
    nohup "$HDC" shell "hilog" >>"$LIVE_DIR/hilog-live.txt" 2>&1 &
  fi
  echo $! >"$LIVE_DIR/pid"
  date '+%Y-%m-%d %H:%M:%S %z' >"$LIVE_DIR/started"
  echo "✅ 已开始流式抓取（PID $(cat "$LIVE_DIR/pid")）"
  echo "   设备日志 -> $LIVE_DIR/hilog-live.txt"
  echo "   现在正常用 B 站（看视频/切窗/托盘都行）；结束后跑："
  echo "     sh tools/gather-logs.sh --stop"
  exit 0
fi

# ---- 流式模式：--stop（先停流，再走正常打包流程） ----
SKIP_HILOG=0
if [ "$MODE" = stop ]; then
  if [ -f "$LIVE_DIR/pid" ]; then
    LPID=$(cat "$LIVE_DIR/pid")
    kill "$LPID" 2>/dev/null || true
    for _i in 1 2 3 4 5; do kill -0 "$LPID" 2>/dev/null || break; sleep 1; done
    kill -9 "$LPID" 2>/dev/null || true
    rm -f "$LIVE_DIR/pid"
    echo "== 已停止流式抓取（PID $LPID） =="
  else
    echo "!! 没找到正在进行的抓取（$LIVE_DIR/pid 不存在），将回退到事后抓取" >&2
  fi
fi

mkdir -p "$OUT" || exit 2

if [ "$MODE" = stop ] && [ -s "$LIVE_DIR/hilog-live.txt" ]; then
  cp "$LIVE_DIR/hilog-live.txt" "$OUT/hilog-full.txt"
  echo "   [live] 流式日志 $(wc -l <"$OUT/hilog-full.txt") 行 -> hilog-full.txt"
  SKIP_HILOG=1
fi

echo "== 设备 =="
"$HDC" list targets 2>/dev/null | sed -n '1,5p' | tee "$OUT/devices.txt"
if ! "$HDC" list targets 2>/dev/null | grep -q .; then
  echo "!! hdc 没有发现设备：请在系统终端里确认 hdc 可用（本脚本不负责启动 hdc server）。" >&2
fi

echo "== hilog =="
if [ "$SKIP_HILOG" = 1 ]; then
  echo "   跳过采集（已用 --start/--stop 的流式日志）"
else
NODE=$(command -v node 2>/dev/null || true)
if [ -z "$NODE" ] && [ -x "$HOME/.harmonybrew/bin/node" ]; then NODE="$HOME/.harmonybrew/bin/node"; fi
CLI=${DEVECO_CLI:-"$HOME/.harmonybrew/lib/node_modules/@deveco/deveco-code/node_modules/@deveco/deveco-cli/cli.js"}
GOT=0
# 先抓全量 hilog（安全网：即使 devecocli 的过滤/级别有问题，全量缓冲里也有应用 info 日志）
echo "   抓全量 hdc shell hilog -x"
"$HDC" shell "hilog -x" >"$OUT/hilog-full.txt" 2>>"$OUT/hilog.err" || true
[ -s "$OUT/hilog-full.txt" ] && GOT=1

if [ -n "$NODE" ] && [ -f "$CLI" ]; then
  # fix(gather-logs v2, 2026-11-27): 加 --level D。v1 没给级别时只拿到最后 16 行 W/E 系统日志，
  # 应用 info 级启动日志（[WebEngine]/[Index]/[PlayerService]）全丢——排查冷启动等于没抓。
  echo "   使用 devecocli log --bundle-name $BUNDLE --level D --tail $TAIL"
  if "$NODE" "$CLI" log --bundle-name "$BUNDLE" --level D --tail "$TAIL" >"$OUT/hilog-bilibili.txt" 2>>"$OUT/hilog.err"; then
    if [ -s "$OUT/hilog-bilibili.txt" ]; then
      GOT=1
      if ! grep -q "WebEngine\|PlayerService\|\[Index\]\|MediaSession" "$OUT/hilog-bilibili.txt" 2>/dev/null; then
        echo "   [warn] hilog-bilibili.txt 里没看到应用 info 日志，请看 hilog-full.txt"
      fi
    fi
  fi
else
  echo "   没找到 node/devecocli，只靠 hilog-full.txt"
fi
[ "$GOT" = 1 ] && echo "   [ok] hilog 已保存（hilog-full.txt + hilog-bilibili.txt）" || echo "   [warn] hilog 为空，见 $OUT/hilog.err"
fi  # /SKIP_HILOG

# 应用相关行单独抽一份：全量 hilog 里 99% 是系统噪音，先看这个
#
# fix(gather-logs v4, 2026-12-06): 渲染子进程的日志此前被整体丢弃。
#   现象：hilog-app.txt 里解码器错误一条都没有，但 full 日志里 115 条
#         `OhosVideoDecoder::DequeueOutput failed`。
#   根因：渲染子进程的进程名是 `os_electron:Native_libadapter1`，行首形如
#         `E A00000/os_electron:Native_libadapter1/chromium: ...`，
#         既不含 "bilibili" 也不含 "Electron"（是 os_electron，小写 s、
#         且 "/" 前就被截断），所以下面那条 grep 一条都匹配不到。
#   实测：同一份日志，原模式 55,248 行 → 加上 os_electron 后 547,696 行（10 倍）。
#   修法：不把它们混进 hilog-app.txt（23 万行会淹没主进程信息），
#         单独出 hilog-render.txt；hilog-app.txt 保持原口径。
#         另外补一份 hilog-render-err.txt 只装 E 级，抓卡顿时先看这个。
if [ -s "$OUT/hilog-full.txt" ]; then
  grep -E "bilibili|WebEngine|MediaSession|AppWindow|PlayerService|\[Index\]|statusBar|ShareMeta|Electron|JsEnv" \
    "$OUT/hilog-full.txt" >"$OUT/hilog-app.txt" 2>/dev/null || true

  # 渲染子进程（解码器 / GPU / chromium）—— 卡顿排查的关键证据在这里
  grep -a "os_electron:Native_libadapter" \
    "$OUT/hilog-full.txt" >"$OUT/hilog-render.txt" 2>/dev/null || true
  if [ -s "$OUT/hilog-render.txt" ]; then
    grep -a " E " "$OUT/hilog-render.txt" >"$OUT/hilog-render-err.txt" 2>/dev/null || true
  fi

  if [ -s "$OUT/hilog-app.txt" ]; then
    echo "   [ok] 应用相关行 $(wc -l <"$OUT/hilog-app.txt") 行 -> hilog-app.txt"
  else
    echo "   [warn] hilog-app.txt 为空：这段窗口里应用没打日志（或日志已被缓冲冲掉）"
  fi

  if [ -s "$OUT/hilog-render.txt" ]; then
    echo "   [ok] 渲染子进程 $(wc -l <"$OUT/hilog-render.txt") 行 -> hilog-render.txt"
    if [ -s "$OUT/hilog-render-err.txt" ]; then
      echo "        其中 E 级 $(wc -l <"$OUT/hilog-render-err.txt") 行 -> hilog-render-err.txt"
      # 解码器僵死是播放卡顿的根因，出现就必须大声提示
      # 注意只数 "DequeueOutput failed"：同前缀的 "DequeueOutputBuffer ... End of stream"
      # 是 W 级正常收尾，那不是故障。
      N_DEC=$(grep -ac "DequeueOutput failed" "$OUT/hilog-render-err.txt" 2>/dev/null || echo 0)
      if [ "$N_DEC" -gt 0 ] 2>/dev/null; then
        echo "   [!!] 解码器僵死 DequeueOutput failed ×$N_DEC —— 播放卡顿证据，见 hilog-render-err.txt"
      fi
    fi
  else
    echo "   [warn] 没抓到渲染子进程日志（os_electron:Native_libadapter*）："
    echo "          可能这段窗口里没开播放窗，或 hilog 缓冲已被冲掉"
  fi
fi

# 设备上的应用数据根：App 视角 /data/storage/el2/base → hdc 视角 /data/app/el2/100/base/<bundle>
ROOT="/data/app/el2/100/base/$BUNDLE"
USERDATA="$ROOT/files"                 # app.getPath('userData')（日志实测为 /data/storage/el2/base/files）
HAPFILES="$ROOT/haps/electron/files"   # ArkTS context.filesDir

pull() {
  remote="$1"; name="$2"
  if "$HDC" file recv "$remote" "$OUT/$name" >/dev/null 2>&1 && [ -s "$OUT/$name" ]; then
    echo "   [file] $name"
    return 0
  fi
  # fix(gather-logs v3, 2026-11-27): 应用私有目录（files/logs 等）普通 shell 是
  # Permission denied（20:51 那份日志 main.log 就因此没拿到），但 hdc 支持
  # `shell -b <bundle>` 以应用身份执行——main.log 只能靠这条路。
  if "$HDC" shell -b "$BUNDLE" "cat $remote" >"$OUT/$name" 2>/dev/null && [ -s "$OUT/$name" ]; then
    echo "   [cat-b] $name"
    return 0
  fi
  if "$HDC" shell "cat $remote" >"$OUT/$name" 2>/dev/null && [ -s "$OUT/$name" ]; then
    echo "   [cat ] $name"
    return 0
  fi
  rm -f "$OUT/$name"
  echo "   [skip] $name"
  return 1
}

echo "== Electron 主进程日志（electron-log） =="
for n in main.log main.old.log main.log.1 renderer.log; do
  pull "$USERDATA/logs/$n" "$n" || true
done

echo "== 状态文件 =="
for pair in \
  "$USERDATA/.runtime:.runtime" \
  "$USERDATA/bilibili-flags.conf:bilibili-flags.conf" \
  "$HAPFILES/bridge_port.txt:bridge_port.txt"; do
  pull "${pair%%:*}" "${pair##*:}" || true
done

# logs / player 目录清单（不拉视频/封面等大文件）
{
  echo "## $USERDATA/logs"
  "$HDC" shell "ls -la $USERDATA/logs" 2>/dev/null || true
  echo
  echo "## $USERDATA/player"
  "$HDC" shell "ls -la $USERDATA/player" 2>/dev/null || true
  echo
  echo "## $HAPFILES"
  "$HDC" shell "ls -la $HAPFILES" 2>/dev/null || true
} >"$OUT/manifest.txt" 2>&1 || true

# 其他小的 *.log / *.json（只拉 <= 512KB 的，避免把 share_*.jpg 带回来）
for dir in "$USERDATA/logs" "$HAPFILES"; do
  names=$("$HDC" shell "ls -1 $dir" 2>/dev/null | tr -d '\r')
  for n in $names; do
    case "$n" in
      *.log|*.json|*.txt)
        pull "$dir/$n" "$(basename "$dir")__$n" || true
        ;;
    esac
  done
done

echo "== 设备信息 =="
{
  for p in const.product.model const.product.brand const.product.software.version \
           const.ohos.fullname const.ohos.apiversion; do
    printf '%s=' "$p"
    "$HDC" shell "param get $p" 2>/dev/null | tr -d '\r\n'
    echo
  done
  echo "bundle=$BUNDLE"
  echo "collected_at=$(date '+%Y-%m-%d %H:%M:%S %z')"
} >"$OUT/device-info.txt" 2>&1 || true

# 本地构建版本（给日志第一行“身份”用）
if [ -f "$PROJECT/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar" ]; then
  md5sum "$PROJECT/codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar" \
    >"$OUT/asar-md5.txt" 2>/dev/null || true
fi

ARCHIVE="${OUT%/}.tar.gz"
if tar -czf "$ARCHIVE" -C "$OUT" . 2>/dev/null; then
  echo
  echo "✅ 日志已导出：$ARCHIVE"
  echo "   目录：$OUT"
  echo "   把 tar.gz 发给本鲸鱼娘即可。阅读顺序："
  echo "     hilog-app.txt        —— 主进程/ArkTS 行为（窗口、托盘、桥、fs-exit…）"
  echo "     hilog-render-err.txt —— 渲染子进程 E 级（解码器僵死/GPU，卡顿看这个）"
  echo "     hilog-full.txt       —— 原始全量（前两个都找不到线索时再看）"
  echo "   下次要抓整段会话：先 --start，用完再 --stop（事后 dump 只有 ~10 秒）。"
else
  echo
  echo "✅ 日志已导出到目录：$OUT（tar 打包失败，直接发目录也行）"
fi