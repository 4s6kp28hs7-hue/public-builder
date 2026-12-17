import SwiftUI
import PDFKit
import UniformTypeIdentifiers

// Keeps one PDF per .py file (copied into the app, so it stays available)
final class PDFStore: ObservableObject {
    static let shared = PDFStore()
    
    struct Entry: Codable {
        var stored: String
        var name: String
        var page: Int
    }
    
    @Published private(set) var tick = 0
    private var map: [String: Entry] = [:]
    private let dir: URL
    private let mapKey = "pdf.map.v1"
    
    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("PDFs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = UserDefaults.standard.data(forKey: mapKey),
           let m = try? JSONDecoder().decode([String: Entry].self, from: d) {
            map = m
        }
    }
    
    private func save() {
        if let d = try? JSONEncoder().encode(map) { UserDefaults.standard.set(d, forKey: mapKey) }
    }
    
    func url(for key: String) -> URL? {
        guard let e = map[key] else { return nil }
        let u = dir.appendingPathComponent(e.stored)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    
    func name(for key: String) -> String? { map[key]?.name }
    func page(for key: String) -> Int { map[key]?.page ?? 0 }
    
    func setPage(_ p: Int, for key: String) {
        guard map[key] != nil else { return }
        map[key]?.page = p
        save()
    }
    
    @discardableResult
    func attach(_ src: URL, key: String) -> Bool {
        let stored = UUID().uuidString + ".pdf"
        do {
            try FileManager.default.copyItem(at: src, to: dir.appendingPathComponent(stored))
        } catch {
            return false
        }
        if let old = map[key] { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old.stored)) }
        map[key] = Entry(stored: stored, name: src.lastPathComponent, page: 0)
        save()
        tick += 1
        return true
    }
    
    func remove(key: String) {
        guard let e = map[key] else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(e.stored))
        map[key] = nil
        save()
        tick += 1
    }
    
    func move(from old: String, to new: String) {
        guard let e = map[old] else { return }
        map[new] = e
        map[old] = nil
        save()
        tick += 1
    }
}

struct PDFPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    
    func makeCoordinator() -> Coordinator { Coordinator(onPick) }
    
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.pdf], asCopy: true)
        p.allowsMultipleSelection = false
        p.delegate = context.coordinator
        return p
    }
    
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(_ f: @escaping (URL) -> Void) { onPick = f }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL
    let startPage: Int
    let onPage: (Int) -> Void
    
    func makeCoordinator() -> Coordinator { Coordinator(onPage) }
    
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.backgroundColor = UIColor(white: 0.09, alpha: 1)
        if let doc = PDFDocument(url: url) {
            v.document = doc
            if startPage > 0, let p = doc.page(at: min(startPage, doc.pageCount - 1)) {
                DispatchQueue.main.async { v.go(to: p) }
            }
        }
        NotificationCenter.default.addObserver(context.coordinator,
                                               selector: #selector(Coordinator.changed(_:)),
                                               name: .PDFViewPageChanged, object: v)
        return v
    }
    
    func updateUIView(_ v: PDFView, context: Context) {}
    
    final class Coordinator: NSObject {
        let onPage: (Int) -> Void
        init(_ f: @escaping (Int) -> Void) { onPage = f }
        @objc func changed(_ n: Notification) {
            guard let v = n.object as? PDFView, let doc = v.document, let p = v.currentPage else { return }
            onPage(doc.index(for: p))
        }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

// The secondary side bar of the workbench: the PDF attached to the open file
struct PDFPanel: View {
    let fileKey: String?
    let fileName: String
    let onPick: () -> Void
    let onClose: () -> Void
    @ObservedObject private var store = PDFStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @State private var confirmRemove = false
    
    var body: some View {
        let url = fileKey.flatMap { store.url(for: $0) }
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text("PDF")
                    .font(.system(size: 11))
                    .foregroundStyle(VS.fg)
                if let n = fileKey.flatMap({ store.name(for: $0) }) {
                    Text(n)
                        .font(.system(size: 11))
                        .foregroundStyle(VS.descFg)
                        .lineLimit(1)
                        .padding(.leading, 6)
                }
                Spacer(minLength: 4)
                if url != nil {
                    ActionButton(icon: .refresh, help: "Choose Another PDF…", action: onPick)
                    ActionButton(icon: .trash, help: "Remove PDF") { confirmRemove = true }
                }
                ActionButton(icon: .close, help: "Hide Secondary Side Bar", action: onClose)
            }
            .padding(.leading, 20).padding(.trailing, 8)
            .frame(height: VS.titleBarHeight)
            
            if let url = url, let key = fileKey {
                PDFKitView(url: url, startPage: store.page(for: key)) { store.setPage($0, for: key) }
                    .id(url)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(fileKey == nil ? "Open a file to attach a PDF to it."
                         : "Attach a PDF to \(fileName), for example the exercises to solve. It opens here every time you open the file.")
                        .font(.system(size: 13))
                        .foregroundStyle(VS.fg)
                        .fixedSize(horizontal: false, vertical: true)
                    if fileKey != nil {
                        VSButton(title: "Choose PDF…", wide: true, action: onPick)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20).padding(.top, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(VS.sideBar)
        .confirmationDialog("Remove this PDF from \(fileName)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove PDF", role: .destructive) {
                if let k = fileKey { store.remove(key: k) }
            }
        }
    }
}
