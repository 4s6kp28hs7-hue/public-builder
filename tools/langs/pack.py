#!/usr/bin/env python3
"""Puts the files of the languages in the app (data sets of Assets.xcassets, read by LangRuntime.swift).

    python3 tools/langs/pack.py idle-pro.swiftpm           # after a change of tools/langs
    python3 tools/langs/pack.py idle-pro.swiftpm --check   # exit 1 if the app has older files

host.js = host.head.js + wasi.part.js + js.part.js + c.part.js + java.part.js + go.part.js + cs.part.js + perl.part.js + zig.part.js + r.part.js + host.tail.js. lua.wasm is made by build-lua.mjs,
java.bin by java/build.py, go.bin by go/build.py, php.wasm.gz by php/build.sh, cs.bin by
cs/build.py, zig.bin by zig/build.mjs. test.mjs runs everything in Node, web.mjs in a browser (C# only works there).
"""
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
app, check = sys.argv[1], "--check" in sys.argv
read = lambda n: open(os.path.join(here, n), "rb").read()
host = b"".join(read(n) for n in ("host.head.js", "wasi.part.js", "js.part.js", "c.part.js", "java.part.js", "go.part.js", "cs.part.js", "perl.part.js", "zig.part.js", "r.part.js", "host.tail.js"))
if not check or "--host" in sys.argv:
    open(os.path.join(here, "host.js"), "wb").write(host)
files = {"LangHost": ("host.js", host), "LangBootLua": ("boot.lua", read("boot.lua")),
         "LangBootRuby": ("boot.rb", read("boot.rb")), "LangLua": ("lua.wasm", read("lua.wasm")),
         "LangJava": ("java.bin", read("java/java.bin")),
         "LangGo": ("go.bin", read("go/go.bin")),
         "LangPHP": ("php.wasm.gz", read("php/php.wasm.gz")),
         "LangCSharp": ("cs.bin", read("cs/cs.bin")),
         "LangZig": ("zig.bin", read("zig/zig.bin")),
         "LangPerl": ("perl.bin", read("perl/perl.bin")), "LangBootPerl": ("boot.pl", read("boot.pl")), "LangBootR": ("boot.R", read("boot.R"))}
bad = 0
for name, (file, data) in files.items():
    d = f"{app}/Assets.xcassets/{name}.dataset"
    p = f"{d}/{file}"
    if check:
        if not os.path.exists(p) or open(p, "rb").read() != data:
            bad = 1
            print("old:", p)
        continue
    os.makedirs(d, exist_ok=True)
    open(p, "wb").write(data)
    json.dump({"data": [{"filename": file, "idiom": "universal", "universal-type-identifier": "public.data"}],
               "info": {"author": "xcode", "version": 1}}, open(d + "/Contents.json", "w"), indent=2)
print("The files of the languages are " + ("NOT up to date: run tools/langs/pack.py" if bad else "up to date ✓"))
sys.exit(bad)
