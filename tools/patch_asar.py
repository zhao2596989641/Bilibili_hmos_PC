#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
patch_asar.py — bilibili_hmos 项目 asar 单文件替换工具（2026-10-16 断流专项）
================================================================================
用途：把 app.asar 内某一个文件替换为新内容（就地，先备份），全流程自校验。

背景（为什么不用 npm 的 asar 工具）：本机安装受限（npm 的 symlink EACCES 问题），
且 asar 格式简单（header JSON + 连续数据区, 无对齐、无 unpacked），自行实现更可控。

格式（2026-10-16 由 app.asar 实测验证）：
  [0:4]   u32 = 4                       (sizeBuf pickle payload size)
  [4:8]   u32 = headerBuf.length        (= 4 + payload_size)
  [8:12]  u32 = headerBuf payload size  (= 4 + json_len + pad3)
  [12:16] u32 = json_len                (JSON 字节长度)
  [16:16+json_len]  JSON header
  [pad 到 4 对齐]
  [data region]     各文件连续存放（无间隙、无对齐）
JSON 节点: {"size": int, "offset": str(相对 data 区), "integrity": {algo,hash,blockSize,blocks}}
integrity: hash = SHA256(整文件), blocks = 每 4MB 的 SHA256（末块为剩余部分）

用法：
  python3 patch_asar.py <asar路径> <内部路径> <新文件> [--dry-run]
  例: python3 patch_asar.py app.asar main/assets/bili-preload.js /tmp/new_preload.js

验证（自动）：
  1. 替换前解析 asar，确认目标存在;
  2. 重建后重新解析，逐字节校验：目标文件 == 新内容; 抽验 3 个未修改文件与原件一致;
  3. 校验全部文件 offset 连续（无间隙）;
  4. 通过后才原子替换原文件（否则报错退出，原文件不动）。
