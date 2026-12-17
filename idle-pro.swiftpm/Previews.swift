import SwiftUI
import UIKit
import AVKit
import WebKit
import SceneKit
import ModelIO
import SceneKit.ModelIO
import CoreText
import SQLite3

// MARK: - Previews of the files that aren't text (tab of FileViewer)
//
// Images (zoom with two fingers), audio and video (AVKit; WebM/Ogg/MKV through WebKit), fonts (samples),
// 3D models (SceneKit: USDZ, USD, DAE, OBJ, STL, PLY, ABC), SQLite databases (tables and queries, read-only),
// archives (list + Extract All). Every file is read away from the interface; a file still in iCloud is
// downloaded first.

enum PreviewFiles {
    // a URL that can be read now: the file itself if it's on the iPad, otherwise a copy made after iCloud
    // downloads it (coordinated read, in the background)
    static func readable(_ u: URL, alwaysCopy: Bool = false) async -> URL? {
        await Task.detached(priority: .userInitiated) { () -> URL? in
            if !alwaysCopy && Workspace.isOnDevice(u) { return u }
            try? FileManager.default.startDownloadingUbiquitousItem(at: u)
            var out: URL?
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &err) { real in
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("preview", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let sub = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                let copy = sub.appendingPathComponent(real.lastPathComponent)
                if (try? FileManager.default.copyItem(at: real, to: copy)) != nil { out = copy }
            }
            return out
        }.value
    }

    static func data(_ u: URL) async -> Data? {
        guard let r = await readable(u) else { return nil }
        return await Task.detached(priority: .userInitiated) { try? Data(contentsOf: r) }.value
    }
}

// MARK: Images

struct ImagePreview: View {
    let url: URL
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let img = image {
                VStack(spacing: 0) {
                    ZoomableImage(image: img)
                    Text("\(Int(img.size.width * img.scale)) × \(Int(img.size.height * img.scale)) pixels")
                        .font(.system(size: 11)).foregroundStyle(VS.descFg)
                        .frame(height: 24)
                }
            } else if failed {
                PreviewMessage(text: "This image can't be shown (format not supported by iPadOS).")
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            if let d = await PreviewFiles.data(url), let i = UIImage(data: d) { image = i } else { failed = true }
        }
    }
}

struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let s = UIScrollView()
        s.minimumZoomScale = 0.05
        s.maximumZoomScale = 20
        s.delegate = context.coordinator
        s.backgroundColor = .clear
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.layer.magnificationFilter = .nearest       // pixels stay sharp when zoomed (like VS Code)
        s.addSubview(iv)
        context.coordinator.imageView = iv
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        s.addGestureRecognizer(tap)
        return s
    }

    func updateUIView(_ s: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
        DispatchQueue.main.async { context.coordinator.fit(s) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        private var fitted = false
        private var fitScale: CGFloat = 1
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        func fit(_ s: UIScrollView) {
            guard let iv = imageView, let img = iv.image, s.bounds.width > 0, !fitted else { return }
            fitted = true
            iv.frame = CGRect(origin: .zero, size: img.size)
            s.contentSize = img.size
            let k = min(1, min(s.bounds.width / img.size.width, s.bounds.height / img.size.height))
            fitScale = k
            s.zoomScale = k
            center(s)
        }
        func scrollViewDidZoom(_ s: UIScrollView) { center(s) }
        private func center(_ s: UIScrollView) {
            guard let iv = imageView else { return }
            let dx = max(0, (s.bounds.width - iv.frame.width) / 2)
            let dy = max(0, (s.bounds.height - iv.frame.height) / 2)
            s.contentInset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
        }
        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let s = g.view as? UIScrollView else { return }
            // double tap: real size (1:1), then back to the whole image
            let target: CGFloat = abs(s.zoomScale - 1) < 0.01 ? fitScale : 1
            s.setZoomScale(target, animated: true)
        }
    }
}

// MARK: Audio and video

struct MediaPreview: View {
    let url: URL
    @State private var player: AVPlayer?
    @State private var webURL: URL?
    @State private var failed = false

    // formats AVFoundation doesn't play: WebKit tries (WebM, Ogg, MKV)
    static let webFormats: Set<String> = ["webm", "ogg", "oga", "ogv", "opus", "mkv"]

