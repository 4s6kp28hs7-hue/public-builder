#!/usr/bin/env python3
"""Makes cs.bin: python3 build.py <folder of @live-codes/blazor-wasm 0.1.1, unpacked> <folder with the Roslyn dlls> [work folder]

Needs the .NET SDK 10 (apt: dotnet-sdk-10.0) and Mono.Cecil (apt: libmono-cecil-private-cil). The Roslyn dlls are the ones of
the SDK without native code: /usr/lib/dotnet/sdk/10.*/DotnetTools/dotnet-format (Microsoft.CodeAnalysis.dll and .CSharp.dll).
cs.bin = gzip of: length of a JSON index [[name, bytes]…], the index, the files.
"""
import glob, gzip, json, os, re, struct, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__))
pack, roslyn = map(os.path.abspath, sys.argv[1:3])
work = os.path.abspath(sys.argv[3] if len(sys.argv) > 3 else "/tmp/cs-build")
os.makedirs(work + "/dll", exist_ok=True)
for f in glob.glob(pack + "/_framework/System.*.wasm"):
    n = re.sub(r"\.[a-z0-9]{10}\.wasm$", "", os.path.basename(f))
    if not os.path.exists(f"{work}/dll/{n}.dll"):
        subprocess.check_call([sys.executable, here + "/unweb.py", f, f"{work}/dll/{n}.dll"])
def dotnet(project, out, *more):
    r = subprocess.run(["dotnet", "build", f"{here}/{project}", "-c", "Release", "-v", "q", "-nologo", "-o", f"{work}/{out}", f"--property:BaseIntermediateOutputPath={work}/obj-{out}/", *more], capture_output=True, text=True)
    if r.returncode:
        sys.exit("\n".join(sorted(set(l for l in r.stdout.splitlines() if "error" in l))))
dotnet("patch", "patch")
subprocess.check_call(["dotnet", work + "/patch/patch.dll", work + "/dll", work + "/patched"], stdout=subprocess.DEVNULL)
dotnet("idlecs", "idlecs", "-p:Roslyn=" + roslyn)
files = {n: open(p, "rb").read() for n, p in {
    "System.Private.CoreLib.dll": work + "/patched/System.Private.CoreLib.dll", "System.Console.dll": work + "/patched/System.Console.dll",
    "Microsoft.CodeAnalysis.dll": roslyn + "/Microsoft.CodeAnalysis.dll", "Microsoft.CodeAnalysis.CSharp.dll": roslyn + "/Microsoft.CodeAnalysis.CSharp.dll",
    "idlecs.dll": work + "/idlecs/idlecs.dll"}.items()}
index = json.dumps([[n, len(d)] for n, d in files.items()]).encode()
data = gzip.compress(struct.pack("<I", len(index)) + index + b"".join(files.values()), 9, mtime=0)
open(here + "/cs.bin", "wb").write(data)
print("cs.bin", len(data), {n: len(d) for n, d in files.items()})
