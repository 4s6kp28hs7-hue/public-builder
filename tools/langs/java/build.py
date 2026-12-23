#!/usr/bin/env python3
"""Makes java.bin (what Idle Pro adds to the two libraries of @live-codes/java-wasm): needs a JDK and the unpacked package.

    python3 tools/langs/java/build.py <package/dist/teavm>

java.bin: [u32 length][gzip for compile-classlib-teavm.bin][gzip for runtime-classlib-teavm.bin]. The libraries are gzips of
[u16 name length][name][u32 length][bytes]…, and a class that comes later takes the place of the one before.
"""
import glob, gzip, os, re, struct, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
pkg = sys.argv[1]
def entries(b):
    i = 0
    while i < len(b):
        k = struct.unpack(">H", b[i:i+2])[0]; name = b[i+2:i+2+k].decode(); i += 2 + k
        n = struct.unpack(">I", b[i:i+4])[0]; yield name, b[i+4:i+4+n]; i += 4 + n
def archive(files):
    raw = b"".join(struct.pack(">H", len(n.encode())) + n.encode() + struct.pack(">I", len(d)) + d for n, d in files.items())
    return gzip.compress(raw, 9, mtime=0)

def with_method(cls, methods):
    """The class with more native methods [(access, name, descriptor)]: enough for javac."""
    b = cls; n = struct.unpack(">H", b[8:10])[0]; p = 10; i = 1
    utf = {}
    while i < n:
        t = b[p]
        if t == 1: l = struct.unpack(">H", b[p+1:p+3])[0]; utf[b[p+3:p+3+l].decode()] = i; p += 3 + l
        elif t in (5, 6): p += 9; i += 1
        elif t in (7, 8, 16, 19, 20): p += 3
        elif t == 15: p += 4
        else: p += 5
        i += 1
    end = p; more = b""; out = b""
    def u(s):
        nonlocal n, more
        if s not in utf: utf[s] = n; n += 1; more += b"\x01" + struct.pack(">H", len(s)) + s.encode()
        return utf[s]
    for a, name, desc in methods: out += struct.pack(">HHHH", a, u(name), u(desc), 0)
    p += 6; p += 2 + 2 * struct.unpack(">H", b[p:p+2])[0]
    def members(p):
        k = struct.unpack(">H", b[p:p+2])[0]; p += 2
        for _ in range(k):
            a = struct.unpack(">H", b[p+6:p+8])[0]; p += 8
            for _ in range(a): p += 6 + struct.unpack(">I", b[p+2:p+6])[0]
        return k, p
    _, p = members(p); at = p
    k, p = members(p)
    return b[:8] + struct.pack(">H", n) + b[10:end] + more + b[end:at] + struct.pack(">H", k + len(methods)) + b[at+2:p] + out + b[p:]

def exporting(b, packages):
    """module-info with these packages exported too."""
    n = struct.unpack(">H", b[8:10])[0]; p = 10; i = 1; utf, packs = {}, {}
    while i < n:
        t = b[p]
        if t == 1: l = struct.unpack(">H", b[p+1:p+3])[0]; utf[i] = b[p+3:p+3+l].decode(); p += 3 + l
        elif t in (5, 6): p += 9; i += 1
        elif t in (7, 8, 16, 19, 20):
            if t == 20: packs[i] = struct.unpack(">H", b[p+1:p+3])[0]
            p += 3
        elif t == 15: p += 4
        else: p += 5
        i += 1
    have = {utf[u] for u in packs.values()}; more, ids = b"", []
    for k in sorted(packages - have):
        more += b"\x01" + struct.pack(">H", len(k)) + k.encode() + b"\x14" + struct.pack(">H", n); ids.append(n + 1); n += 2
    r = b[:8] + struct.pack(">H", n) + b[10:p] + more + b[p:p+12]
    q = p + 12                                   # access, this, super, interfaces, fields, methods: 6 numbers; then the attributes
    count = struct.unpack(">H", b[q:q+2])[0]; q += 2; r += struct.pack(">H", count)
    for _ in range(count):
        name = utf[struct.unpack(">H", b[q:q+2])[0]]; l = struct.unpack(">I", b[q+2:q+6])[0]; a = b[q+6:q+6+l]
        if name == "Module":
            k = 6; req = struct.unpack(">H", a[k:k+2])[0]; k += 2 + req * 6
            exp = struct.unpack(">H", a[k:k+2])[0]
            a = a[:k] + struct.pack(">H", exp + len(ids)) + b"".join(struct.pack(">HHH", i, 0, 0) for i in ids) + a[k+2:]
        r += b[q:q+2] + struct.pack(">I", len(a)) + a; q += 6 + l
    return r

