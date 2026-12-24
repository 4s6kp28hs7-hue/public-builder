import SwiftUI

// MARK: - The kinds of files (like VS Code: every file is shown, every text file opens in the editor)
//
// A file is text when its extension or its name is known as text (code, data, configuration, documentation…),
// when it has no extension (README, LICENSE, Dockerfile, Makefile…) or is a dotfile (.gitignore, .env…), or when
// the user chose "Open Anyway" for its extension. Everything else (images, audio, video, archives, fonts,
// binaries, unknown extensions) is shown in the Explorer and opens in a viewer (FileViewer.swift).

enum FileKind {
    case text, pdf, image, audio, video, font, archive, model3D, binary
}

enum FileTypes {
    // extension → language id (see Languages.swift for the names and the colors)
    static let languageByExt: [String: String] = {
        var m: [String: String] = [:]
        func add(_ id: String, _ exts: [String]) { for e in exts { m[e] = id } }
        add("python", ["py", "pyw", "pyi", "pyx", "pxd", "pxi", "rpy", "gyp"])
        add("javascript", ["js", "mjs", "cjs"])
        add("javascriptreact", ["jsx"])
        add("typescript", ["ts", "mts", "cts", "tsx"])
        add("c", ["c", "h"])
        add("cpp", ["cc", "cpp", "cxx", "c++", "hh", "hpp", "hxx", "h++", "ino", "ipp", "tpp", "inl"])
        add("objective-c", ["m"])
        add("objective-c", ["mm"])
        add("csharp", ["cs", "csx"])
        add("java", ["java", "jav"])
        add("kotlin", ["kt", "kts"])
        add("dart", ["dart"])
        add("go", ["go"])
        add("rust", ["rs"])
        add("zig", ["zig", "zon"])
        add("swift", ["swift"])
        add("ruby", ["rb", "rake", "gemspec", "ru", "erb"])
        add("php", ["php", "phtml", "php3", "php4", "php5", "phps"])
        add("r", ["r", "rhistory", "rprofile"])
        add("julia", ["jl"])
        add("lua", ["lua"])
        add("perl", ["pl", "pm", "pod", "t", "psgi"])
        add("vb", ["vb", "vbs", "bas", "brs"])
        add("fsharp", ["fs", "fsi", "fsx", "fsscript"])
        add("scala", ["scala", "sc", "sbt"])
        add("haskell", ["hs", "lhs"])
        add("elixir", ["ex", "exs", "heex", "eex"])
        add("erlang", ["erl", "hrl"])
        add("clojure", ["clj", "cljs", "cljc", "edn"])
        add("asm", ["asm", "s", "nasm", "inc"])
        add("fortran", ["f", "f90", "f95", "f03", "f08", "for", "ftn"])
        add("cobol", ["cbl", "cob", "cpy"])
        add("solidity", ["sol"])
        add("groovy", ["groovy", "gradle", "gvy", "jenkinsfile"])
        add("shellscript", ["sh", "bash", "zsh", "fish", "ksh", "csh", "tcsh", "command", "bashrc", "zshrc"])
        add("powershell", ["ps1", "psm1", "psd1"])
        add("bat", ["bat", "cmd"])
        add("makefile", ["mk", "mak", "make"])
        add("cmake", ["cmake"])
        add("dockerfile", ["dockerfile", "containerfile"])
        add("hcl", ["tf", "tfvars", "hcl"])
        add("html", ["html", "htm", "xhtml", "shtml", "ejs"])
        add("xml", ["xml", "xsd", "xsl", "xslt", "plist", "xaml", "csproj", "vbproj", "fsproj", "props", "targets",
                    "storyboard", "xib", "rss", "atom", "resx", "config", "nuspec", "entitlements", "kml", "gpx", "dae"])
        add("svg", ["svg"])
        add("vue", ["vue"])
        add("svelte", ["svelte"])
        add("astro", ["astro"])
        add("handlebars", ["hbs", "handlebars", "mustache"])
        add("pug", ["pug", "jade"])
        add("css", ["css"])
        add("scss", ["scss"])
        add("sass", ["sass"])
        add("less", ["less"])
        add("json", ["json", "json5", "webmanifest", "har", "geojson", "topojson", "babelrc", "eslintrc",
                     "prettierrc", "jshintrc", "jsbeautifyrc", "code-workspace", "gltf", "resolved"])
        add("jsonc", ["jsonc"])
        add("jsonl", ["jsonl", "ndjson"])
        add("yaml", ["yaml", "yml"])
        add("toml", ["toml"])
        add("ini", ["ini", "cfg", "conf", "cnf", "env", "editorconfig", "gitconfig", "gitmodules", "npmrc",
                    "service", "desktop", "inf", "reg", "url"])
        add("properties", ["properties", "prefs"])
        add("sql", ["sql", "ddl", "dml", "psql", "mysql", "pgsql"])
        add("prisma", ["prisma"])
        add("graphql", ["graphql", "gql", "graphqls"])
        add("proto3", ["proto"])
        add("csv", ["csv"])
        add("tsv", ["tsv", "tab"])
        add("markdown", ["md", "markdown", "mdx", "mkd", "mdown", "rmd", "qmd"])
        add("latex", ["tex", "sty", "cls", "ltx", "dtx", "ins"])
        add("bibtex", ["bib"])
        add("restructuredtext", ["rst", "rest"])
        add("asciidoc", ["adoc", "asciidoc", "asc"])
        add("diff", ["diff", "patch", "rej"])
        add("log", ["log", "out", "err"])
        add("wat", ["wat", "wast"])
        add("ignore", ["gitignore", "dockerignore", "npmignore", "eslintignore", "prettierignore", "hgignore",
                       "gitattributes", "vscodeignore", "slugignore"])
        add("obj", ["obj", "mtl"])
        add("pbxproj", ["pbxproj", "xcconfig", "strings", "pch", "modulemap"])
        add("plaintext", ["txt", "text", "rtf", "nfo", "lst", "list", "srt", "vtt", "sub", "lock", "sum", "lic",
                          "license", "readme", "1", "2", "3", "man", "me"])
        add("ipynb", ["ipynb"])
        return m
    }()

