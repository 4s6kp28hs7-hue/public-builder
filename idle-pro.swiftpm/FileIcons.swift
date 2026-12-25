import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - The icons of the files (Settings › Icons)
// Every type of file has a default icon, for many languages also their original logo, the old one-color icon, and
// any picture of the user. The choices are in SettingsStore.fileIcons (saved, kept in the profiles, in settings.json).
// The list of the types and their pictures: FileIconCatalog.swift, written by tools/file_icons.py.

struct FileIconType: Identifiable, Equatable {
    let index: Int                  // its cell in the two sheets
    let id: String
    let name: String
    let files: String               // ".py .pyw": shown in Settings
    let category: String
    let hasMaterial: Bool
    let hasOriginal: Bool

    // the files with this icon, for a sample: ".cpp" → "x.cpp", "Dockerfile" → "Dockerfile"
    var sample: String {
        let first = files.split(separator: " ").first.map(String.init) ?? "x"
        return category != FileIconCatalog.categories.last && first.hasPrefix(".") ? "x" + first : first
    }

    // the icons the user can choose from, the default first
    var styles: [FileIconStyle] {
        var out: [FileIconStyle] = [.standard]
        if hasOriginal || id == "python" { out.append(.original) }
        if hasMaterial && FileIcons.drawn.contains(id) { out.append(.material) }
        if id != "python" && id != "pdf" && id != "archive" { out.append(.classic) }
        return out
    }

    func matches(_ words: [String]) -> Bool {
        let all = (name + " " + files + " " + id).lowercased()
        return words.allSatisfy { all.contains($0) }
    }
}

enum FileIconStyle: String, Codable, CaseIterable {
    case standard = "default", original, material, classic

    var title: String {
        switch self {
        case .standard: return "Default"
        case .original: return "Original"
        case .material: return "Material"
        case .classic: return "Classic"
        }
    }
}

// What the user chose
struct FileIconPrefs: Codable, Equatable {
    var pack: String = FileIconStyle.standard.rawValue      // the icons of every type without its own choice
    var types: [String: String] = [:]                       // type → a style, or "custom"
    var images: [String: String] = [:]                      // type → the picture of the user (a file of FileIcons.folder)
    var folders = false                                     // folders have an icon too
    var folderColor: UInt32? = nil                          // nil = the accent color

    static let custom = "custom"
    private static let key = "set.fileIcons"

    static func load() -> FileIconPrefs {
        guard let d = UserDefaults.standard.data(forKey: key),
              let p = try? JSONDecoder().decode(FileIconPrefs.self, from: d) else { return FileIconPrefs() }
        return p
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: FileIconPrefs.key) }
    }

    var packStyle: FileIconStyle { FileIconStyle(rawValue: pack) ?? .standard }

    // the name of the user's picture, when it is the one in use
    func image(of type: FileIconType) -> String? {
        types[type.id] == FileIconPrefs.custom ? images[type.id] : nil
    }

    // the style in use (a type without that style keeps its default)
    func style(of type: FileIconType) -> FileIconStyle {
        let s = types[type.id].flatMap(FileIconStyle.init(rawValue:)) ?? packStyle
        return type.styles.contains(s) ? s : .standard
    }
}

enum FileIcons {
    // drawn by the app: Python in the colors of the theme, the bird of Swift, the PDF and zip of the Codicons
    static let drawn: Set<String> = ["python", "swift", "pdf", "archive"]