    var body: some View {
        Group {
            if let p = player {
                VideoPlayer(player: p)
            } else if let w = webURL {
                MediaWebView(url: w)
            } else if failed {
                PreviewMessage(text: "This file can't be played.")
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            let web = MediaPreview.webFormats.contains(Workspace.ext(url.path))
            // WebKit runs in another process: it gets a copy in the app's temporary folder
            guard let r = await PreviewFiles.readable(url, alwaysCopy: web) else { failed = true; return }
            if web { webURL = r } else { player = AVPlayer(url: r) }
        }
        .onDisappear { player?.pause() }
    }
}

struct MediaWebView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        let w = WKWebView(frame: .zero, configuration: c)
        w.isOpaque = false
        w.backgroundColor = .black
        let audio = ["oga", "opus"].contains(Workspace.ext(url.path)) || url.path.lowercased().hasSuffix(".ogg")
        let tag = audio ? "audio" : "video"
        let html = """
        <html><head><meta name="viewport" content="width=device-width"></head>
        <body style="margin:0;background:#000;display:flex;align-items:center;justify-content:center;height:100vh">
        <\(tag) src="\(url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")" controls playsinline style="max-width:100%;max-height:100%"
          onerror="document.body.innerHTML='<p style=&quot;color:#ccc;font:14px -apple-system&quot;>iPadOS can\\'t play this format.</p>'"></\(tag)>
        </body></html>
        """
        // the page sits next to the copy of the media (both in the temporary folder)
        let page = url.deletingLastPathComponent().appendingPathComponent("player.html")
        try? html.write(to: page, atomically: true, encoding: .utf8)
        w.loadFileURL(page, allowingReadAccessTo: url.deletingLastPathComponent())
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {}
}

// MARK: Fonts

struct FontPreview: View {
    let url: URL
    @State private var fonts: [UIFont] = []
    @State private var failed = false
    @State private var sample = "The quick brown fox jumps over the lazy dog"

    var body: some View {
        Group {
            if !fonts.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        TextField("Sample text", text: $sample)
                            .font(.system(size: 13)).foregroundStyle(VS.fg)
                            .padding(.horizontal, 8).frame(height: 28)
                            .background(VS.input, in: RoundedRectangle(cornerRadius: 4))
                            .agentField("fontPreview.sample", "Sample text of the font preview", text: $sample)
                        ForEach(fonts.indices, id: \.self) { i in
                            fontBlock(fonts[i])
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if failed {
                PreviewMessage(text: "This font can't be read by iPadOS.")
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            guard let d = await PreviewFiles.data(url),
                  let list = CTFontManagerCreateFontDescriptorsFromData(d as CFData) as? [CTFontDescriptor], !list.isEmpty else {
                failed = true
                return
            }
            fonts = list.map { CTFontCreateWithFontDescriptor($0, 24, nil) as UIFont }
        }
    }

    private func fontBlock(_ f: UIFont) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(f.familyName) — \(f.fontName)")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.descFg)
            Text("ABCDEFGHIJKLMNOPQRSTUVWXYZ\nabcdefghijklmnopqrstuvwxyz\n0123456789 !?&@#%(){}[]")
                .font(Font(f.withSize(20))).foregroundStyle(VS.fg)
            ForEach([12, 18, 24, 36, 48, 72], id: \.self) { s in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(s)").font(.system(size: 10)).foregroundStyle(VS.descFg).frame(width: 24, alignment: .trailing)
                    Text(sample).font(Font(f.withSize(CGFloat(s)))).foregroundStyle(VS.fg).lineLimit(1)
                }
            }
        }
    }
}

// MARK: 3D models

struct ModelPreview: View {
    let url: URL
    @State private var scene: SCNScene?
    @State private var failed: String?

    static let native: Set<String> = ["usdz", "usd", "usda", "usdc", "dae", "scn", "abc"]
    static let modelIO: Set<String> = ["obj", "stl", "ply"]

    var body: some View {
        Group {
            if let s = scene {
                SceneHost(scene: s)
            } else if let f = failed {
                PreviewMessage(text: f)
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            let e = Workspace.ext(url.path)
            guard ModelPreview.native.contains(e) || ModelPreview.modelIO.contains(e) else {
                failed = e == "glb" || e == "gltf"
                    ? "glTF models can't be shown yet (iPadOS reads USDZ, OBJ, STL, PLY, DAE)."
                    : "This 3D format can't be shown on the iPad."
                return
            }
            guard let r = await PreviewFiles.readable(url) else { failed = "The file couldn't be read."; return }
            if ModelPreview.native.contains(e), let s = try? SCNScene(url: r) {
                scene = s
            } else {
                let asset = MDLAsset(url: r)
                asset.loadTextures()
                if asset.count > 0 { scene = SCNScene(mdlAsset: asset) } else { failed = "The model is empty or can't be read." }
            }
        }
    }
}

struct SceneHost: UIViewRepresentable {
    let scene: SCNScene
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = scene
        v.allowsCameraControl = true            // one finger turns, two fingers move, pinch zooms
        v.autoenablesDefaultLighting = true
        v.backgroundColor = UIColor(white: 0.13, alpha: 1)
        v.antialiasingMode = .multisampling4X
        return v
    }
    func updateUIView(_ v: SCNView, context: Context) { if v.scene !== scene { v.scene = scene } }
}

