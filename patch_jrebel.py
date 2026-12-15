#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
JRebel 2026.x agent license-gate patcher (offline, no license server needed).

Patches com/zeroturnaround/javarebel/ma.class -> boolean a() to `return true`
(the "license valid" flag read by ll.b(Set) before applying reloads).

usage: patch_jrebel.py /path/to/jrebel.jar [--out /path/to/output.jar]
"""
import os
import struct
import sys
import zipfile

TARGET = "com/zeroturnaround/javarebel/ma.class"
M_NAME, M_DESC = "a", "()Z"


def parse_cp(b, off):
    cnt = struct.unpack_from(">H", b, off)[0]
    off += 2
    i = 1
    cp = {}
    while i < cnt:
        tag = b[off]
        off += 1
        if tag == 1:
            ln = struct.unpack_from(">H", b, off)[0]
            off += 2
            cp[i] = b[off:off + ln].decode("utf-8", "replace")
            off += ln
        elif tag in (3, 4):
            off += 4
        elif tag in (5, 6):
            off += 8
            i += 1
        elif tag in (7, 8, 16, 19, 20):
            off += 2
        elif tag in (9, 10, 11, 12, 17, 18):
            off += 4
        elif tag == 15:
            off += 3
        else:
            raise ValueError("bad constant pool tag %d at %d" % (tag, off))
        i += 1
    return cp, off


def find_method_code(b):
    assert b[:4] == b"\xca\xfe\xba\xbe", "not a class file"
    cp, off = parse_cp(b, 8)
    off += 6
    n = struct.unpack_from(">H", b, off)[0]
    off += 2 + 2 * n
    n = struct.unpack_from(">H", b, off)[0]
    off += 2
    for _ in range(n):                      # fields
        off += 6
        na = struct.unpack_from(">H", b, off)[0]
        off += 2
        for _ in range(na):
            ln = struct.unpack_from(">I", b, off + 2)[0]
            off += 6 + ln
    n = struct.unpack_from(">H", b, off)[0]
    off += 2
    for _ in range(n):                      # methods
        name_i, desc_i = struct.unpack_from(">HH", b, off + 2)
        na = struct.unpack_from(">H", b, off + 6)[0]
        a_off = off + 8
        hit = None
        for _ in range(na):
            ai = struct.unpack_from(">H", b, a_off)[0]
            ln = struct.unpack_from(">I", b, a_off + 2)[0]
            if (cp.get(ai) == "Code" and cp.get(name_i) == M_NAME
                    and cp.get(desc_i) == M_DESC):
                clen = struct.unpack_from(">I", b, a_off + 6 + 4)[0]
                # attr header(6) + max_stack(2) + max_locals(2) + code_length(4)
                hit = (a_off + 6 + 8, clen)
            a_off += 6 + ln
        if hit:
            return hit
        off = a_off
    return None


def patch(src_jar, out_jar):
    zin = zipfile.ZipFile(src_jar, "r")
    data = zin.read(TARGET)
    hit = find_method_code(data)
    if not hit:
        raise SystemExit("ma.a()Z not found -- unexpected JRebel build")
    code_start, code_len = hit
    old = data[code_start:code_start + code_len]
    print("[*] %s a()Z code_len=%d old=%s" % (TARGET, code_len, old.hex()))
    if old[:2] == b"\x04\xac":
        print("[=] already patched, copying as is")
        patched = data
    else:
        # iconst_1 ; ireturn ; nop*  (same length -> no attribute rewriting)
        patched = data[:code_start] + b"\x04\xac" + b"\x00" * (code_len - 2) \
            + data[code_start + code_len:]

    zout = zipfile.ZipFile(out_jar, "w", zipfile.ZIP_DEFLATED)
    for it in zin.infolist():
        buf = patched if it.filename == TARGET else zin.read(it.filename)
        zi = zipfile.ZipInfo(it.filename, date_time=it.date_time)
        zi.compress_type = zipfile.ZIP_DEFLATED
        zi.external_attr = it.external_attr
        zout.writestr(zi, buf)
    zout.close()
    zin.close()
    print("[+] written %s (%d bytes)" % (out_jar, os.path.getsize(out_jar)))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    src = os.path.abspath(os.path.expanduser(sys.argv[1]))
    out = src + ".patched"
    if "--out" in sys.argv:
        out = sys.argv[sys.argv.index("--out") + 1]
    patch(src, out)
