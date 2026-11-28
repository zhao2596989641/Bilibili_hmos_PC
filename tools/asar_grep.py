#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""临时工具：在 asar 内按字节模式搜索（不落盘解包）。"""
import struct
import json
import sys
import os

def parse_asar(path):
    with open(path, 'rb') as f:
        raw = f.read()
    v = struct.unpack('<4I', raw[:16])
    json_len = v[3]
    header = json.loads(raw[16:16 + json_len].decode('utf-8'))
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
    asar = sys.argv[1]
    pats = [p.encode() for p in sys.argv[2:]]
    raw, header, ds = parse_asar(asar)
    files = {}
    walk(header, '', files)
    print('entries:', len(files))
    for path, meta in files.items():
        if meta.get('unpacked'):
            continue
        buf = raw[ds + int(meta['offset']): ds + int(meta['offset']) + int(meta['size'])]
        hits = [(p, buf.count(p)) for p in pats]
        hits = [h for h in hits if h[1]]
        if hits:
            print(path, meta['size'], ' '.join('%s=%d' % (p.decode(), c) for p, c in hits))

main()