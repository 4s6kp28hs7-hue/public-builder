#!/usr/bin/env python3
"""Runs the examples of the cheat sheets with the real compilers.

    python3 tools/cheatsheets/check.py [id …] [-v]

The lines "|" (shown) and "!" (hidden, only for the test) that follow each other are one program ("--" divides two). First hidden line:
  !!top           the lines are declarations: an empty main is added
  !!raw           the lines are the whole program
  !!import a b    Go: the packages to import
  !!in text       what the program reads (\\n = new line)
  !!skip why      not run
"""
import os, re, subprocess, sys, tempfile, pathlib, glob, shutil
HERE = pathlib.Path(__file__).parent

def blocks(path):
    out, cur, start = [], [], 0
    for n, line in enumerate(path.read_text().split("\n") + [""], 1):
        if line[:1] in "|!" and line:
            if not cur: start = n
            cur.append(line)
        elif cur:
            out.append((start, cur)); cur = []
    return out

def indent(s, k=4): return "\n".join(" " * k + l for l in s.split("\n"))
C = "#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n#include <math.h>\n#include <ctype.h>\n#include <stdbool.h>\n#include <stdint.h>\n#include <time.h>\n#include <limits.h>\n#include <errno.h>\n#include <assert.h>\n#include <stdarg.h>\n#include <stddef.h>\n"
ZIG = 'const std = @import("std");\nconst print = std.debug.print;\nconst assert = std.debug.assert;\n'

def wrap(lang, body, top, imports):
    if lang == "c": return C + (body + "\nint main(void) { return 0; }" if top else "int main(void) {\n" + body + "\nreturn 0; }")
    if lang == "cpp":
        h = "#include <bits/stdc++.h>\nusing namespace std;\n"
        return h + (body + "\nint main() {}" if top else "int main() {\n" + body + "\n}")
    if lang == "java":
        h = "import static java.util.stream.Collectors.*;\nimport java.util.stream.*;\nimport java.util.function.*;\n"
        return h + (body + "\nvoid main() {}" if top else "void main() throws Exception {\n" + body + "\n}")
    if lang == "go":
        h = "package main\n" + "".join(f'import "{i}"\n' for i in imports)
        return h + (body + "\nfunc main() {}" if top else "func main() {\n" + body + "\n}")
    if lang == "zig":
        if top: return ZIG + body + "\npub fn main() void {}"
        return ZIG + "pub fn main(init: std.process.Init) !void {\nconst io = init.io;\nconst gpa = init.gpa;\n_ = .{ io, gpa };\n" + body + "\n}"
    if lang == "rust":
        h = "#![allow(unused, dead_code)]\nuse std::collections::*;\n"
        return h + (body + "\nfn main() {}" if top else "fn main() -> Result<(), Box<dyn std::error::Error>> {\n" + body + "\nOk(())\n}")
    if lang == "kotlin": return body + "\nfun main() {}" if top else "fun main() {\n" + body + "\n}"
    if lang == "php": return "<?php\n" + body
    if lang == "csharp": return "using System.Text;\nusing System.Text.Json;\nusing System.Text.RegularExpressions;\nusing System.Globalization;\n" + body
    return body

def csc():
    sdk = sorted(glob.glob("/usr/lib/dotnet/sdk/*/Roslyn/bincore/csc.dll"))[-1]
    ref = sorted(glob.glob("/usr/lib/dotnet/packs/Microsoft.NETCore.App.Ref/*/ref/net*"))[-1]
    ver = sorted(glob.glob("/usr/lib/dotnet/shared/Microsoft.NETCore.App/*"))[-1].split("/")[-1]
    return sdk, ref, ver
TABLES = """CREATE TABLE author(id INTEGER PRIMARY KEY, name TEXT); CREATE TABLE book(id INTEGER PRIMARY KEY, title TEXT, author_id INTEGER, price REAL);
CREATE TABLE account(id INTEGER, money REAL); CREATE TABLE log(a REAL, b REAL); INSERT INTO account VALUES (1, 100), (2, 0);
INSERT INTO author(name) VALUES ('Ada'), ('Bo'), ('Cy'); INSERT INTO book(title, author_id, price) VALUES ('x', 1, 12), ('y', 1, 30), ('z', 2, 30), ('w', 2, 0);
"""
IMPLICIT = "".join(f"global using {n};\n" for n in ["System", "System.IO", "System.Linq", "System.Collections.Generic", "System.Threading", "System.Threading.Tasks", "System.Net.Http"])
KT = os.environ.get("KOTLINC", "/home/claude/tc/kotlinc/bin/kotlinc")
JAVA = "/usr/lib/jvm/java-25-openjdk-amd64/bin/java"

