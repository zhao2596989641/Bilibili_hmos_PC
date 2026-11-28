#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
png2tray.py —— 把任意 PNG（含调色板 / 灰度 / RGB / RGBA）规整成托盘图标：
  1) 解码（支持 colorType 0/2/3/4/6，bitDepth 8）+ tRNS 透明
  2) 按 alpha 取形状（不信任原图颜色），RGB 一律刷成纯白或纯黑
  3) 面积平均缩放到指定边长（默认 96）
  4) 输出 RGBA PNG

用法：python3 png2tray.py <in.png> <out.png> <white|black> [size]
"""
import struct
import sys
import zlib


def decode_png(path):
    d = open(path, 'rb').read()
    assert d[:8] == b'\x89PNG\r\n\x1a\n', 'not png'
    pos = 8
    w = h = bd = ct = 0
    plte = b''
    trns = b''
    idat = b''
    while pos < len(d):
        ln = struct.unpack('>I', d[pos:pos + 4])[0]
        typ = d[pos + 4:pos + 8]
        data = d[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b'IHDR':
            w, h, bd, ct, comp, filt, inter = struct.unpack('>IIBBBBB', data)
            assert bd == 8, f'bitDepth {bd} unsupported'
            assert inter == 0, 'interlaced png unsupported'
        elif typ == b'PLTE':
            plte = data
        elif typ == b'tRNS':
            trns = data
        elif typ == b'IDAT':
            idat += data
        elif typ == b'IEND':
            break
    ch = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ct]
    raw = zlib.decompress(idat)
    stride = w * ch
    rows = []
    prev = bytearray(stride)
    i = 0
    for _ in range(h):
        f = raw[i]
        i += 1
        line = bytearray(raw[i:i + stride])
        i += stride
        if f == 1:
            for x in range(ch, stride):
                line[x] = (line[x] + line[x - ch]) & 255
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif f == 3:
            for x in range(stride):
                a = line[x - ch] if x >= ch else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 255
        elif f == 4:
            for x in range(stride):
                a = line[x - ch] if x >= ch else 0
                b = prev[x]
                c = prev[x - ch] if x >= ch else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        rows.append(bytes(line))
        prev = line

    # 统一成 alpha 图（只取形状，颜色不信任）
    alpha = [[0] * w for _ in range(h)]
    for y in range(h):
        line = rows[y]
        for x in range(w):
            if ct == 6:
                a = line[x * 4 + 3]
            elif ct == 4:
                a = line[x * 2 + 1]
            elif ct == 0:
                a = 255
            elif ct == 2:
                a = 255
            else:  # palette
                idx = line[x]
                a = trns[idx] if idx < len(trns) else 255
            alpha[y][x] = a
    return w, h, alpha


def resize_alpha(w, h, alpha, size):
    """面积平均缩放（先横向再纵向，等价于 box filter）"""
    # 横向
    tmp = []
    for y in range(h):
        row = alpha[y]
        out = []
        for ox in range(size):
            x0 = ox * w / size
            x1 = (ox + 1) * w / size
            acc = 0.0
            for x in range(int(x0), min(w, int(x1 + 0.999999))):
                seg = min(x1, x + 1) - max(x0, x)
                if seg > 0:
                    acc += row[x] * seg
            out.append(acc / (x1 - x0))
        tmp.append(out)
    # 纵向
    res = [[0] * size for _ in range(size)]
    for oy in range(size):
        y0 = oy * h / size
        y1 = (oy + 1) * h / size
        for x in range(size):
            acc = 0.0
            for y in range(int(y0), min(h, int(y1 + 0.999999))):
                seg = min(y1, y + 1) - max(y0, y)
                if seg > 0:
                    acc += tmp[y][x] * seg
            res[oy][x] = int(round(acc / (y1 - y0)))
    return res


def write_png(path, alpha, tone):
    size = len(alpha)
    raw = bytearray()
    for y in range(size):
        raw.append(0)
        for x in range(size):
            raw += bytes((tone, tone, tone, alpha[y][x]))

    def chunk(tag, data):
        return (struct.pack('>I', len(data)) + tag + data +
                struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff))

    png = b'\x89PNG\r\n\x1a\n'
    png += chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(raw), 9))
    png += chunk(b'IEND', b'')
    open(path, 'wb').write(png)
    return len(png)


def preview(alpha, n=24):
    size = len(alpha)
    step = max(1, size // n)
    for y in range(0, size, step):
        print('  ' + ''.join('#' if alpha[y][x] > 200 else ('+' if alpha[y][x] > 60 else '.')
                             for x in range(0, size, step)))


def main():
    src, dst, tone_s = sys.argv[1], sys.argv[2], sys.argv[3]
    size = int(sys.argv[4]) if len(sys.argv) > 4 else 96
    w, h, alpha = decode_png(src)
    opaque = sum(1 for row in alpha for a in row if a > 8)
    print(f'{src}: {w}x{h}, opaque px = {opaque} ({opaque * 100.0 / (w * h):.1f}%)')
    preview(alpha, 32)
    a = resize_alpha(w, h, alpha, size)
    n = write_png(dst, a, 255 if tone_s == 'white' else 0)
    print(f'-> {dst} {size}x{size} {n}B')


if __name__ == '__main__':
    main()
