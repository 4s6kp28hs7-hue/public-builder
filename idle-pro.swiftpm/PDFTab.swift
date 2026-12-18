import SwiftUI
import PDFKit

// MARK: - PDFs in their own tab (like the other files)
//
// A PDF of the folder opens from the Explorer in a tab of the editor group, like an image or any other file
// (before, it was shown only in a side bar tied to the open code file). To read it next to the code,
// the user splits the editor (⌘\) and drags the line between the groups.
// The page each PDF was left on is remembered (per folder and file). PDFTabs keeps the PDFViews on screen,
// so the AI can turn the pages (the pdf tool) and the toolbar can show "Page 3 of 12".

final class PDFTabs: ObservableObject {
    static let shared = PDFTabs()

    @Published private(set) var tick = 0
    private var pages: [String: Int] = [:]              // file key → page (from 0)
    private let views = NSMapTable<NSString, PDFView>.strongToWeakObjects()
    private let pagesKey = "pdfTab.pages.v1"

    private init() {
        pages = UserDefaults.standard.dictionary(forKey: pagesKey) as? [String: Int] ?? [:]
    }

    func page(_ key: String) -> Int { pages[key] ?? 0 }

    func setPage(_ p: Int, _ key: String) {
        guard pages[key] != p else { return }
        pages[key] = p
        // a few hundred PDFs at most are remembered
        if pages.count > 300, let first = pages.keys.first { pages[first] = nil }
        UserDefaults.standard.set(pages, forKey: pagesKey)
        tick += 1
    }

    func register(_ v: PDFView, _ key: String) {
        views.setObject(v, forKey: key as NSString)
        // called while SwiftUI builds the view: the toolbar is told a moment later
        DispatchQueue.main.async { self.tick += 1 }
    }

    func view(_ key: String) -> PDFView? { views.object(forKey: key as NSString) }

    // "3 of 12", if the PDF is on screen
    func position(_ key: String) -> (page: Int, count: Int)? {
        guard let v = view(key), let doc = v.document, doc.pageCount > 0 else { return nil }
        let i = v.currentPage.map { doc.index(for: $0) } ?? page(key)
        return (i + 1, doc.pageCount)
    }

    // goes to a page (from 1) of a PDF on screen; otherwise it's where the PDF opens next time
    @discardableResult
    func go(_ key: String, page n: Int) -> Bool {
        if let v = view(key), let doc = v.document, doc.pageCount > 0, let p = doc.page(at: min(max(0, n - 1), doc.pageCount - 1)) {
            v.go(to: p)
            setPage(doc.index(for: p), key)
            return true
        }
        setPage(max(0, n - 1), key)
        return false
    }

    func step(_ key: String, _ delta: Int) {
        guard let pos = position(key) else { return }
        go(key, page: pos.page + delta)
    }

    func forget(_ key: String) {
        pages[key] = nil
        UserDefaults.standard.set(pages, forKey: pagesKey)
    }

    func move(from old: String, to new: String) {
        guard let p = pages[old] else { return }
        pages[new] = p
        pages[old] = nil
        UserDefaults.standard.set(pages, forKey: pagesKey)
    }
}

// The PDF of a tab: loaded in the background (a file still in iCloud doesn't freeze the app)
struct PDFPreview: View {
    let url: URL
    let key: String
    @State private var doc: PDFDocument?
    @State private var failed = false

    var body: some View {
        Group {
            if let d = doc {
                PDFKitView(document: d, key: key)
            } else if failed {
                PreviewMessage(text: "This PDF can't be opened (it may be damaged or protected by a password).")
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            doc = nil
            failed = false
            let u = await PreviewFiles.readable(url)
            let d = await Task.detached(priority: .userInitiated) { () -> PDFDocument? in
                u.flatMap { PDFDocument(url: $0) }
            }.value
            if let d = d { doc = d } else { failed = true }
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let key: String

    func makeCoordinator() -> Coordinator { Coordinator(key) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.backgroundColor = UIColor(VS.editor)
        v.document = document
        let start = PDFTabs.shared.page(key)
        if start > 0, let p = document.page(at: min(start, document.pageCount - 1)) {
            DispatchQueue.main.async { v.go(to: p) }
        }
        NotificationCenter.default.addObserver(context.coordinator,
                                               selector: #selector(Coordinator.changed(_:)),
                                               name: .PDFViewPageChanged, object: v)
        PDFTabs.shared.register(v, key)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        v.backgroundColor = UIColor(VS.editor)
        if v.document !== document { v.document = document }
    }

    final class Coordinator: NSObject {
        let key: String
        init(_ k: String) { key = k }
        @objc func changed(_ n: Notification) {
            guard let v = n.object as? PDFView, let doc = v.document, let p = v.currentPage else { return }
            PDFTabs.shared.setPage(doc.index(for: p), key)
        }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

// "Page 3 of 12" and the arrows, in the bar above the PDF
struct PDFPageControls: View {
    let key: String
    @ObservedObject private var tabs = PDFTabs.shared

    var body: some View {
        let pos = tabs.position(key)
        HStack(spacing: 2) {
            ActionButton(icon: .chevronUp, help: "Previous Page", enabled: (pos?.page ?? 1) > 1, agentID: "viewer.pdf.previous") {
                tabs.step(key, -1)
            }
            ActionButton(icon: .chevronDown, help: "Next Page", enabled: pos.map { $0.page < $0.count } ?? false,
                         agentID: "viewer.pdf.next") {
                tabs.step(key, 1)
            }
            if let p = pos {
                Text("Page \(p.page) of \(p.count)")
                    .font(.system(size: 12))
                    .foregroundStyle(VS.descFg)
                    .monospacedDigit()
                    .padding(.horizontal, 4)
                    .agentControl("viewer.pdf.page", "Page \(p.page) of \(p.count)", role: "text", enabled: false, action: nil)
            }
        }
    }
}
