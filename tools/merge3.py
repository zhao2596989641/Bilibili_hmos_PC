#!/usr/bin/env python3
"""三方合并：把 A(old upstream)->B(ours) 的补丁，应用到 C(new upstream) 上。

针对「单行压缩 JS」：先把文件按 ; { } > 切成伪行（无损），
在伪行上做 difflib 对比得到 hunk，再按「上下文锚点」在 C 里定位并替换。
输出 D = C + 我们的补丁。报告每个 hunk 的结果。
"""
import sys, os, json, difflib

SEPS = ';{}>'

def pseudo(s):
    out, buf = [], []
    for ch in s:
        buf.append(ch)
        if ch in SEPS or ch == '\n':
            out.append(''.join(buf)); buf = []
    if buf:
        out.append(''.join(buf))
    return out

def read(p):
    with open(p, 'rb') as f:
        return f.read().decode('latin-1')

def write(p, s):
    with open(p, 'wb') as f:
        f.write(s.encode('latin-1'))

def find_sub(seq, sub, start=0):
    """返回所有匹配起点"""
    hits = []
    n, m = len(seq), len(sub)
    if m == 0:
        return hits
    first = sub[0]
    i = start
    while i <= n - m:
        if seq[i] == first and seq[i:i+m] == sub:
            hits.append(i)
            i += 1
            if len(hits) > 12:
                break
        else:
            i += 1
    return hits

def merge(a_path, b_path, c_path, out_path, name):
    A = pseudo(read(a_path)); B = pseudo(read(b_path)); C = pseudo(read(c_path))
    sm = difflib.SequenceMatcher(None, A, B, autojunk=False)
    ops = [o for o in sm.get_opcodes() if o[0] != 'equal']
    print(f'## {name}: 伪行 A={len(A)} B={len(B)} C={len(C)}  差异段={len(ops)}')

    # 合并相邻/重叠 hunk（上下文 K 会重叠）
    K = 14
    merged = []
    for tag, i1, i2, j1, j2 in ops:
        if merged and i1 - merged[-1][1] < 2 * K:
            prev = merged[-1]
            merged.append([prev[0], max(prev[1], i2), prev[2], j2 if j2 > prev[3] else prev[3]])
            merged[-2] = None
            merged = [x for x in merged if x]
        else:
            merged.append([i1, i2, j1, j2])
    print(f'   合并后段数={len(merged)} (K={K})')

    out = []
    cursor = 0
    ok = amb = miss = 0
    for (i1, i2, j1, j2) in merged:
        lo = max(0, i1 - K)
        pre = A[lo:i1]
        post = A[i2:i2 + K]
        needle = pre + A[i1:i2] + post
        repl = pre + B[j1:j2] + post
        tried = None
        for kk in (K, 10, 8, 6, 4, 2):
            lo2 = max(0, i1 - kk)
            pre2 = A[lo2:i1]
            post2 = A[i2:i2 + kk]
            if not pre2 and not post2 and (i2 - i1) == 0:
                continue
            n2 = pre2 + A[i1:i2] + post2
            hits = find_sub(C, n2, cursor)
            if len(hits) == 1:
                tried = (lo2, len(pre2), n2, pre2 + B[j1:j2] + post2, kk)
                break
            if len(hits) > 1:
                # 多个匹配：若都在 cursor 之后且彼此相邻，取最靠前；否则放弃
                tried = None
        if tried is None:
            miss += 1
            out.append(('MISS', i1, i2, j1, j2))
            # 不改 C：把 C 剩余部分原样保留，游标不动
            continue
        lo2, prelen, n2, r2, kk = tried
        k = find_sub(C, n2, cursor)[0]
        out.append(('OK', i1, i2, j1, j2, kk))
        ok += 1
        # 拼接 C[cursor:k] + repl（含上下文，注意上下文重复部分）
        out_seg = C[cursor:k] + (A[max(0, i1 - kk):i1] + B[j1:j2] + A[i2:i2 + kk])
        merged_text = ''.join(out_seg)
        # 记录为片段，最后统一 join
        out.append(('TEXT', merged_text))
        cursor = k + len(n2)
    # 尾部
    out.append(('TEXT', ''.join(C[cursor:])))
    D = ''.join(x[1] for x in out if x[0] == 'TEXT')
    write(out_path, D)
    print(f'   结果: 成功={ok} 歧义/未命中={miss}')
    for item in out:
        if item[0] == 'MISS':
            print(f'   ❌ MISS A[{item[1]}:{item[2]}] B[{item[3]}:{item[4]}]')
    return ok, miss

if __name__ == '__main__':
    a, b, c, o, n = sys.argv[1:6]
    merge(a, b, c, o, n)