def commands(lang):
    w = "-Wall -Wno-unused -Werror=return-type"
    return {
        "python": ("a.py", ["python3 -W error::SyntaxWarning a.py"]), "javascript": ("a.mjs", ["node a.mjs"]),
        "typescript": ("a.ts", ["tsc --strict --target esnext --module esnext --moduleResolution bundler --lib esnext,dom --skipLibCheck --ignoreConfig a.ts", "cp a.js a.mjs", "node a.mjs"]),
        "c": ("a.c", [f"gcc -std=c17 {w} -fsanitize=address,undefined a.c -o a -lm", "./a"]),
        "cpp": ("a.cpp", [f"g++ -std=c++20 {w} -fsanitize=address,undefined a.cpp -o a", "./a"]),
        "java": ("Main.java", [f"{JAVA} -ea Main.java"]), "go": ("a.go", ["go run a.go"]), "ruby": ("a.rb", ["ruby a.rb"]),
        "php": ("a.php", ["php -d zend.assertions=1 -d display_errors=1 a.php"]), "lua": ("a.lua", ["lua5.4 a.lua"]), "perl": ("a.pl", ["perl -w a.pl"]),
        "r": ("a.R", ["Rscript a.R"]), "zig": ("a.zig", ["python3 -m ziglang run a.zig"]),
        "rust": ("a.rs", ["rustc --edition 2024 a.rs -o a", "./a"]),
        "kotlin": ("a.kt", [f"{KT} a.kt -include-runtime -d a.jar -nowarn", f"{JAVA} -ea -jar a.jar"]),
        "swift": ("a.swift", ["swiftc -swift-version 6 -suppress-warnings a.swift -o a -lm", "./a"]), "sql": ("a.sql", ["sqlite3 -bail :memory: < a.sql"]),
        "csharp": ("a.cs", []),
    }.get(lang)

def run(lang, lines, d):
    top = raw = tables = False; imports = []; stdin = ""
    body = []
    for l in lines:
        if l.startswith("!!"):
            k, _, v = l[2:].partition(" ")
            if k == "skip" and v == "needs tables": tables = True
            elif k == "skip": return None
            top |= k == "top"; raw |= k == "raw"
            if k == "import": imports = v.split()
            if k == "in": stdin = v.replace("\\n", "\n")
        else: body.append(l[1:])
    src = "\n".join(body).replace("ˋ", "`")
    if not raw: src = wrap(lang, src, top, imports)
    if tables: src = TABLES + src
    name, cmds = commands(lang)
    (d / name).write_text(src)
    env = dict(os.environ); env.pop("JAVA_TOOL_OPTIONS", None); env["ASAN_OPTIONS"] = "detect_leaks=0"
    env["GOFLAGS"] = "-mod=mod"; env["DOTNET_CLI_TELEMETRY_OPTOUT"] = "1"
    if lang == "csharp":
        sdk, ref, ver = csc()
        (d / "g.cs").write_text(IMPLICIT)
        (d / "a.runtimeconfig.json").write_text('{"runtimeOptions":{"tfm":"net10.0","framework":{"name":"Microsoft.NETCore.App","version":"%s"}}}' % ver)
        rs = " ".join(f"-r:{r}" for r in glob.glob(ref + "/*.dll"))
        (d / "a.rsp").write_text(rs)
        cmds = [f"dotnet {sdk} -nologo -nullable -unsafe -langversion:14 -out:a.dll @a.rsp g.cs a.cs", "dotnet a.dll"]
    out = ""
    for c in cmds:
        p = subprocess.run(c, shell=True, cwd=d, input=stdin, capture_output=True, text=True, timeout=240, env=env)
        out += p.stdout + p.stderr
        if p.returncode: return out + f"\n[exit {p.returncode}] {c[:60]}"
    return ("", out)

def main():
    args = [a for a in sys.argv[1:] if a != "-v"]; verbose = "-v" in sys.argv
    bad = 0
    for f in sorted(HERE.glob("*.txt")):
        lang = f.stem
        if args and lang not in args or not commands(lang): continue
        n = 0
        for start, lines in blocks(f):
            d = pathlib.Path(tempfile.mkdtemp())
            r = run(lang, lines, d); shutil.rmtree(d)
            if r is None: continue
            n += 1
            if isinstance(r, str):
                bad += 1; print(f"✗ {f.name}:{start}\n{indent(r[-1500:])}")
            elif verbose: print(f"· {f.name}:{start}\n{indent(r[1].strip())}")
        print(f"{lang}: {n} programs")
    sys.exit(1 if bad else 0)
if __name__ == "__main__": main()
