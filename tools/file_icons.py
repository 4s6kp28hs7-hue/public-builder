#!/usr/bin/env python3
"""The icons of the files in Idle Pro: draws the two sheets of the asset catalog and writes FileIconCatalog.swift.

    python3 tools/file_icons.py idle-pro.swiftpm [--preview out.png]

Needs npm, and: pip install --break-system-packages cairosvg pillow
The pictures come from material-icon-theme (the default icons) and devicon (the "Original" ones), both MIT.
Every type of file has the same cell in both sheets. To add a type: add a row to TYPES and run it again
(and map its files in FileIcons.typeID if its id isn't the id of a language of FileTypes.swift).
"""
import glob
import io
import json
import os
import subprocess
import sys
import tarfile
import tempfile

import cairosvg
from PIL import Image

MATERIAL = "material-icon-theme@5.41.0"
DEVICON = "devicon@2.18.0"
CELL, COLUMNS = 96, 12

# id, name, files shown in Settings, material-icon-theme icon, devicon icon ("" = none)
TYPES = [
    ("Languages", [
        ("python", "Python", ".py .pyw .pyi", "", ""),              # drawn by the app (PythonLogo.swift)
        ("c", "C", ".c", "c", "c"),
        ("h", "C / C++ header", ".h", "h", ""),
        ("cpp", "C++", ".cpp .cc .hpp", "cpp", "cplusplus"),
        ("csharp", "C#", ".cs", "csharp", "csharp"),
        ("objective-c", "Objective-C", ".m .mm", "objective-c", "objectivec"),
        ("swift", "Swift", ".swift", "swift", "swift"),
        ("java", "Java", ".java", "java", "java"),
        ("kotlin", "Kotlin", ".kt .kts", "kotlin", "kotlin"),
        ("javascript", "JavaScript", ".js .mjs .cjs", "javascript", "javascript"),
        ("typescript", "TypeScript", ".ts .mts", "typescript", "typescript"),
        ("go", "Go", ".go", "go", "go"),
        ("rust", "Rust", ".rs", "rust", "rust"),
        ("ruby", "Ruby", ".rb", "ruby", "ruby"),
        ("php", "PHP", ".php", "php", "php"),
        ("dart", "Dart", ".dart", "dart", "dart"),
        ("r", "R", ".r", "r", "r"),
        ("julia", "Julia", ".jl", "julia", "julia"),
        ("lua", "Lua", ".lua", "lua", "lua"),
        ("perl", "Perl", ".pl .pm", "perl", "perl"),
        ("scala", "Scala", ".scala", "scala", "scala"),
        ("haskell", "Haskell", ".hs", "haskell", "haskell"),
        ("elixir", "Elixir", ".ex .exs", "elixir", "elixir"),
        ("erlang", "Erlang", ".erl", "erlang", "erlang"),
        ("zig", "Zig", ".zig", "zig", "zig"),
        ("clojure", "Clojure", ".clj", "clojure", "clojure"),
        ("fsharp", "F#", ".fs", "fsharp", "fsharp"),
        ("vb", "Visual Basic", ".vb", "visualstudio", "visualbasic"),
        ("groovy", "Groovy", ".groovy .gradle", "groovy", "groovy"),
        ("fortran", "Fortran", ".f90 .f", "fortran", "fortran"),
        ("cobol", "COBOL", ".cbl .cob", "cobol", ""),
        ("asm", "Assembly", ".asm .s", "assembly", ""),
        ("solidity", "Solidity", ".sol", "solidity", "solidity"),
        ("shellscript", "Shell script", ".sh .zsh .bash", "console", "bash"),
        ("powershell", "PowerShell", ".ps1", "powershell", "powershell"),
        ("bat", "Batch", ".bat .cmd", "command", ""),
    ]),
    ("Web", [
        ("html", "HTML", ".html .htm", "html", "html5"),
        ("css", "CSS", ".css", "css", "css3"),
        ("sass", "Sass", ".scss .sass", "sass", "sass"),
        ("less", "Less", ".less", "less", "less"),
        ("javascriptreact", "React (JavaScript)", ".jsx", "react", "react"),
        ("typescriptreact", "React (TypeScript)", ".tsx", "react_ts", "react"),
        ("vue", "Vue", ".vue", "vue", "vuejs"),
        ("svelte", "Svelte", ".svelte", "svelte", "svelte"),
        ("astro", "Astro", ".astro", "astro", "astro"),
        ("handlebars", "Handlebars", ".hbs", "handlebars", "handlebars"),
        ("pug", "Pug", ".pug", "pug", "pug"),
        ("svg", "SVG", ".svg", "svg", ""),
        ("wat", "WebAssembly", ".wasm .wat", "webassembly", "wasm"),
        ("graphql", "GraphQL", ".graphql", "graphql", "graphql"),
    ]),
    ("Data and configuration", [
        ("json", "JSON", ".json .jsonc", "json", "json"),
        ("yaml", "YAML", ".yaml .yml", "yaml", "yaml"),
        ("toml", "TOML", ".toml", "toml", "toml"),
        ("xml", "XML", ".xml .plist", "xml", "xml"),
        ("ini", "Configuration", ".ini .cfg .conf", "settings", ""),
        ("csv", "CSV", ".csv .tsv", "table", ""),
        ("sql", "SQL", ".sql", "database", "azuresqldatabase"),
        ("sqlite", "SQLite database", ".db .sqlite", "database", "sqlite"),
        ("prisma", "Prisma", ".prisma", "prisma", "prisma"),
        ("proto3", "Protocol Buffers", ".proto", "proto", ""),
        ("hcl", "Terraform", ".tf .hcl", "terraform", "terraform"),
        ("ipynb", "Jupyter notebook", ".ipynb", "jupyter", "jupyter"),
        ("pbxproj", "Xcode project", ".pbxproj .xcconfig", "settings", "xcode"),
    ]),
    ("Documents and media", [
        ("markdown", "Markdown", ".md", "markdown", "markdown"),
        ("plaintext", "Text", ".txt", "document", ""),
        ("log", "Log", ".log", "log", ""),
        ("latex", "LaTeX", ".tex", "tex", ""),
        ("bibtex", "BibTeX", ".bib", "bibliography", ""),
        ("restructuredtext", "reStructuredText", ".rst", "document", ""),
        ("asciidoc", "AsciiDoc", ".adoc", "asciidoc", ""),
        ("diff", "Diff", ".diff .patch", "diff", ""),
        ("pdf", "PDF", ".pdf", "pdf", ""),
        ("word", "Word document", ".docx .doc", "word", ""),
        ("excel", "Spreadsheet", ".xlsx .xls", "table", ""),
        ("powerpoint", "Presentation", ".pptx .ppt", "powerpoint", ""),
        ("image", "Image", ".png .jpg .heic", "image", ""),
        ("audio", "Audio", ".mp3 .wav .m4a", "audio", ""),
        ("video", "Video", ".mp4 .mov", "video", ""),
        ("font", "Font", ".ttf .otf", "font", ""),
        ("model3D", "3D model", ".stl .usdz .obj", "3d", ""),
        ("archive", "Archive", ".zip .tar .gz", "zip", ""),
        ("binary", "Other files", ".bin .dat", "hex", ""),
    ]),
    ("Files with a known name", [
        ("readme", "Readme", "README.md", "readme", ""),
        ("license", "License", "LICENSE", "license", ""),
        ("changelog", "Changelog", "CHANGELOG.md", "changelog", ""),
        ("git", "Git", ".gitignore .gitattributes", "git", "git"),
        ("ignore", "Ignore lists", ".npmignore .eslintignore", "file", ""),
        ("node", "Node.js", "package.json", "nodejs", "nodejs"),
        ("npm", "npm", ".npmrc package-lock.json", "npm", "npm"),
        ("yarn", "Yarn", "yarn.lock", "yarn", "yarn"),
        ("pnpm", "pnpm", "pnpm-lock.yaml", "pnpm", "pnpm"),
        ("tsconfig", "TypeScript project", "tsconfig.json", "tsconfig", ""),
        ("eslint", "ESLint", ".eslintrc", "eslint", "eslint"),
        ("prettier", "Prettier", ".prettierrc", "prettier", ""),
        ("editorconfig", "EditorConfig", ".editorconfig", "editorconfig", ""),
        ("env", "Environment", ".env .env.local", "tune", ""),
        ("dockerfile", "Docker", "Dockerfile compose.yaml", "docker", "docker"),
        ("makefile", "Makefile", "Makefile .mk", "makefile", ""),
        ("cmake", "CMake", "CMakeLists.txt .cmake", "cmake", "cmake"),
        ("pip-requirements", "Python project", "requirements.txt pyproject.toml", "python-misc", "pypi"),
        ("go.mod", "Go module", "go.mod go.sum", "go-mod", "go"),
        ("gemfile", "Gemfile", "Gemfile", "gemfile", ""),
        ("nginx", "nginx", "nginx.conf", "nginx", "nginx"),
        ("jenkins", "Jenkins", "Jenkinsfile", "jenkins", "jenkins"),
        ("lock", "Lock file", ".lock", "lock", ""),
    ]),
]


