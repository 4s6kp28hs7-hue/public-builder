#!/usr/bin/env python3
"""The library of perl for the app: python3 lib.py <lib folder of the build> <perl.wasm> <out: perl.bin>
Leaves out the documentation, the tools that make modules, CPAN, Pod, the big tables that are only for tests or for Asian
collation. perl.bin = gzip of: length of a JSON index [[name, bytes]…], the index, perl.wasm, the files."""
import gzip, json, os, re, struct, sys
lib, wasm, out = sys.argv[1:4]
skip = re.compile(r"^(unicore/(TestProp|TestNorm|UCD|To/kEH)|Module/CoreList|perl5db|CPAN|ExtUtils|Pod/(?!Usage|Escapes)|App/|Unicode/Collate/(Locale|CJK)|TAP/|Test/(Harness|Tester)|Test2/(Manual|Tools/Tiny)|Perl/|DBM_Filter|Net/|HTTP/|IO/Compress/Bzip|IO/Uncompress/Bunzip|Archive|Thread|threads|File/Fetch|IPC/Cmd|encoding/|Encode/(JP|KR|CN|TW|EBCDIC|MIME/Header/ISO)|Locale/Maketext/|buildcustomize|DynaLoader|XS/|t/|auto/share|inc/|Devel/|Simple|SOAP|Term/(Cap|Complete)|User/|I18N/LangTags/|Params|Module/Metadata|Sys/Syslog|Memoize/(Expire|SDBM|NDBM|Storable|AnyDBM)|SDBM|NDBM|GDBM|ODBM|DB_File|AnyDBM|Unicode/Collate/allkeys|Test2/(?!API|API\.pm|Event|Util|Hub|IPC|Formatter|EventFacet))")
def strip(t):
    if not t.lstrip().startswith("#!") and "\n=" not in t and not t.startswith("="): return t
    o, pod, here = [], False, None
    for l in t.split("\n"):
        if here:
            o.append(l)
            if l.strip() == here: here = None
            continue
        if not pod and re.match(r"=[a-zA-Z]\w*", l): pod = True
        if not pod:
            o.append(l)
            m = re.search(r"<<~?\s*(['\"]?)([A-Za-z_]\w*)\1", l)
            if m and not l.lstrip().startswith("#"): here = m.group(2)
        elif re.match(r"=cut\b", l): pod = False
    s = "\n".join(o)
    i = s.find("\n__END__")
    return s if i < 0 or "SelfLoader" in s or "AutoLoader" in s or "DATA" in s else s[:i + 9]
files = []
for d, _, fs in sorted(os.walk(lib)):
    for f in sorted(fs):
        p = os.path.relpath(os.path.join(d, f), lib)
        if skip.match(p) or not re.search(r"\.(pm|pl|al|ix|bs)$", f) or f.endswith(".t"): continue
        t = open(os.path.join(d, f), encoding="latin-1").read()
        files.append((p, strip(t).encode("latin-1")))
w = open(wasm, "rb").read()
index = json.dumps([["perl.wasm", len(w)]] + [[n, len(b)] for n, b in files]).encode()
data = gzip.compress(struct.pack("<I", len(index)) + index + w + b"".join(b for _, b in files), 9, mtime=0)
open(out, "wb").write(data)
print(len(files), "files", sum(len(b) for _, b in files), "bytes;", os.path.basename(out), len(data))
for n, b in sorted(files, key=lambda x: -len(x[1]))[:12]: print("  ", len(b), n)