def renamed(classes):
    """java/util/X → org/teavm/classlib/java/util/TX, the name with which TeaVM looks for the classes of its library."""
    tops = sorted({n[:-6].split("$")[0] for n in classes}, key=len, reverse=True)
    t_name = lambda n: "org/teavm/classlib/" + n.rsplit("/", 1)[0] + "/T" + n.rsplit("/", 1)[1]
    one = re.compile("(" + "|".join(map(re.escape, tops)) + r")(?![A-Za-z0-9_])")
    out = {}
    for name, b in classes.items():
        n = struct.unpack(">H", b[8:10])[0]; p = 10; i = 1; r = [b[:10]]
        while i < n:
            t = b[p]
            if t == 1:
                l = struct.unpack(">H", b[p+1:p+3])[0]
                try: s = one.sub(lambda m: t_name(m.group(1)), b[p+3:p+3+l].decode()).encode()
                except UnicodeDecodeError: s = b[p+3:p+3+l]
                r.append(b"\x01" + struct.pack(">H", len(s)) + s); p += 3 + l; i += 1; continue
            k = 9 if t in (5, 6) else 3 if t in (7, 8, 16, 19, 20) else 4 if t == 15 else 5
            r.append(b[p:p+k]); p += k; i += 2 if k == 9 else 1
        out[one.sub(lambda m: t_name(m.group(1)), name)] = b"".join(r) + b[p:]
    return out

sdk = dict(entries(gzip.open(f"{pkg}/compile-classlib-teavm.bin").read()))
rt = dict(entries(gzip.open(f"{pkg}/runtime-classlib-teavm.bin").read()))
env = {k: v for k, v in os.environ.items() if k not in ("JAVA_TOOL_OPTIONS", "_JAVA_OPTIONS")}
with tempfile.TemporaryDirectory() as t:
    for d, files in (("sdk", sdk), ("rt", rt)):
        for n, b in files.items():
            os.makedirs(os.path.dirname(f"{t}/{d}/{n}"), exist_ok=True); open(f"{t}/{d}/{n}", "wb").write(b)
    def javac(out, *a):
        os.makedirs(f"{t}/{out}", exist_ok=True)
        subprocess.run(["javac", "-proc:none", "-g", "-nowarn", "-Xlint:-options", "-d", f"{t}/{out}", *a], check=True, env=env)
        r = {}
        for f in sorted(glob.glob(f"{t}/{out}/**/*.class", recursive=True)): r[os.path.relpath(f, f"{t}/{out}")] = open(f, "rb").read()
        return r
    src = lambda *n: [os.path.join(here, x) for x in n]
    helper = javac("idle", "--release", "17", "-cp", f"{t}/sdk", *src("Rt.java", "Obj.java", "Program.java", "In.java"))
    files = javac("files", "--release", "17", "-cp", f"{t}/rt:{t}/idle", *src("TFileSystemBridge.java", "TConsoleInputStream.java", "TScanner.java"))
    more = {}
    lib = sorted(glob.glob(f"{here}/lib/**/*.java", recursive=True))
    if lib: more = javac("more", "--patch-module", f"java.base={here}/lib", *lib)
extra_sdk = {"java/lang/System.class": with_method(sdk["java/lang/System.class"], [(0x109, "exit", "(I)V")]),
             "java/lang/Runtime.class": with_method(sdk["java/lang/Runtime.class"], [(0x101, "halt", "(I)V"), (0x101, "maxMemory", "()J")]),
             "java/io/PrintStream.class": with_method(sdk["java/io/PrintStream.class"], [(0x101, "println", "([C)V"), (0x101, "print", "([C)V")])}
extra_sdk.update(more)
# javac sees only the packages that the module java.base exports
extra_sdk["module-info.class"] = exporting(sdk["module-info.class"], {n.rsplit("/", 1)[0] for n in more})
a, b = archive(extra_sdk), archive({**helper, **files, **renamed(more)})
open(os.path.join(here, "java.bin"), "wb").write(struct.pack(">I", len(a)) + a + b)
print("java.bin", len(a), len(b), len(more), "new library classes")