def npm(package):
    tmp = tempfile.mkdtemp()
    subprocess.run(["npm", "pack", package, "--silent"], cwd=tmp, check=True, capture_output=True)
    with tarfile.open(glob.glob(tmp + "/*.tgz")[0]) as t:
        t.extractall(tmp, filter="data")
    return tmp + "/package/icons/"


def draw(svg):
    png = cairosvg.svg2png(url=svg, output_width=CELL * 4, output_height=CELL * 4)
    im = Image.open(io.BytesIO(png)).convert("RGBA")
    return im.resize((CELL, CELL), Image.LANCZOS)


def margin(im, inner):
    """The drawing without its empty borders, centered in the cell, `inner` px at most."""
    im = im.crop(im.getchannel("A").getbbox())
    k = inner / max(im.size)
    im = im.resize((max(1, round(im.width * k)), max(1, round(im.height * k))), Image.LANCZOS)
    out = Image.new("RGBA", (CELL, CELL))
    out.paste(im, ((CELL - im.width) // 2, (CELL - im.height) // 2))
    return out


def light(im):
    """Black logos can't be seen on the dark themes: they become light gray."""
    px = [(r * .3 + g * .59 + b * .11, max(r, g, b) - min(r, g, b)) for r, g, b, a in zip(*[iter(im.tobytes())] * 4) if a > 128]
    if sum(l for l, _ in px) / len(px) > 60 or sum(s for _, s in px) / len(px) > 30:
        return im
    out = Image.new("RGBA", im.size, (212, 212, 212, 255))
    out.putalpha(im.getchannel("A"))
    return out


def lighten(im):
    """Only the black parts of a logo with other colors."""
    raw = bytearray(im.tobytes())
    for i in range(0, len(raw), 4):
        if max(raw[i:i + 3]) < 70:
            raw[i:i + 3] = bytes((212, 212, 212))
    return Image.frombytes("RGBA", im.size, bytes(raw))


def devicon(root, name):
    for v in ("original", "plain", "line", "plain-wordmark", "original-wordmark"):
        p = f"{root}{name}/{name}-{v}.svg"
        if os.path.exists(p):
            return p
    raise SystemExit(f"devicon has no {name}: {os.listdir(root + name)}")


def dataset(app, name, im):
    d = f"{app}/Assets.xcassets/{name}.dataset"
    os.makedirs(d, exist_ok=True)
    im.save(f"{d}/{name}.png", optimize=True)
    json.dump({"data": [{"filename": name + ".png", "idiom": "universal", "universal-type-identifier": "public.png"}],
               "info": {"author": "xcode", "version": 1}}, open(d + "/Contents.json", "w"), indent=2)


def main():
    app = sys.argv[1]
    m, d = npm(MATERIAL), npm(DEVICON)
    rows = [(cat, *t) for cat, ts in TYPES for t in ts]
    assert len({r[1] for r in rows}) == len(rows), "an id twice"
    size = (COLUMNS * CELL, -(-len(rows) // COLUMNS) * CELL)
    sheets = Image.new("RGBA", size), Image.new("RGBA", size)
    lines = []
    for i, (cat, ident, name, files, mat, dev) in enumerate(rows):
        at = (i % COLUMNS * CELL, i // COLUMNS * CELL)
        if mat:
            sheets[0].paste(light(draw(f"{m}{mat}.svg")), at)
        if dev:
            logo = margin(draw(devicon(d, dev)), 86)
            sheets[1].paste(lighten(logo) if dev in ("yaml", "toml", "astro") else light(logo), at)
        b = lambda v: "true" if v else "false"
        lines.append(f'        t({i}, "{ident}", "{name}", "{files}", "{cat}", {b(mat)}, {b(dev)}),')
    dataset(app, "FileIconsMaterial", sheets[0])
    dataset(app, "FileIconsOriginal", sheets[1])
    out = f"""// Written by tools/file_icons.py: don't edit it by hand (change the table in the script and run it again).
// Pictures: {MATERIAL} and {DEVICON} (MIT), in the FileIconsMaterial and FileIconsOriginal data sets.

enum FileIconCatalog {{
    static let cell = {CELL}
    static let columns = {COLUMNS}

    private static func t(_ index: Int, _ id: String, _ name: String, _ files: String, _ category: String,
                          _ material: Bool, _ original: Bool) -> FileIconType {{
        FileIconType(index: index, id: id, name: name, files: files, category: category,
                     hasMaterial: material, hasOriginal: original)
    }}

    static let categories: [String] = {json.dumps([c for c, _ in TYPES])}

    static let types: [FileIconType] = [
""" + "\n".join(lines) + "\n    ]\n}\n"
    open(f"{app}/FileIconCatalog.swift", "w").write(out)
    print(len(rows), "types")
    if "--preview" in sys.argv:
        p = Image.new("RGB", (size[0], size[1] * 2 + 40), "#1f1f1f")
        for k in (0, 1):
            p.paste(sheets[k], (0, k * (size[1] + 40)), sheets[k])
        p.save(sys.argv[sys.argv.index("--preview") + 1])


main()