    // exact names (lowercased) of text files without a known extension: language id
    static let languageByName: [String: String] = [
        "dockerfile": "dockerfile", "containerfile": "dockerfile",
        "makefile": "makefile", "gnumakefile": "makefile", "bsdmakefile": "makefile", "kbuild": "makefile",
        "cmakelists.txt": "cmake",
        "gemfile": "ruby", "rakefile": "ruby", "podfile": "ruby", "vagrantfile": "ruby", "brewfile": "ruby",
        "guardfile": "ruby", "fastfile": "ruby", "appfile": "ruby", "dangerfile": "ruby", "gemfile.lock": "plaintext",
        "jenkinsfile": "groovy",
        "pipfile": "toml", "pipfile.lock": "json", "poetry.lock": "toml", "uv.lock": "toml", "cargo.lock": "toml",
        "pyproject.toml": "toml", "cargo.toml": "toml",
        "requirements.txt": "pip-requirements", "requirements-dev.txt": "pip-requirements",
        "constraints.txt": "pip-requirements", "dev-requirements.txt": "pip-requirements",
        "package.json": "json", "package-lock.json": "json", "tsconfig.json": "jsonc", "jsconfig.json": "jsonc",
        ".eslintrc": "json", ".prettierrc": "json", ".babelrc": "json", ".jshintrc": "json", ".swcrc": "json",
        "composer.lock": "json", "yarn.lock": "yaml", "pnpm-lock.yaml": "yaml",
        "go.mod": "go.mod", "go.sum": "plaintext", "go.work": "go.mod",
        "package.swift": "swift", "package.resolved": "json",
        "docker-compose.yml": "yaml", "docker-compose.yaml": "yaml", "compose.yml": "yaml", "compose.yaml": "yaml",
        "nginx.conf": "ini", "procfile": "yaml", ".gitignore": "ignore", ".gitattributes": "ignore",
        ".dockerignore": "ignore", ".npmignore": "ignore", ".prettierignore": "ignore", ".eslintignore": "ignore",
        ".env": "ini", ".editorconfig": "ini", ".gitconfig": "ini", ".gitmodules": "ini", ".npmrc": "ini",
        ".bashrc": "shellscript", ".zshrc": "shellscript", ".profile": "shellscript", ".bash_profile": "shellscript",
        ".zprofile": "shellscript", ".bash_aliases": "shellscript", ".zshenv": "shellscript",
        ".python-version": "plaintext", ".nvmrc": "plaintext", ".node-version": "plaintext", ".ruby-version": "plaintext",
        "license": "plaintext", "licence": "plaintext", "copying": "plaintext", "readme": "plaintext",
        "authors": "plaintext", "contributors": "plaintext", "changelog": "plaintext", "notice": "plaintext",
        "codeowners": "ignore", "info.plist": "xml",
    ]

