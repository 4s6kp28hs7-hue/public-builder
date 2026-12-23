#!/usr/bin/env python3
"""Makes go.bin, the part of Go that is in the app (compile, link and the standard library are downloaded: LangRuntime.swift).

    git clone --depth 1 -b go1.26.5 https://github.com/golang/go <goroot> && cd <goroot>/src && ./make.bash
    python3 tools/langs/go/build.py <goroot> [<folder of the packages, unpacked: checks that they are the same ones>]

In go.bin: idlego.wasm (idlego), runtime.a (patch), idle/dbg.a, idle/tz.a (idle), deps.json (what every package imports)."""
import gzip, json, os, struct, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
root = os.path.abspath(sys.argv[1])
tmp = tempfile.mkdtemp()
env = dict(os.environ, GOROOT=root, GOTOOLCHAIN="local", GOFLAGS="", GOPROXY="off", GOOS="wasip1", GOARCH="wasm", GOWORK="off", GOEXPERIMENT="")
go = lambda *a, cwd=root + "/src": subprocess.run([root + "/bin/go", *a], cwd=cwd, env=env, check=True, stdout=subprocess.PIPE).stdout
subprocess.run([sys.executable, here + "/patch/patch.py", root, tmp + "/ov"], check=True)
go("build", "-overlay", tmp + "/ov/overlay.json", "-trimpath", "-o", tmp + "/runtime.a", "runtime")
go("build", "-trimpath", "-ldflags=-s -w", "-o", tmp + "/idlego.wasm", ".", cwd=here + "/idlego")
for p in ("dbg", "tz"):
    go("build", "-trimpath", "-o", f"{tmp}/{p}.a", "./" + p, cwd=here + "/idle")
deps = {}
def listed(out):
    d, i, s = json.JSONDecoder(), 0, out.decode()
    while i < len(s):
        v, i = d.raw_decode(s, i)
        deps[v["ImportPath"]] = [x for x in v.get("Imports") or [] if x not in ("unsafe", "C")]
        for a, b in (v.get("ImportMap") or {}).items():
            deps[v["ImportPath"]] = [b if x == a else x for x in deps[v["ImportPath"]]]
        while i < len(s) and s[i].isspace(): i += 1
listed(go("list", "-json=ImportPath,Imports,ImportMap", "std"))
listed(go("list", "-json=ImportPath,Imports,ImportMap", "./...", cwd=here + "/idle"))
if len(sys.argv) > 2:
    a, b = (subprocess.run([root + "/bin/go", "tool", "pack", "p", f, "__.PKGDEF"], env=dict(env, GOOS="", GOARCH=""), stdout=subprocess.PIPE).stdout for f in (tmp + "/runtime.a", sys.argv[2] + "/runtime.a"))
    cut = lambda x: x[x.index(b"\n\n"):] if b"\n\n" in x[:600] else x[400:]
    assert cut(a) == cut(b) and len(a) > 1000, "the export data of the runtime changed: the other packages can't use it"
    missing = [p for p in deps if p[:5] != "idle/" and not os.path.exists(f"{sys.argv[2]}/{p}.a") and p != "unsafe"]
    print("not in the package:", missing)
files = [("idlego.wasm", tmp + "/idlego.wasm"), ("runtime.a", tmp + "/runtime.a"), ("idle/dbg.a", tmp + "/dbg.a"), ("idle/tz.a", tmp + "/tz.a")]
data = [(n, open(p, "rb").read()) for n, p in files] + [("deps.json", json.dumps(deps, separators=(",", ":"), sort_keys=True).encode())]
index = json.dumps([[n, len(b)] for n, b in data]).encode()
raw = struct.pack("<I", len(index)) + index + b"".join(b for _, b in data)
with open(here + "/go.bin", "wb") as f:
    with gzip.GzipFile("", "wb", 9, f, 0) as z: z.write(raw)
print("go.bin", os.path.getsize(here + "/go.bin"), {n: len(b) for n, b in data})