    static let byID: [String: FileIconType] =
        Dictionary(FileIconCatalog.types.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    static func entry(_ id: String) -> FileIconType { byID[id] ?? FileIconCatalog.types[0] }

    // MARK: The type of a file

    // files known by their whole name (lowercased)
    private static let names: [String: String] = {
        var m: [String: String] = [:]
        func add(_ id: String, _ list: [String]) { for n in list { m[n] = id } }
        add("git", [".gitignore", ".gitattributes", ".gitmodules", ".gitconfig", ".gitkeep", ".mailmap"])
        add("node", ["package.json", ".nvmrc", ".node-version"])
        add("npm", ["package-lock.json", ".npmrc", ".npmignore", "npm-shrinkwrap.json"])
        add("yarn", ["yarn.lock", ".yarnrc", ".yarnrc.yml"])
        add("pnpm", ["pnpm-lock.yaml", "pnpm-workspace.yaml"])
        add("tsconfig", ["tsconfig.json", "jsconfig.json"])
        add("eslint", [".eslintrc", ".eslintrc.json", ".eslintrc.js", ".eslintrc.cjs", ".eslintignore",
                       "eslint.config.js", "eslint.config.mjs", "eslint.config.ts"])
        add("prettier", [".prettierrc", ".prettierrc.json", ".prettierignore", "prettier.config.js"])
        add("editorconfig", [".editorconfig"])
        add("dockerfile", [".dockerignore", "docker-compose.yml", "docker-compose.yaml", "compose.yml", "compose.yaml"])
        add("pip-requirements", ["pyproject.toml", "pipfile", "setup.cfg", ".python-version"])
        add("go.mod", ["go.sum", "go.work"])
        add("rust", ["cargo.toml", "cargo.lock"])
        add("gemfile", ["gemfile", "gemfile.lock", ".ruby-version"])
        add("nginx", ["nginx.conf"])
        add("jenkins", ["jenkinsfile"])
        add("lock", ["pipfile.lock", "poetry.lock", "uv.lock", "composer.lock", "package.resolved"])
        return m
    }()

    // the start of the name, for README.md, LICENSE.txt…
    private static let starts: [(String, String)] = [
        ("readme", "readme"), ("license", "license"), ("licence", "license"), ("copying", "license"),
        ("changelog", "changelog"), (".env", "env"), ("dockerfile", "dockerfile"), ("requirements", "pip-requirements")
    ]

    // the extensions whose icon isn't the one of their language or kind
    private static let extensions: [String: String] = [
        "h": "h", "tsx": "typescriptreact", "lock": "lock", "wasm": "wat", "obj": "model3D",
        "doc": "word", "docx": "word", "odt": "word", "pages": "word", "rtf": "word",
        "xls": "excel", "xlsx": "excel", "ods": "excel", "numbers": "excel",
        "ppt": "powerpoint", "pptx": "powerpoint", "odp": "powerpoint", "key": "powerpoint",
        "db": "sqlite", "sqlite": "sqlite", "sqlite3": "sqlite", "pyc": "python"
    ]

    // languages that share an icon
    private static let shared: [String: String] = [
        "jsonc": "json", "jsonl": "json", "scss": "sass", "tsv": "csv", "properties": "ini", "obj": "model3D"
    ]

    static func typeID(_ path: String) -> String {
        let name = FileTypes.fileName(path)
        if let id = names[name] { return id }
        let ext = Workspace.ext(path)
        // readme.md and license.txt, not readme.py
        if ext.isEmpty || name.hasPrefix(".") || ["md", "txt", "rst", "markdown", "adoc"].contains(ext) {
            for (start, id) in starts where name.hasPrefix(start) { return id }
        }
        if let id = extensions[ext] { return id }
        switch FileTypes.kind(path) {
        case .text: break
        case .pdf: return "pdf"
        case .image: return "image"
        case .audio: return "audio"
        case .video: return "video"
        case .font: return "font"
        case .archive: return "archive"
        case .model3D: return "model3D"
        case .binary: return "binary"
        }
        let language = FileTypes.languageID(path)
        let id = shared[language] ?? language
        return byID[id] == nil ? "plaintext" : id
    }

    static func entry(of path: String) -> FileIconType { entry(typeID(path)) }

    // MARK: The pictures of the app

    private static var sheets: [String: CGImage] = [:]
    private static var cells: [String: UIImage] = [:]

    // The whole sheet is decoded once: its pieces share the memory
    private static func sheet(_ name: String) -> CGImage? {
        if let s = sheets[name] { return s }
        guard let d = NSDataAsset(name: name)?.data, let png = UIImage(data: d) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let drawn = UIGraphicsImageRenderer(size: png.size, format: format).image { _ in png.draw(at: .zero) }
        sheets[name] = drawn.cgImage
        return drawn.cgImage
    }

    static func picture(_ type: FileIconType, original: Bool) -> UIImage? {
        let name = original ? "FileIconsOriginal" : "FileIconsMaterial"
        let key = name + type.id
        if let c = cells[key] { return c }
        let side = FileIconCatalog.cell
        let rect = CGRect(x: type.index % FileIconCatalog.columns * side, y: type.index / FileIconCatalog.columns * side,
                          width: side, height: side)
        guard let piece = sheet(name)?.cropping(to: rect) else { return nil }
        let image = UIImage(cgImage: piece)
        cells[key] = image
        return image
    }

    // MARK: The pictures of the user

    static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FileIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    static let side = 192                                   // every picture becomes a square PNG of this size
    private static var mine: [String: UIImage] = [:]
    private static var absent: Set<String> = []             // a profile of another device: its picture isn't here

    static func userPicture(_ name: String) -> UIImage? {
        if let i = mine[name] { return i }
        if absent.contains(name) { return nil }
        guard let i = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else {
            absent.insert(name)
            return nil
        }
        mine[name] = i
        return i
    }

    // Any picture → a square PNG with its transparency, the picture whole in the middle. Runs in the background.
    static func squarePNG(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              small.width > 0, small.height > 0 else { return nil }
        let full = CGFloat(side)
        let k = min(full / CGFloat(small.width), full / CGFloat(small.height))
        let w = CGFloat(small.width) * k
        let h = CGFloat(small.height) * k
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: full, height: full), format: format).pngData { _ in
            UIImage(cgImage: small).draw(in: CGRect(x: (full - w) / 2, y: (full - h) / 2, width: w, height: h))
        }
    }

    // the picture becomes the icon of the type; false = it isn't a picture
    @MainActor
    static func setPicture(_ data: Data, for type: FileIconType) async -> Bool {
        let made: Data? = await Task.detached(priority: .userInitiated) { FileIcons.squarePNG(data) }.value
        guard let png = made else { return false }
        let start = type.id.replacingOccurrences(of: ".", with: "-")
        let name = "\(start)-\(UUID().uuidString.prefix(8)).png"
        do { try png.write(to: folder.appendingPathComponent(name), options: .atomic) } catch { return false }
        var p = SettingsStore.shared.fileIcons
        p.images[type.id] = name
        p.types[type.id] = FileIconPrefs.custom
        SettingsStore.shared.fileIcons = p
        clean()
        return true
    }

    static func removePicture(of type: FileIconType) {
        var p = SettingsStore.shared.fileIcons
        p.images[type.id] = nil
        if p.types[type.id] == FileIconPrefs.custom { p.types[type.id] = nil }
        SettingsStore.shared.fileIcons = p
        clean()
    }

    // the pictures no profile uses any more are deleted
    private static func clean() {
        var used = Set(SettingsStore.shared.fileIcons.images.values)
        for profile in AccountStore.shared.profiles {
            if let p = profile.settings.fileIcons { used.formUnion(p.images.values) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for f in files where !used.contains(f) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
            mine[f] = nil
        }
    }

    // MARK: Changes

    static func choose(_ style: FileIconStyle, for type: FileIconType) {
        SettingsStore.shared.fileIcons.types[type.id] = style.rawValue
    }

    static func usePicture(for type: FileIconType) {
        SettingsStore.shared.fileIcons.types[type.id] = FileIconPrefs.custom
    }

    // all the types at once: the pictures of the user stay where they are
    static func choosePack(_ style: FileIconStyle) {
        var p = SettingsStore.shared.fileIcons
        p.pack = style.rawValue
        p.types = p.types.filter { $0.value == FileIconPrefs.custom }
        SettingsStore.shared.fileIcons = p
    }

    // back to the start: also the pictures of the user go away (not the folder icons)
    static func resetAll() {
        var p = SettingsStore.shared.fileIcons
        p.pack = FileIconStyle.standard.rawValue
        p.types = [:]
        p.images = [:]
        SettingsStore.shared.fileIcons = p
        clean()
    }
}

