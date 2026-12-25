#!/usr/bin/env python3
"""Puts the cheat sheets (tools/cheatsheets/*.txt) in the app: CheatSheetText.swift.

    python3 tools/cheatsheets/build.py idle-pro.swiftpm           # after a change of a .txt
    python3 tools/cheatsheets/build.py idle-pro.swiftpm --check   # exit 1 if the app has an older text

Format of a sheet:
  = Name | note          first line
  @ Title                a new block with its own color
  # Title                another title in the same block
  |code                  lines of code; "!" and "--" are only for check.py, which runs the examples
  ^ note                 small note at the end of the part
  % Title                the table: "%: Operation ¦ col ¦ col", then "%- label ¦ cell ¦ cell" (¶ = new line)
  anything else          an item: `code`, ~italic~, @bold@; ˋ is a backtick inside code
"""
import pathlib, sys
here = pathlib.Path(__file__).parent

def clean(path):
    out, code = [], False
    n = title = 0
    lines = path.read_text().rstrip("\n").split("\n")
    assert lines[0].startswith("= ") and " | " in lines[0], path
    cols = 0
    for i, l in enumerate(lines, 1):
        where = f"{path.name}:{i}"
        if l.startswith("!") or l == "--":
            if code: out.append("|"); code = None   # the hidden lines divide two pieces of code
            continue
        if l.startswith("|"):
            if code is None and out and out[-1] == "|": out[-1] = "--"
            assert len(l) <= 81, where
            code = True
            l = l.replace("\t", "    ")
        else:
            if code is None and out and out[-1] == "|": out.pop()
            code = False
            assert l.strip(), f"{where}: empty line"
            assert l.count("`") % 2 == 0, f"{where}: backticks"
            if l[:2] not in ("%-", "%:"):
                outside = "".join(l.split("`")[::2])
                assert outside.count("~") % 2 == 0 and outside[1:].count("@") % 2 == 0, f"{where}: ~ or @"
        if l.startswith("%:"): cols = l.count("¦")
        if l.startswith("%-"): assert l.count("¦") == cols, f"{where}: {l.count('¦')} cells, not {cols}"
        out.append(l)
    if out[-1] == "|": out.pop()
    text = "\n".join(out)
    assert '"""##' not in text and "\\##(" not in text
    return text

def main():
    app = pathlib.Path(sys.argv[1]) / "CheatSheetText.swift"
    s = "// Made by tools/cheatsheets/build.py from tools/cheatsheets/*.txt: change those files, not this one.\n\nenum CheatSheetText {\n"
    names = []
    for f in sorted(here.glob("*.txt")):
        t = clean(f); names.append(f.stem)
        s += f'    static let {f.stem} = ##"""\n{t}\n"""##\n\n'
    s += "    static func text(_ id: String) -> String {\n        switch id {\n"
    s += "".join(f'        case "{n}": return {n}\n' for n in names)
    s += '        default: return ""\n        }\n    }\n}\n'
    if "--check" in sys.argv:
        ok = app.exists() and app.read_text() == s
        print("cheat sheets:", "ok" if ok else "OLD: run tools/cheatsheets/build.py"); sys.exit(0 if ok else 1)
    app.write_text(s); print(len(names), "sheets,", len(s) // 1024, "KB")
if __name__ == "__main__": main()
