#!/usr/bin/env python3
"""webcil in .wasm → .dll (PE): unweb.py in.wasm out.dll"""
import struct, sys
b = open(sys.argv[1], "rb").read()
i = b.index(b"WbIL")
w = b[i:]
major, minor, n, _, cr, cs, dr, ds = struct.unpack_from("<HHHHIIII", w, 4)
secs = [struct.unpack_from("<IIII", w, 28 + 16 * k) for k in range(n)]     # vsize, va, rawsize, rawptr
out_ptr = 0x200; body = b""; heads = b""; names = [b".text", b".rsrc", b".reloc"]
end = 0
for k, (vs, va, rs, rp) in enumerate(secs):
    pad = (rs + 511) // 512 * 512
    heads += struct.pack("<8sIIIIIIHHI", names[k] if k < 3 else b".s%d" % k, vs, va, pad, out_ptr, 0, 0, 0, 0, 0x60000020 if k == 0 else 0x40000040)
    body += w[rp:rp + rs].ljust(pad, b"\0"); out_ptr += pad; end = max(end, (va + max(vs, 1) + 0x1fff) // 0x2000 * 0x2000)
dos = b"MZ" + b"\0" * 58 + struct.pack("<I", 0x80) + b"\0" * 64
coff = b"PE\0\0" + struct.pack("<HHIIIHH", 0x14c, n, 0, 0, 0, 224, 0x2022)
opt = struct.pack("<HBBIIIIII", 0x10b, 48, 0, secs[0][2], sum(s[2] for s in secs[1:]), 0, 0, secs[0][1], 0) + struct.pack("<IIIHHHHHHIIIIHHIIIIII", 0x400000, 0x2000, 0x200, 4, 0, 0, 0, 4, 0, 0, end, 0x200, 0, 3, 0x8540, 0x100000, 0x1000, 0x100000, 0x1000, 0, 16)
dirs = [(0, 0)] * 16; dirs[6] = (dr, ds); dirs[14] = (cr, cs)
opt += b"".join(struct.pack("<II", *d) for d in dirs)
assert len(opt) == 224, len(opt)
open(sys.argv[2], "wb").write((dos + coff + opt + heads).ljust(0x200, b"\0") + body)
