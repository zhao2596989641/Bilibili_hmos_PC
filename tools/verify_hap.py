#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
verify_hap.py —— 校验「构建出来的 HAP 里装的 app.asar」是不是当前构建源那一份。

为什么需要：
  这个项目已经出现过至少两次「代码改了、asar 也重打了，但构建用的是旧包」的情况
  （2026-11-06 12:29 的 HAP 里是 fa9762bc，而当时构建源已经是 8a5dcda4），
  结果拿新日志分析的是旧行为，白折腾一轮。

用法：
  python3 tools/verify_hap.py                          # 校验默认输出路径的 signed.hap
  python3 tools/verify_hap.py path/to/xxx.hap
  python3 tools/verify_hap.py path/to/xxx.hap --expect-md5 3db1285c

返回：
  0 = HAP 内 asar 与构建源一致（且与 --expect-md5 一致，如果给了）
  1 = 不一致（附两边 md5/大小/时间，直接能看出是不是忘了重新构建）
  2 = 文件不存在 / HAP 里找不到 app.asar
"""
import hashlib
import os
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_HAP = os.path.join(
    ROOT, 'codes/bilibili-electron-HarmonyOS/electron/build/default/outputs/default/electron-default-signed.hap')
SRC_ASAR = os.path.join(
    ROOT, 'codes/bilibili-electron-HarmonyOS/web_engine/src/main/resources/resfile/resources/app.asar')
ENTRY_SUFFIX = 'resources/resfile/resources/app.asar'


def md5_bytes(b):
    return hashlib.md5(b).hexdigest()


def _fs_time(path):
    try:
        import time
        return time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(os.path.getmtime(path)))
    except Exception:
        return '?'


def md5_file(p, chunk=1 << 20):
    h = hashlib.md5()
    with open(p, 'rb') as f:
        while True:
            b = f.read(chunk)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


def find_entry(z):
    for n in z.namelist():
        if n.endswith(ENTRY_SUFFIX):
            return n
    return None


def main():
    args = [a for a in sys.argv[1:]]
    expect = None
    if '--expect-md5' in args:
        i = args.index('--expect-md5')
        expect = args[i + 1][:8] if i + 1 < len(args) else None
        del args[i:i + 2]

    hap = args[0] if args else DEFAULT_HAP
    if not os.path.exists(hap):
        print('❌ HAP 不存在: %s' % hap)
        print('   先构建，或用参数指定路径。')
        return 2

    try:
        z = zipfile.ZipFile(hap)
    except Exception as e:
        print('❌ 打不开 HAP（不是合法 zip?）: %s' % e)
        return 2

    name = find_entry(z)
    if name is None:
        print('❌ HAP 里找不到 %s' % ENTRY_SUFFIX)
        print('   条目样例:', z.namelist()[:5])
        return 2

    info = z.getinfo(name)
    data = z.read(name)
    hap_md5 = md5_bytes(data)
    size = info.file_size

    y, mo, d, hh, mm, ss = info.date_time
    stamp = '%04d-%02d-%02d %02d:%02d:%02d' % (y, mo, d, hh, mm, ss) if (1 <= mo <= 12 and 1 <= d <= 31) else '(zip 未记录)'

    print('HAP      : %s' % hap)
    print('  mtime  : %s（文件系统时间：%s）' % (stamp, _fs_time(hap)))
    print('  asar   : %s' % name)
    print('  md5    : %s  (%sB)' % (hap_md5, format(size, ',')))

    src_md5 = None
    if os.path.exists(SRC_ASAR):
        src_md5 = md5_file(SRC_ASAR)
        st = os.stat(SRC_ASAR)
        print('构建源   : %s' % SRC_ASAR)
        print('  md5    : %s  (%sB)' % (src_md5, format(st.st_size, ',')))

    ok = True
    if src_md5 and hap_md5 != src_md5:
        ok = False
        print('\n❌ 不一致：HAP 里装的不是当前构建源的 asar')
        print('   HAP=%s' % hap_md5[:8])
        print('   源 =%s' % src_md5[:8])
        print('   → 重新构建；若刚构建过，检查构建是否真的拷贝了 resfile/resources/。')
    elif src_md5:
        print('\n✅ HAP 内 asar 与构建源一致（%s）' % hap_md5[:8])

    if expect:
        if hap_md5.startswith(expect):
            print('✅ 与 --expect-md5 %s 一致' % expect)
        else:
            ok = False
            print('❌ 与 --expect-md5 %s 不一致（实际 %s）' % (expect, hap_md5[:8]))

    if not ok:
        print('\n提示：这份 HAP 不能用来验证本轮改动。')
        return 1

    print('\n结论：这份 HAP 可以用于验证当前基线。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