// MARK: - The icon of a file, everywhere in the app

struct FileIcon: View {
    let path: String
    var size: CGFloat = 16
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        let type = FileIcons.entry(of: path)
        let prefs = settings.fileIcons
        if let name = prefs.image(of: type), let picture = FileIcons.userPicture(name) {
            FileIconPicture(image: picture, size: size)
        } else {
            FileIconDrawing(type: type, style: prefs.style(of: type), path: path, size: size)
        }
    }
    // style(for:), the one-color icons, is in FileTypes.swift
}

struct FileIconPicture: View {
    let image: UIImage
    let size: CGFloat

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

// One style of a type (also in Settings, where every style is shown)
struct FileIconDrawing: View {
    let type: FileIconType
    let style: FileIconStyle
    var path: String? = nil
    let size: CGFloat

    var body: some View {
        switch style {
        case .standard: standard
        case .original: original
        case .material: picture(original: false)
        case .classic: classic
        }
    }

    @ViewBuilder private var standard: some View {
        if type.id == "python" {
            PythonLogo(size: size * 0.875).frame(width: size, height: size)
        } else if type.id == "swift" {
            // the Swift bird of SF Symbols (Apple allows it only to mean Swift), in the orange of Swift
            Image(systemName: "swift")
                .font(.system(size: size * 0.8125, weight: .semibold))
                .foregroundStyle(Color(hex: 0xF05138))
                .frame(width: size, height: size)
        } else if FileIcons.drawn.contains(type.id) {
            classic
        } else {
            picture(original: false)
        }
    }

