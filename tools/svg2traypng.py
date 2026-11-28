#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
svg2traypng.py —— 极简 SVG 路径光栅化器（只为托盘图标而生）

为什么自建：本机没有 PIL / cairosvg / rsvg / ImageMagick，HarmonyOS 的
statusBarManager 只吃 image.PixelMap（不接受 SVG 字符串），而托盘图标必须
清晰（系统建议 24vp，2x 屏 = 48px），拿 16px 的位图放大一定糊。

支持：M/m L/l H/h V/v C/c A/a Z/z + evenodd 填充 + 4x 超采样抗锯齿。
输出：纯白 / 纯黑两张 RGBA PNG（RGB 固定，alpha 由覆盖度决定）。

用法：
  python3 svg2traypng.py <in.svg> <out_dir> [size]
"""
import math
import re
import struct
import sys
import zlib

SS = 4  # 超采样倍数


# ---------------- 路径解析 ----------------
NUM_RE = re.compile(r'[+-]?(?:\d*\.\d+|\d+\.?)(?:[eE][+-]?\d+)?')


class Scanner:
    """逐字符解析 SVG 路径：number 正常读，arc 的两个 flag 只吃单个 0/1
    （SVG 允许把 flag 连写成 "01.205-.254"，按普通 number 读会读成 1.205，参数全乱）"""
    def __init__(self, s):
        self.s = s
        self.i = 0

    def _skip(self):
        while self.i < len(self.s) and self.s[self.i] in ' ,\t\r\n':
            self.i += 1

    def peek_cmd(self):
        self._skip()
        if self.i < len(self.s) and self.s[self.i].isalpha():
            return self.s[self.i]
        return None

    def cmd(self):
        self._skip()
        c = self.s[self.i]
        self.i += 1
        return c

    def number(self):
        self._skip()
        m = NUM_RE.match(self.s, self.i)
        if not m:
            raise ValueError(f'expected number at {self.i}: {self.s[self.i:self.i + 12]!r}')
        self.i = m.end()
        return float(m.group(0))

    def flag(self):
        self._skip()
        c = self.s[self.i]
        if c not in '01':
            raise ValueError(f'expected flag at {self.i}: {self.s[self.i:self.i + 12]!r}')
        self.i += 1
        return int(c)

    def at_end(self):
        self._skip()
        return self.i >= len(self.s)


def parse_path(d):
    sc = Scanner(d)
    subpaths = []
    cur = []
    x = y = 0.0
    sx = sy = 0.0
    cmd = None
    while not sc.at_end():
        nxt = sc.peek_cmd()
        if nxt is not None:
            cmd = sc.cmd()
            if cmd in 'Zz':
                if cur:
                    subpaths.append(cur)
                cur = []
                x, y = sx, sy
                continue
        rel = cmd.islower()
        c = cmd.upper()
        if c == 'M':
            px, py = sc.number(), sc.number()
            x, y = (x + px, y + py) if rel else (px, py)
            sx, sy = x, y
            if cur:
                subpaths.append(cur)
            cur = [(x, y)]
            cmd = 'l' if rel else 'L'   # 后续隐式 lineto
        elif c == 'L':
            px, py = sc.number(), sc.number()
            x, y = (x + px, y + py) if rel else (px, py)
            cur.append((x, y))
        elif c == 'H':
            px = sc.number()
            x = x + px if rel else px
            cur.append((x, y))
        elif c == 'V':
            py = sc.number()
            y = y + py if rel else py
            cur.append((x, y))
        elif c == 'C':
            x1, y1 = sc.number(), sc.number()
            x2, y2 = sc.number(), sc.number()
            px, py = sc.number(), sc.number()
            if rel:
                x1, y1, x2, y2, px, py = x + x1, y + y1, x + x2, y + y2, x + px, y + py
            for k in range(1, 25):
                t2 = k / 24.0
                mt = 1 - t2
                bx = mt**3 * x + 3 * mt**2 * t2 * x1 + 3 * mt * t2**2 * x2 + t2**3 * px
                by = mt**3 * y + 3 * mt**2 * t2 * y1 + 3 * mt * t2**2 * y2 + t2**3 * py
                cur.append((bx, by))
            x, y = px, py
        elif c == 'A':
            rx, ry, rot = sc.number(), sc.number(), sc.number()
            fa, fs = sc.flag(), sc.flag()
            px, py = sc.number(), sc.number()
            if rel:
                px, py = x + px, y + py
            for p in arc_points(x, y, rx, ry, rot, fa, fs, px, py):
                cur.append(p)
            x, y = px, py
        else:
            raise ValueError(f'unsupported command {cmd!r}')
    if cur:
        subpaths.append(cur)
    return subpaths


def arc_points(x1, y1, rx, ry, phi_deg, fa, fs, x2, y2):
    """SVG 1.1 F.6.5 端点参数 → 中心参数"""
    if rx == 0 or ry == 0:
        return [(x2, y2)]
    phi = math.radians(phi_deg)
    cosp, sinp = math.cos(phi), math.sin(phi)
    dx2, dy2 = (x1 - x2) / 2.0, (y1 - y2) / 2.0
    x1p = cosp * dx2 + sinp * dy2
    y1p = -sinp * dx2 + cosp * dy2
    rx, ry = abs(rx), abs(ry)
    lam = x1p**2 / rx**2 + y1p**2 / ry**2
    if lam > 1:
        s = math.sqrt(lam)
        rx, ry = rx * s, ry * s
    num = rx**2 * ry**2 - rx**2 * y1p**2 - ry**2 * x1p**2
    den = rx**2 * y1p**2 + ry**2 * x1p**2
    co = math.sqrt(max(0.0, num / den)) if den else 0.0
    if fa == fs:
        co = -co
    cxp = co * rx * y1p / ry
    cyp = -co * ry * x1p / rx
    cx = cosp * cxp - sinp * cyp + (x1 + x2) / 2
    cy = sinp * cxp + cosp * cyp + (y1 + y2) / 2

    def ang(ux, uy, vx, vy):
        d = (ux * vx + uy * vy) / (math.hypot(ux, uy) * math.hypot(vx, vy))
        d = max(-1.0, min(1.0, d))
        a = math.acos(d)
        if ux * vy - uy * vx < 0:
            a = -a
        return a

    th1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dth = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if not fs and dth > 0:
        dth -= 2 * math.pi
    elif fs and dth < 0:
        dth += 2 * math.pi
    n = max(8, int(abs(dth) / (math.pi / 32)))
    pts = []
    for k in range(1, n + 1):
        t = th1 + dth * k / n
        px = cx + rx * math.cos(t) * cosp - ry * math.sin(t) * sinp
        py = cy + rx * math.cos(t) * sinp + ry * math.sin(t) * cosp
        pts.append((px, py))
    return pts


# ---------------- 扫描线填充（even-odd） ----------------
def rasterize(subpaths, size):
    scale = size / 24.0
    hi = size * SS
    edges = []
    for sp in subpaths:
        pts = [(p[0] * scale * SS, p[1] * scale * SS) for p in sp]
        for k in range(len(pts)):
            x1, y1 = pts[k]
            x2, y2 = pts[(k + 1) % len(pts)]
            if y1 == y2:
                continue
            edges.append((x1, y1, x2, y2))
    cov = [[0] * hi for _ in range(hi)]
    for row in range(hi):
        yc = row + 0.5
        xs = []
        for (x1, y1, x2, y2) in edges:
            if (y1 <= yc < y2) or (y2 <= yc < y1):
                xs.append(x1 + (yc - y1) * (x2 - x1) / (y2 - y1))
        if not xs:
            continue
        xs.sort()
        for k in range(0, len(xs) - 1, 2):
            xa = max(0, int(math.ceil(xs[k] - 0.5)))
            xb = min(hi - 1, int(math.floor(xs[k + 1] - 0.5)))
            line = cov[row]
            for col in range(xa, xb + 1):
                line[col] = 1
    # 降采样成 alpha
    alpha = [[0] * size for _ in range(size)]
    total = SS * SS
    for y in range(size):
        for x in range(size):
            s = 0
            for dy in range(SS):
                r = cov[y * SS + dy]
                base = x * SS
                for dx in range(SS):
                    s += r[base + dx]
            alpha[y][x] = (s * 255 + total // 2) // total
    return alpha


# ---------------- PNG 编码 ----------------
def write_png(path, alpha, rgb):
    size = len(alpha)
    raw = bytearray()
    for y in range(size):
        raw.append(0)  # filter: none
        for x in range(size):
            a = alpha[y][x]
            raw += bytes((rgb, rgb, rgb, a))

    def chunk(tag, data):
        return (struct.pack('>I', len(data)) + tag + data +
                struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff))

    png = b'\x89PNG\r\n\x1a\n'
    png += chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(raw), 9))
    png += chunk(b'IEND', b'')
    with open(path, 'wb') as f:
        f.write(png)
    return len(png)


def ascii_preview(alpha, step=None):
    size = len(alpha)
    step = step or max(1, size // 24)
    for y in range(0, size, step):
        print('  ' + ''.join('#' if alpha[y][x] > 200 else ('+' if alpha[y][x] > 60 else '.')
                             for x in range(0, size, step)))


def main():
    svg_path, out_dir = sys.argv[1], sys.argv[2]
    size = int(sys.argv[3]) if len(sys.argv) > 3 else 96
    d = open(svg_path, encoding='utf-8').read()
    d = re.search(r'\sd="([^"]+)"', d).group(1)
    subs = parse_path(d)
    alpha = rasterize(subs, size)
    w = write_png(f'{out_dir}/tray_white.png', alpha, 255)
    b = write_png(f'{out_dir}/tray_black.png', alpha, 0)
    print(f'{size}x{size}: white {w}B, black {b}B')
    ascii_preview(alpha)


if __name__ == '__main__':
    main()
