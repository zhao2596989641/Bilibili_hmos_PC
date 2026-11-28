#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
read_asar.py — asar 只读工具（列出 / 抽取单文件），配合 patch_asar.py 使用
================================================================================
用法：
  python3 read_asar.py <asar> ls [前缀]            # 列出文件（可带路径前缀过滤）
  python3 read_asar.py <asar> cat <内部路径> <输出>  # 抽取单文件到本地
  python3 read_asar.py <asar> stat <内部路径>        # 打印 size/offset/integrity 摘要

格式同 patch_asar.py：16 字节头(4×u32) + JSON header + 4 对齐 + 连续数据区。
本工具只读，不修改 asar。
"""
import struct
import json
import sys
import os
import hashlib


def parse_asar(path):
    with open(path, 'rb') as f:
        raw = f.read()
    if len(raw) < 16:
        raise ValueError('文件过小，不是合法 asar')
    v = struct.unpack('<4I', raw[:16])
    json_len = v[3]
    header = json.loads(raw[16:16 + json_len].decode('utf-8'))
    # 数据区起点：header JSON 之后按 4 字节对齐补 pad（实测规则，勿用 v[1]）
    data_start = 16 + json_len + ((4 - json_len % 4) % 4)
    return raw, header, data_start


def walk(node, prefix, out):
    for name, child in node.get('files', {}).items():
        p = (prefix + '/' + name) if prefix else name
        if 'files' in child:
            walk(child, p, out)
        else:
            out[p] = child


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    asar, cmd = sys.argv[1], sys.argv[2]
    raw, header, data_start = parse_asar(asar)
    files = {}
    walk(header, '', files)

    if cmd == 'ls':
        pre = sys.argv[3] if len(sys.argv) > 3 else ''
        keys = sorted(k for k in files if k.startswith(pre))
        for k in keys:
            print('%10d  %s' % (files[k].get('size', 0), k))
        print('--- %d file(s) ---' % len(keys))
        return 0

    if cmd == 'stat':
        k = sys.argv[3]
        node = files.get(k)
        if node is None:
            print('NOT FOUND: ' + k)
            return 1
        print(json.dumps({x: node[x] for x in node if x != 'integrity'}, ensure_ascii=False))
        integ = node.get('integrity')
        if integ:
            print('integrity: %s, blocks=%d' % (integ.get('algorithm'), len(integ.get('blocks', []))))
        return 0

    if cmd == 'cat':
        k, out = sys.argv[3], sys.argv[4]
        node = files.get(k)
        if node is None:
            print('NOT FOUND: ' + k)
            return 1
        off = data_start + int(node['offset'])
        data = raw[off:off + int(node['size'])]
        h = hashlib.sha256(data).hexdigest()
        integ = node.get('integrity') or {}
        ok = (integ.get('hash') == h)
        with open(out, 'wb') as f:
            f.write(data)
        print('extracted %s -> %s (%d bytes) sha256=%s integrity_match=%s'
              % (k, out, len(data), h[:16], ok))
        return 0

    print('unknown cmd: ' + cmd)
    return 2


if __name__ == '__main__':
    sys.exit(main())
