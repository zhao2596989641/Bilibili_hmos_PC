#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""一次性工具：以 v1.21 上游 asar 为基底，套用我们的补丁文件，生成自洽 asar。

背景（2026-12-08）：
    当前 a3365fcb 是「半迁移」坏状态 —— index.html/入口 bundle 是 v1.21 的
    (index.2868c994.js)，但 render/assets 目录还是 v1.20 的 (App.6ee95898.js 那套)。
    入口静态 import 的 10 个 chunk 在 asar 里不存在 → 装机必白屏。
    真机一直跑 v1.20 才没暴露。

修复思路：
    v1.21 上游原版 asar (v1.21.0-2-app.asar) 完全自洽（入口 13 个 import 全在）。
    以它为基底，只把我们真正改过的补丁文件覆写上去，其余全部用 v1.21 上游的。

输出：
    tools/backups/app.asar.selfconsistent-<md5前8位>  （备份，不覆盖主线）
    经人工/verify_patches 确认后再决定是否提升为主线 app.asar。

用法：
    python3 tools/rebuild_selfconsistent_asar.py [--out PATH]
"""
import argparse
import hashlib
import json
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import patch_asar as pa  # noqa: E402  ASAR 格式工具

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(PROJECT, 'codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources')
OURS = os.path.join(RES, 'app.asar')
BASE = os.path.join(PROJECT, 'resources/upstream-asar/v1.21.0-2-app.asar')

# 我们真正改过的文件（补丁体系白名单 + 实测差异）。
# 这些文件用「我们的版本」覆盖 v1.21 基底。
# 注意：v1.21 基底里的 index.2868c994.js / player.85126c77.js 与我们同名，
#       直接用我们的补丁版覆盖即可，补丁锚点不会丢。
OVERLAY = [
    'index.js',                                  # 根 entry（含 is-ohos backport）
    'main/app.js',                               # 主进程（含 fs-exit v3 等）
    'main/assets/bili-preload.js',               # preload（含 media-bridge snippet）
    'render/index.html',                         # 主窗口 HTML（hooks patch）
    'render/assets/index.2868c994.js',           # 主入口 bundle（A4/winbtn 等补丁）
    'render/assets/player.85126c77.js',          # 播放器 bundle（player 补丁）
    'render/assets/player.23a71ce3.css',         # 播放器 CSS（ico pin 等补丁）
]


def load(path):
    raw, header, ds = pa.parse_asar(path)
    files = {}
    def walk(node, prefix=''):
        for k, v in node.items():
            if 'files' in v:
                walk(v['files'], prefix + k + '/')
            else:
                files[prefix + k] = v
    walk(header.get('files', {}))
    return raw, header, ds, files


def content(raw, ds, files, key):
    n = files[key]
    off, size = int(n['offset']), int(n['size'])
    return raw[ds + off: ds + off + size]


def build(overlay, out_path):
    # 以 v1.21 上游为基底，收集所有文件内容
    b_raw, b_hdr, b_ds, b_files = load(BASE)
    o_raw, o_hdr, o_ds, o_files = load(OURS)

    entries = {}  # inner_path -> bytes
    for k in b_files:
        entries[k] = content(b_raw, b_ds, b_files, k)

    # 覆写我们的补丁文件
    applied, skipped = [], []
    for k in overlay:
        if k not in o_files:
            skipped.append((k, 'ours 中不存在'))
            continue
        if k not in entries:
            # 我们的文件在 v1.21 基底不存在（如旧 chunk）——跳过，不污染基底
            skipped.append((k, 'v1.21 基底中不存在，保留基底原样'))
            continue
        entries[k] = content(o_raw, o_ds, o_files, k)
        applied.append(k)

    # 排序保证确定性
    keys = sorted(entries)

    # 构造 header（复刻 patch_asar 的节点结构）。
    # ⚠️ 关键：offset 必须按 keys 排序后累加重算，不能沿用旧值 —— 否则内容错位。
    offsets = {}
    cur = 0
    for key in keys:
        offsets[key] = cur
        cur += len(entries[key])

    def make_node(key):
        data = entries[key]
        return {
            'size': len(data),
            'offset': str(offsets[key]),           # ← 重算的偏移
            'integrity': {
                'algorithm': 'SHA256',
                'hash': hashlib.sha256(data).hexdigest(),
                'blockSize': 4 * 1024 * 1024,
                'blocks': [hashlib.sha256(data[i:i + 4 * 1024 * 1024]).hexdigest()
                           for i in range(0, len(data), 4 * 1024 * 1024)],
            },
        }

    root = {'files': {}}
    for key in keys:
        node = make_node(key)
        parts = key.split('/')
        d = root['files']
        for p in parts[:-1]:
            d = d.setdefault(p, {'files': {}})['files']
        d[parts[-1]] = node

    payload = json.dumps(root, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    # pickle: [4]=4 [4:8]=headerBuf.length [8:12]=payload_size [12:16]=json_len
    pad = (-len(payload)) % 4
    header_buf = struct.pack('<IIII', 4, 8 + len(payload) + pad, 4 + len(payload) + pad, len(payload)) + payload + b'\0' * pad
    out = bytearray(header_buf)
    for key in keys:
        out.extend(entries[key])

    tmp = out_path + '.tmp'
    with open(tmp, 'wb') as f:
        f.write(out)
    os.replace(tmp, out_path)
    return applied, skipped, len(entries)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default=os.path.join(
        PROJECT, 'tools/backups/app.asar.selfconsistent'))
    args = ap.parse_args()
    applied, skipped, total = build(OVERLAY, args.out)
    md5 = hashlib.md5(open(args.out, 'rb').read()).hexdigest()
    print(f'已生成: {args.out}')
    print(f'  md5: {md5}')
    print(f'  文件总数: {total}')
    print(f'  覆写补丁文件 {len(applied)} 个: {applied}')
    print(f'  跳过 {len(skipped)} 个:')
    for k, why in skipped:
        print(f'    - {k}: {why}')


if __name__ == '__main__':
    main()