// MARK: SQLite databases (read-only)

final class SQLiteReader {
    private var db: OpaquePointer?

    init?(_ url: URL) {
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
    }
    deinit { sqlite3_close(db) }

    func tables() -> [String] {
        (try? query("SELECT name FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%' ORDER BY name").rows.map { $0.first ?? "" }) ?? []
    }

    struct Result { var columns: [String]; var rows: [[String]] }

    func query(_ sql: String, limit: Int = 500) throws -> Result {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            throw ArchiveError.damaged(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(st) }
        let n = Int(sqlite3_column_count(st))
        let cols = (0..<n).map { String(cString: sqlite3_column_name(st, Int32($0))) }
        var rows: [[String]] = []
        while rows.count < limit {
            let r = sqlite3_step(st)
            if r == SQLITE_DONE { break }
            guard r == SQLITE_ROW else { throw ArchiveError.damaged(String(cString: sqlite3_errmsg(db))) }
            rows.append((0..<n).map { i in
                switch sqlite3_column_type(st, Int32(i)) {
                case SQLITE_NULL: return "NULL"
                case SQLITE_BLOB: return "<BLOB \(sqlite3_column_bytes(st, Int32(i))) bytes>"
                default:
                    guard let t = sqlite3_column_text(st, Int32(i)) else { return "" }
                    return String(cString: t)
                }
            })
        }
        return Result(columns: cols, rows: rows)
    }
}

struct SQLitePreview: View {
    let url: URL
    @State private var reader: SQLiteReader?
    @State private var tables: [String] = []
    @State private var selected: String?
    @State private var sql = ""
    @State private var result: SQLiteReader.Result?
    @State private var error: String?
    @State private var failed = false

    var body: some View {
        Group {
            if reader != nil {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("TABLES").font(.system(size: 11)).foregroundStyle(VS.descFg)
                                .padding(.horizontal, 10).frame(height: 26)
                            ForEach(tables, id: \.self) { t in
                                Button { show(t) } label: {
                                    HStack(spacing: 6) {
                                        Codicon(.table, size: 13, color: VS.descFg)
                                        Text(t).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10).frame(height: 24)
                                    .background(selected == t ? VS.accent.opacity(0.25) : Color.clear)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .agentControl("sqlite.table:" + t, "Table \(t)", selected: selected == t) { show(t) }
                            }
                        }
                    }
                    .frame(width: 200)
                    VS.border.frame(width: 1)
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            TextField("SELECT * FROM …", text: $sql)
                                .font(MonoFont.font(12)).foregroundStyle(VS.fg)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .onSubmit { run() }
                                .agentField("sqlite.query", "SQL query on the database (read-only)", text: $sql, submit: { run() })
                            VSButton(title: "Run Query") { run() }
                        }
                        .padding(.horizontal, 8).frame(height: 34)
                        VS.border.frame(height: 1)
                        if let e = error {
                            Text(e).font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if let r = result {
                            TableGrid(columns: r.columns, rows: r.rows)
                        } else {
                            PreviewMessage(text: "Choose a table or write a query.")
                        }
                    }
                }
            } else if failed {
                PreviewMessage(text: "This file isn't an SQLite database, or it's damaged.")
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            guard let r = await PreviewFiles.readable(url), let db = SQLiteReader(r) else { failed = true; return }
            reader = db
            tables = db.tables()
            if let first = tables.first { show(first) }
        }
    }

    private func show(_ t: String) {
        selected = t
        sql = "SELECT * FROM \"\(t.replacingOccurrences(of: "\"", with: "\"\""))\" LIMIT 500"
        run()
    }

    private func run() {
        guard let db = reader else { return }
        do {
            result = try db.query(sql)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// A table of strings (SQLite results, CSV files)
struct TableGrid: View {
    let columns: [String]
    let rows: [[String]]

    private var widths: [CGFloat] {
        (0..<columns.count).map { c in
            let longest = ([columns[c]] + rows.prefix(200).map { c < $0.count ? $0[c] : "" }).map(\.count).max() ?? 4
            return min(280, max(60, CGFloat(longest) * 7.5 + 16))
        }
    }

    var body: some View {
        let w = widths
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(rows.indices, id: \.self) { r in
                        row(rows[r], w, header: false)
                            .background(r % 2 == 1 ? Color.white.opacity(0.03) : Color.clear)
                    }
                } header: {
                    row(columns, w, header: true).background(VS.panel)
                }
            }
        }
        .agentControl("table.grid", "Table with \(columns.count) columns (\(columns.prefix(8).joined(separator: ", "))) and \(rows.count) rows",
                      role: "table", enabled: false, action: nil)
    }

    private func row(_ cells: [String], _ w: [CGFloat], header: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(w.indices, id: \.self) { c in
                Text(c < cells.count ? cells[c] : "")
                    .font(header ? .system(size: 12, weight: .semibold) : MonoFont.font(12))
                    .foregroundStyle(VS.fg)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(width: w[c], height: 24, alignment: .leading)
                    .overlay(alignment: .trailing) { VS.border.frame(width: 1) }
            }
        }
        .overlay(alignment: .bottom) { VS.border.frame(height: 1) }
    }
}