    // the extensions of the files that are not text (a viewer shows them)
    static let kindByExt: [String: FileKind] = {
        var m: [String: FileKind] = ["pdf": .pdf]
        for e in ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "ico", "icns", "heic", "heif", "avif", "jfif"] { m[e] = .image }
        for e in ["mp3", "wav", "ogg", "oga", "m4a", "flac", "aac", "aif", "aiff", "caf", "opus", "mid", "midi"] { m[e] = .audio }
        for e in ["mp4", "mov", "m4v", "webm", "mkv", "avi", "3gp", "mpg", "mpeg", "ogv"] { m[e] = .video }
        for e in ["ttf", "otf", "woff", "woff2", "ttc", "eot"] { m[e] = .font }
        for e in ["zip", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "7z", "rar", "zst", "lz", "lzma", "z",
                  "jar", "war", "apk", "ipa", "dmg", "iso", "pkg", "deb", "rpm", "whl", "egg", "nupkg", "xcarchive"] { m[e] = .archive }
        for e in ["glb", "stl", "fbx", "usdz", "usd", "usda", "usdc", "ply", "3ds", "blend", "abc"] { m[e] = .model3D }
        for e in ["wasm", "a", "o", "so", "dylib", "dll", "exe", "bin", "class", "pyc", "pyo", "pyd",
                  "sqlite", "sqlite3", "db", "mat", "mlx", "parquet", "feather", "arrow", "h5", "hdf5", "npy", "npz",
                  "pkl", "pickle", "joblib", "onnx", "pt", "pth", "ckpt", "safetensors", "tflite", "mlmodel",
                  "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "pages", "numbers", "key",
                  "psd", "ai", "sketch", "fig", "xcf", "car", "nib", "dat", "data", "img", "lib"] { m[e] = .binary }
        return m
    }()

    // Extensions (or names, for files without one) the user chose to open as text ("Open Anyway")
    private static let associationsKey = "files.textAssociations"
    private static let lock = NSLock()
    private static var associationsCache: Set<String>?       // read for every file of a folder: kept in memory
    static var textAssociations: Set<String> {
        get {
            lock.lock(); defer { lock.unlock() }
            if let c = associationsCache { return c }
            let v = Set(UserDefaults.standard.stringArray(forKey: associationsKey) ?? [])
            associationsCache = v
            return v
        }
        set {
            lock.lock(); defer { lock.unlock() }
            associationsCache = newValue
            UserDefaults.standard.set(Array(newValue).sorted(), forKey: associationsKey)
        }
    }
    static func associationKey(_ path: String) -> String {
        let e = Workspace.ext(path)
        return e.isEmpty ? "name:" + (path as NSString).lastPathComponent.lowercased() : e
    }

    static func fileName(_ path: String) -> String { (path as NSString).lastPathComponent.lowercased() }

    // the kind of a file, from its extension and name only (no reading)
    static func kind(_ path: String) -> FileKind {
        let name = fileName(path)
        if languageByName[name] != nil { return .text }
        let e = Workspace.ext(path)
        if languageByExt[e] != nil { return .text }
        if textAssociations.contains(associationKey(path)) { return .text }
        if let k = kindByExt[e] { return k }
        // README, LICENSE, Dockerfile… and dotfiles (.gitignore, .env.local): text, like VS Code
        if e.isEmpty || name.hasPrefix(".") { return .text }
        // .env.local, .env.production: dotenv files
        if name.hasPrefix(".env") { return .text }
        return .binary      // an unknown extension: the viewer offers "Open Anyway"
    }

    static func isText(_ path: String) -> Bool { kind(path) == .text }

    // the language of a text file (its colors and the name in the status bar)
    static func languageID(_ path: String) -> String {
        let name = fileName(path)
        if let id = languageByName[name] { return id }
        let e = Workspace.ext(path)
        if let id = languageByExt[e] { return id }
        if name.hasPrefix(".env") { return "ini" }
        if name.hasSuffix("file") && !name.contains(".") { return "ruby" }      // Fastfile, Matchfile…
        switch kind(path) {
        case .text: return "plaintext"
        case .pdf: return "pdf"
        case .image: return "image"
        case .audio: return "audio"
        case .video: return "video"
        case .font: return "font"
        case .archive: return "archive"
        case .model3D, .binary: return "binary"
        }
    }

    static func displayName(_ path: String) -> String { LanguageCatalog.name(languageID(path)) }

    // Looks at the first bytes: true when they are text (UTF-8, no NUL bytes), like VS Code does for unknown files
    static func looksLikeText(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: 8192)) ?? Data()
        if data.isEmpty { return true }
        if data.contains(0) { return false }
        if String(data: data, encoding: .utf8) != nil { return true }
        // the 8 KB may cut a character in two: try without the last 3 bytes
        return String(data: data.dropLast(3), encoding: .utf8) != nil
    }
}