    @ViewBuilder private var original: some View {
        if type.id == "python" {
            // blue and yellow, with the same shape (no eyes)
            ZStack {
                PySnake(first: true).fill(Color(hex: 0x3776AB))
                PySnake(first: false).fill(Color(hex: 0xFFD43B))
            }
            .frame(width: size * 0.875, height: size * 0.875)
            .frame(width: size, height: size)
        } else {
            picture(original: true)
        }
    }

    @ViewBuilder private func picture(original: Bool) -> some View {
        if let i = FileIcons.picture(type, original: original) {
            FileIconPicture(image: i, size: size)
        } else {
            classic
        }
    }

    private var classic: some View {
        let st = FileIcon.style(for: path ?? type.sample)
        return Codicon(st.0, size: size, color: st.1)
    }
}

// MARK: - The icon of a folder (Settings › Icons › Folders)
// A folder with a tab and a lighter front, like the ones of a desktop, in the accent color or in the user's color

struct FolderIcon: View {
    var color: UInt32? = nil        // nil = the one of the settings
    var size: CGFloat = 16
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        let c = color ?? settings.fileIcons.folderColor ?? settings.accentHex
        ZStack {
            FolderBack().fill(Color(hex: Color.mix(c, 0x000000, 0.22)))
            FolderFront().fill(LinearGradient(colors: [Color(hex: Color.mix(c, 0xFFFFFF, 0.34)), Color(hex: Color.mix(c, 0xFFFFFF, 0.08))],
                                              startPoint: .top, endPoint: .bottom))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// shapes in a square of 16 × 16
private struct FolderBack: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 16
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * k, y: r.minY + y * k) }
        var a = Path()
        a.move(to: p(0.8, 12))
        a.addLine(to: p(0.8, 3.7))
        a.addQuadCurve(to: p(2.2, 2.3), control: p(0.8, 2.3))
        a.addLine(to: p(5.4, 2.3))
        a.addQuadCurve(to: p(6.7, 2.9), control: p(6.2, 2.3))
        a.addQuadCurve(to: p(8, 3.6), control: p(7.2, 3.6))
        a.addLine(to: p(13.8, 3.6))
        a.addQuadCurve(to: p(15.2, 5), control: p(15.2, 3.6))
        a.addLine(to: p(15.2, 12))
        a.closeSubpath()
        return a
    }
}

private struct FolderFront: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 16
        // drawn line by line: a path that is only a rounded rectangle is replaced by SwiftUI with a layer of its own,
        // which came out 16 × 16 (a tall folder) in the card of a new file
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * k, y: r.minY + y * k) }
        var a = Path()
        a.move(to: p(2.4, 5.1))
        a.addLine(to: p(13.6, 5.1))
        a.addQuadCurve(to: p(15.2, 6.7), control: p(15.2, 5.1))
        a.addLine(to: p(15.2, 12.3))
        a.addQuadCurve(to: p(13.6, 13.9), control: p(15.2, 13.9))
        a.addLine(to: p(2.4, 13.9))
        a.addQuadCurve(to: p(0.8, 12.3), control: p(0.8, 13.9))
        a.addLine(to: p(0.8, 6.7))
        a.addQuadCurve(to: p(2.4, 5.1), control: p(0.8, 5.1))
        a.closeSubpath()
        return a
    }
}