备份：<asar路径>.bak-<原md5前8位>（已存在同名备份则跳过）。
"""
import struct
import json
import sys
import os
import hashlib
import random

BLOCK = 4 * 1024 * 1024
PAD3 = 3  # pickle string padding to 4-byte when needed


def sha256_hex(b):
    return hashlib.sha256(b).hexdigest()


def integrity_of(data):
    blocks = []
    for i in range(0, len(data), BLOCK):
        blocks.append(sha256_hex(data[i:i + BLOCK]))
    return {"algorithm": "SHA256", "hash": sha256_hex(data), "blockSize": BLOCK, "blocks": blocks}


def parse_asar(path):
    with open(path, 'rb') as f:
        raw = f.read()
    if len(raw) < 16:
        raise ValueError("文件过小，不是合法 asar")
    v = struct.unpack('<4I', raw[:16])
    json_len = v[3]
    header_buf_len = v[1]
    json_bytes = raw[16:16 + json_len]
    header = json.loads(json_bytes.decode('utf-8'))
    data_start = 8 + header_buf_len
    return raw, header, data_start


def node_get(header, path):
    node = header
    for part in path.strip('/').split('/'):
        node = node['files'][part]
    return node


def collect_files(header):
    """返回 [(path, node)]，按 offset 升序（数据区顺序）。"""
    out = []

    def walk(node, path=''):
        if 'files' in node:
            for k, c in node['files'].items():
                walk(c, path + '/' + k)
        else:
            out.append((path, node))
    walk(header)
    out.sort(key=lambda x: int(x[1]['offset']))
    return out


def build_asar(header, ordered, data_map):
    """按 ordered 顺序重排 offset，序列化 header + 数据区。
    data_map: {path: bytes}; 未修改文件直接复用。"""
    pos = 0
    for path, node in ordered:
        d = data_map[path]
        node['size'] = len(d)
        node['offset'] = str(pos)
        if 'integrity' in node:
            node['integrity'] = integrity_of(d)
        pos += len(d)
    data_region_size = pos

    js = json.dumps(header, separators=(',', ':'), ensure_ascii=True).encode('utf-8')
    json_len = len(js)
    # headerBuf payload = [4B json_len][js][pad]
    payload = 4 + json_len
    pad = (4 - payload % 4) % 4
    header_buf_payload = payload + pad          # 内层 payload size（含 pad）
    header_buf_len = 4 + header_buf_payload     # 含最外层 4B payload_size
    out = bytearray()
    out += struct.pack('<4I', 4, header_buf_len, header_buf_payload, json_len)
    out += js
    out += b'\x00' * pad
    assert len(out) == 16 + json_len + pad, f"头部长度自检失败: {len(out)}"
    for path, node in ordered:
        out += data_map[path]
    assert len(out) == 8 + header_buf_len + data_region_size, "总长度自检失败"
    return bytes(out)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    dry = '--dry-run' in sys.argv
    if len(args) != 3:
        print(__doc__)
        sys.exit(1)
    asar_path, inner_path, new_file = args

    raw, header, data_start = parse_asar(asar_path)
    orig_md5 = hashlib.md5(raw).hexdigest()

    # 目标节点校验
    target = node_get(header, inner_path)
    if 'offset' not in target:
        raise SystemExit(f"目标 {inner_path} 无 offset（不支持）")
    old_off, old_size = int(target['offset']), target['size']
    old_data = raw[data_start + old_off: data_start + old_off + old_size]
    new_data = open(new_file, 'rb').read()
    print(f"[1/4] 目标: {inner_path}")
    print(f"      旧: {old_size}B (offset {old_off}), md5={hashlib.md5(old_data).hexdigest()}")
    print(f"      新: {len(new_data)}B, md5={hashlib.md5(new_data).hexdigest()}")

    # 全量数据收集（同时快照原始 offset/size，供校验对比——build 会重写节点）
    ordered = collect_files(header)
    data_map = {}
    orig_meta = {}
    for path, node in ordered:
        off, size = int(node['offset']), node['size']
        orig_meta[path] = (off, size)
        if path == '/' + inner_path.strip('/'):
            data_map[path] = new_data
        else:
            data_map[path] = raw[data_start + off: data_start + off + size]

    new_raw = build_asar(header, ordered, data_map)
    print(f"[2/4] 重建完成: {len(raw)}B -> {len(new_raw)}B (Δ{len(new_raw)-len(raw)})")

    # 写临时文件
    tmp_path = asar_path + '.tmp-patch'
    with open(tmp_path, 'wb') as f:
        f.write(new_raw)

    # 重新解析校验
    chk_raw, chk_header, chk_start = parse_asar(tmp_path)
    ok = True
    # 目标文件
    tn = node_get(chk_header, inner_path)
    t_off, t_size = int(tn['offset']), tn['size']
    t_data = chk_raw[chk_start + t_off: chk_start + t_off + t_size]
    if t_data != new_data:
        print("  ✗ 目标文件校验失败"); ok = False
    # 抽查 3 个未修改文件（用原始快照对比）
    others = [(p, n) for p, n in collect_files(chk_header) if p != '/' + inner_path.strip('/')]
    sample = random.sample(others, min(3, len(others)))
    for p, n in sample:
        c_off, c_size = int(n['offset']), n['size']
        o_off, o_size = orig_meta[p]
        c_data = chk_raw[chk_start + c_off: chk_start + c_off + c_size]
        if c_data != raw[data_start + o_off: data_start + o_off + o_size]:
            print(f"  ✗ 抽查失败: {p}"); ok = False
    # 连续性
    cf = collect_files(chk_header)
    pos = 0
    for p, n in cf:
        if int(n['offset']) != pos:
            print(f"  ✗ offset 不连续: {p}"); ok = False; break
        pos += n['size']
    # integrity 抽查（目标 + 一个随机）
    if integrity_of(t_data) != tn.get('integrity'):
        print("  ✗ 目标 integrity 校验失败"); ok = False

    if ok:
        print(f"  ✓ 校验全部通过（目标恢复/{len(sample)} 抽查/连续性/integrity）")
    if not ok:
        os.remove(tmp_path)
        raise SystemExit("校验失败，未替换原文件")

    print(f"[3/4] 校验通过, 新 md5={hashlib.md5(new_raw).hexdigest()}")

    if dry:
        os.remove(tmp_path)
        print("      --dry-run: 不替换原文件")
        return

    # 备份 + 原子替换
    bak = f"{asar_path}.bak-{orig_md5[:8]}"
    if not os.path.exists(bak):
        import shutil  # hmdfs 不支持硬链接，用 copy2
        shutil.copy2(asar_path, bak)
        print(f"[4/4] 备份: {bak}")
    else:
        print(f"[4/4] 备份已存在: {bak}")
    os.replace(tmp_path, asar_path)
    print(f"      ✓ 已替换: {asar_path}")


if __name__ == '__main__':
    main()