// MARK: - The "Classic" icons of the files: one color, in the spirit of Seti (the others are in FileIcons.swift)

extension FileIcon {
    static func style(for path: String) -> (CI, Color) {
        let id = FileTypes.languageID(path)
        switch id {
        case "json", "jsonc", "jsonl": return (.json, Color(hex: 0xCBCB41))
        case "ipynb": return (.notebook, Color(hex: 0xE37933))
        case "markdown", "restructuredtext", "asciidoc": return (.markdown, Color(hex: 0x519ABA))
        case "csv", "tsv": return (.table, Color(hex: 0x8DC149))
        case "html", "vue", "svelte", "astro", "handlebars", "pug": return (.code, Color(hex: 0xE37933))
        case "xml", "svg": return (.code, Color(hex: 0xE37933))
        case "css", "scss", "sass", "less": return (.code, Color(hex: 0x519ABA))
        case "sql", "prisma": return (.database, Color(hex: 0xF55385))
        case "c", "cpp", "objective-c", "csharp": return (.code, Color(hex: 0x519ABA))
        case "java", "kotlin", "scala", "groovy": return (.code, Color(hex: 0xCC3E44))
        case "go", "go.mod", "dart": return (.code, Color(hex: 0x519ABA))
        case "rust", "swift", "zig": return (.code, Color(hex: 0xE37933))
        case "typescript", "javascriptreact", "fsharp": return (.code, Color(hex: 0x519ABA))
        case "javascript": return (.code, Color(hex: 0xCBCB41))
        case "shellscript", "powershell", "bat": return (.terminal, Color(hex: 0x4D5A5E))
        case "ruby", "elixir", "erlang": return (.code, Color(hex: 0xCC3E44))
        case "php", "perl", "lua", "r", "julia", "haskell", "clojure", "vb": return (.code, Color(hex: 0xA074C4))
        case "asm", "fortran", "cobol", "wat": return (.fileBinary, Color(hex: 0x6D8086))
        case "solidity", "graphql", "proto3": return (.code, Color(hex: 0xF55385))
        case "yaml", "toml", "ini", "properties", "hcl", "dockerfile", "makefile", "cmake", "pbxproj":
            return (.gear, Color(hex: 0x6D8086))
        case "ignore": return (.gear, Color(hex: 0x41535B))
        case "pip-requirements": return (.package, Color(hex: 0x519ABA))
        case "latex", "bibtex": return (.book, Color(hex: 0x8DC149))
        case "diff": return (.diff, Color(hex: 0xCBCB41))
        case "log": return (.output, Color(hex: 0x6D8086))
        case "pdf": return (.filePdf, Color(hex: 0xE5534B))
        case "image": return (.fileMedia, Color(hex: 0xA074C4))
        case "audio", "video": return (.fileMedia, Color(hex: 0xF55385))
        case "font": return (.textSize, Color(hex: 0xCC3E44))
        case "archive": return (.fileZip, Color(hex: 0xCBCB41))
        case "binary": return (.fileBinary, Color(hex: 0x6D8086))
        default:
            if FileTypes.fileName(path).hasPrefix("license") || FileTypes.fileName(path) == "copying" {
                return (.book, Color(hex: 0xCBCB41))
            }
            return (.file, Color(hex: 0x6D8086))
        }
    }
}