// MARK: Archives

struct ArchivePreview: View {
    let path: String
    @ObservedObject var ws: Workspace
    @State private var entries: [ArchiveEntry] = []
    @State private var failed: String?
    @State private var loading = true
    @State private var extracting = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(loading ? "Reading the archive…" : "\(entries.filter { !$0.isDirectory }.count) files")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg)
                Spacer()
                if extracting { ProgressView().controlSize(.small) }
                VSButton(title: "Extract All", enabled: failed == nil && !loading && !extracting) { extract() }
            }
            .padding(.horizontal, 12).frame(height: 36)
            VS.border.frame(height: 1)
            if let f = failed {
                PreviewMessage(text: f)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entries) { e in
                            HStack(spacing: 6) {
                                FileIcon(path: e.path, size: 14)
                                Text(e.path).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
                                Spacer(minLength: 8)
                                if !e.isDirectory {
                                    Text(ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file))
                                        .font(.system(size: 11)).foregroundStyle(VS.descFg)
                                }
                            }
                            .padding(.horizontal, 12).frame(height: 22)
                        }
                    }
                }
                .agentControl("archive.list", "Files in the archive: " + entries.prefix(30).map(\.path).joined(separator: ", "),
                              role: "list", enabled: false, action: nil)
            }
        }
        .task(id: path) {
            loading = true
            let name = (path as NSString).lastPathComponent
            guard let d = await PreviewFiles.data(ws.absoluteURL(path)) else { failed = "The archive couldn't be read."; loading = false; return }
            let r: Result<[ArchiveEntry], Error> = await Task.detached(priority: .userInitiated) {
                Result { try Archive.list(d, name: name) }
            }.value
            switch r {
            case .success(let e): entries = e
            case .failure(let e): failed = e.localizedDescription
            }
            loading = false
        }
    }

    // into a new folder next to the archive, named like it ("project.zip" → "project/", or "project 2/")
    private func extract() {
        extracting = true
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        var base = name
        for suffix in [".tar.gz", ".tar.xz", ".tgz", ".txz", "." + Workspace.ext(name)] where base.lowercased().hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            break
        }
        if base.isEmpty { base = "archive" }
        let src = ws.absoluteURL(path)
        let rootDir = parent.isEmpty ? ws.absoluteURL("") : ws.absoluteURL(parent)
        Task {
            guard let d = await PreviewFiles.data(src) else { extracting = false; return }
            let outcome: Result<(String, Int), Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    let fm = FileManager.default
                    var folder = base
                    var n = 2
                    while fm.fileExists(atPath: rootDir.appendingPathComponent(folder).path) {
                        folder = "\(base) \(n)"
                        n += 1
                    }
                    let dest = rootDir.appendingPathComponent(folder, isDirectory: true)
                    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                    var count = 0
                    for (p, data) in try Archive.files(d, name: name) {
                        guard let safe = Archive.safePath(p) else { continue }
                        let f = dest.appendingPathComponent(safe)
                        try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try data.write(to: f, options: .atomic)
                        count += 1
                    }
                    return (folder, count)
                }
            }.value
            extracting = false
            switch outcome {
            case .success(let (folder, count)):
                ws.refresh()
                AppNotifications.shared.post("Extracted \(count) files into \(folder)")
            case .failure(let e):
                ws.notice = "Couldn't extract \(name): \(e.localizedDescription)"
            }
        }
    }
}

// MARK: A short message in the middle of a preview

struct PreviewMessage: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13)).foregroundStyle(VS.descFg)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
