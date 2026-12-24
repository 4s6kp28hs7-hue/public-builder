#!/usr/bin/env python3
"""Makes Assets.xcassets/MarkItDown.dataset/markitdown.zip: Microsoft's MarkItDown, the pure Python libraries it uses and
the converters of this folder. Run it after every change here:

    python3 tools/markitdown/build.py idle-pro.swiftpm          (--check: is the zip up to date with this folder?)

lxml and Pillow (compiled) come from Pyodide, downloaded by the app the first time they are needed."""
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
COMMIT = "3ad018d"          # microsoft/markitdown
WHEELS = ["pdfminer.six==20260107", "pdfplumber==0.11.11", "mammoth==1.13.1", "cobble==0.1.4", "python-pptx==1.0.2", "openpyxl==3.1.5",
          "et-xmlfile==2.0.0", "xlrd==2.0.2", "markdownify==1.2.4", "beautifulsoup4==4.12.3", "soupsieve==2.5", "six==1.16.0",
          "defusedxml==0.7.1", "olefile==0.47", "charset-normalizer==3.3.2", "typing-extensions==4.12.2"]
MINE = ["idle_pdf.py", "idle_layout.py", "idle_office.py", "idle_markitdown.py", "magika/__init__.py", "stubs/requests/__init__.py",
        "stubs/pypdfium2/__init__.py", "stubs/xlsxwriter/__init__.py", "build.py"]


def stamp():
    h = hashlib.sha256()
    for f in MINE:
        h.update(open(os.path.join(HERE, f), "rb").read())
    return h.hexdigest()[:16]


def main():
    app = [a for a in sys.argv[1:] if not a.startswith("-")][0]
    folder = os.path.join(app, "Assets.xcassets", "MarkItDown.dataset")
    out = os.path.join(folder, "markitdown.zip")
    if "--check" in sys.argv:
        ok = os.path.exists(out) and zipfile.ZipFile(out).read("STAMP").decode() == stamp()
        print("MarkItDown is up to date ✓" if ok else "MarkItDown is NOT up to date: run tools/markitdown/build.py")
        sys.exit(0 if ok else 1)
    t = tempfile.mkdtemp()
    site, wheels = os.path.join(t, "site"), os.path.join(t, "wheels")
    os.makedirs(site)
    subprocess.check_call([sys.executable, "-m", "pip", "download", "-q", "--no-deps", "--python-version", "3.12", "--only-binary=:all:",
                           "--platform", "any", "--implementation", "py", "--abi", "none", "-d", wheels] + WHEELS)
    for w in sorted(os.listdir(wheels)):
        zipfile.ZipFile(os.path.join(wheels, w)).extractall(site)
    repo = os.environ.get("MARKITDOWN_REPO") or os.path.join(t, "repo")
    if not os.path.exists(repo):
        subprocess.check_call(["git", "clone", "-q", "https://github.com/microsoft/markitdown", repo])
        subprocess.check_call(["git", "-C", repo, "checkout", "-q", COMMIT])
    shutil.copytree(os.path.join(repo, "packages", "markitdown", "src", "markitdown"), os.path.join(site, "markitdown"))
    shutil.copy(os.path.join(repo, "LICENSE"), os.path.join(site, "markitdown", "LICENSE"))
    # what is never used here
    drop = ["mammoth/__main__.py", "soupsieve/py.typed"]
    for d in drop:
        p = os.path.join(site, d)
        if os.path.exists(p):
            os.remove(p)
    for root, dirs, files in os.walk(site, topdown=False):
        for d in dirs:
            if d in ("tests", "test", "__pycache__") or d.endswith(".data"):
                shutil.rmtree(os.path.join(root, d), ignore_errors=True)
        for f in files:
            # of the .dist-info only the licence and the metadata (the versions) are kept
            if f.endswith((".pyi", ".so", ".pyc")) or (".dist-info" in root and not (f == "METADATA" or "LICEN" in f.upper() or "COPYING" in f.upper())):
                os.remove(os.path.join(root, f))
    for f in MINE:
        if f != "build.py":
            to = os.path.join(site, f.replace("stubs/", ""))
            os.makedirs(os.path.dirname(to), exist_ok=True)
            shutil.copy(os.path.join(HERE, f), to)
    open(os.path.join(site, "STAMP"), "w").write(stamp())
    os.makedirs(folder, exist_ok=True)
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for root, dirs, files in sorted(os.walk(site)):
            for f in sorted(files):
                p = os.path.join(root, f)
                i = zipfile.ZipInfo(os.path.relpath(p, site), (2026, 1, 1, 0, 0, 0))
                i.compress_type = zipfile.ZIP_DEFLATED
                z.writestr(i, open(p, "rb").read())
    open(os.path.join(folder, "Contents.json"), "w").write(
        '{\n  "data" : [\n    {\n      "filename" : "markitdown.zip",\n      "idiom" : "universal"\n    }\n  ],\n'
        '  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n')
    print(out, os.path.getsize(out) // 1024, "KB")
    shutil.rmtree(t)


main()
