import SwiftUI
import WebKit

// MARK: - Settings › Storage
// How much room each part of Idle Pro takes on the iPad, and a button to free it.
// The user's files are only counted: nothing here deletes them.

enum StorageKind: String, CaseIterable, Identifiable {
    case files, python, libraries, pypi, clang, languages, models, webTools, chats, history, trash, browser, remote, temporary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: return "Your files"
        case .python: return "Python versions"
        case .libraries: return "Python libraries"
        case .pypi: return "Installed from PyPI"
        case .clang: return "C / C++ compiler"
        case .languages: return "Other languages"
        case .models: return "Local AI models"
        case .webTools: return "DevTools and previews"
        case .chats: return "Chats with the AI"
        case .history: return "Local History"
        case .trash: return "Deleted files"
        case .browser: return "Browser data"
        case .remote: return "Copies of remote folders"
        case .temporary: return "Temporary files"
        }
    }

    var detail: String {
        switch self {
        case .files: return "The folders kept in Idle Pro. Folders opened from other places aren't counted."
        case .python: return "The version in use always stays; the others can be downloaded again."
        case .libraries: return "numpy, pandas, matplotlib… Downloaded again when you want them."
        case .pypi: return "To have them again you install them again."
        case .clang: return "Downloaded again at the next Run of a .c or .cpp file."
        case .languages: return "Go, C#, Java, Ruby and the others. Downloaded again at the next Run."
        case .models: return "The models downloaded from Hugging Face (Settings › AI)."
        case .webTools: return "Parts of the DevTools and of the Markdown preview. Downloaded again when needed."
        case .chats: return "The saved chats of the AI panel."
        case .history: return "The older versions of your files (Timeline)."
        case .trash: return "Kept for File › Restore Last Deleted (the last 20)."
        case .browser: return "Cookies, caches and data of the websites."
        case .remote: return "Copies of the folders opened with SSH."
        case .temporary: return "Leftovers of exports and downloads."
        }
    }

    var icon: CI {
        switch self {
        case .files: return .files
        case .python: return .python
        case .libraries: return .symbolModule
        case .pypi: return .package
        case .clang: return .fileCode
        case .languages: return .terminal
        case .models: return .sparkle
        case .webTools: return .inspect
        case .chats: return .chatSparkle
        case .history: return .history
        case .trash: return .trash
        case .browser: return .globe
        case .remote: return .remote
        case .temporary: return .clearAll
        }
    }

    // the colors of the bar
    var color: UInt32 {
        switch self {
        case .files: return 0x3794FF
        case .python: return 0xFFD43B
        case .libraries: return 0x4EC9B0
        case .pypi: return 0x89D185
        case .clang: return 0x9B7BFF
        case .languages: return 0xE5489B
        case .models: return 0x9B6BFF
        case .webTools: return 0xC586C0
        case .chats: return 0xE07A5F
        case .history: return 0xCE9178
        case .trash: return 0xF14C4C
        case .browser: return 0x75BEFF
        case .remote: return 0xB5CEA8
        case .temporary: return 0x9D9D9D
        }
    }

    // the word on the button (nil: only counted)
    var button: String? {
        switch self {
        case .files: return nil
        case .python: return "Delete Unused"
        case .clang: return "Remove"
        case .languages: return "Remove"
        case .models: return "Remove"
        case .trash: return "Empty"
        case .browser, .history, .temporary: return "Clear"
        default: return "Delete All"
        }
    }

    // the title of the question before deleting
    var question: String {
        switch self {
        case .files: return ""
        case .python: return "Delete the unused Python versions?"
        case .libraries: return "Delete all the Python libraries?"
        case .pypi: return "Delete everything installed from PyPI?"
        case .clang: return "Remove the C / C++ compiler?"
        case .languages: return "Remove the other languages?"
        case .models: return "Remove the local AI models?"
        case .webTools: return "Delete the DevTools and previews files?"
        case .chats: return "Delete all the chats?"
        case .history: return "Clear the Local History?"
        case .trash: return "Empty the deleted files?"
        case .browser: return "Clear cookies and website data?"
        case .remote: return "Delete the copies of the remote folders?"
        case .temporary: return "Clear the temporary files?"
        }
    }

    // what it says under the title
    var warning: String {
        switch self {
        case .files: return ""
        case .python: return "The Python versions that aren't in use are deleted with their libraries. You can download them again later."
        case .libraries: return "All the downloaded libraries are deleted, except the ones needed by what you installed from PyPI. You can download them again later."
        case .pypi: return "Every library installed from PyPI is deleted. You can install them again later (internet needed)."
        case .clang: return "The compiler is deleted. It is downloaded again (about 100 MB) at the next Run of a C or C++ file."
        case .languages: return "The downloaded languages are deleted. Each one is downloaded again at its next Run."
        case .models: return "The downloaded models are deleted. You can download them again in Settings › AI."
        case .webTools: return "They are downloaded again when you open the DevTools or a Markdown preview (internet needed)."
        case .chats: return "All the saved chats are deleted. This can't be undone. The API keys stay."
        case .history: return "The older versions of all your files are deleted. The files don't change. This can't be undone."
        case .trash: return "The files you deleted can't be restored any more. This can't be undone."
        case .browser: return "You will be signed out of the websites. Favorites and history stay."
        case .remote: return "The copies on this iPad are deleted. The files on the remote computers don't change; changes that never reached them are lost."
        case .temporary: return "Only leftovers: nothing of yours is deleted."
        }
    }
}

@MainActor
final class StorageModel: ObservableObject {
    static let shared = StorageModel()

    @Published private(set) var sizes: [StorageKind: Int64] = [:]
    @Published private(set) var free: Int64 = 0                  // free space of the iPad
    @Published private(set) var loading = false
    private var again = false

    var total: Int64 { sizes.values.reduce(0, +) }
    func size(_ k: StorageKind) -> Int64 { sizes[k] ?? 0 }

    // counted in the background: the folders can hold thousands of files
    func refresh() {
        guard !loading else { again = true; return }
        loading = true
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let pyodide = PythonStore.catalog.map { support.appendingPathComponent("pyodide-\($0.id)", isDirectory: true) }
        let core = Set(PythonStore.coreFiles)
        let pip = PythonStore.shared.pipDir
        let web = WebAssets.root
        let clang = web.appendingPathComponent(ClangHost.package, isDirectory: true)
        let trash = Workspace.trashRoot
        let temporary = fm.temporaryDirectory
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [StorageKind: Int64] = [:]
            var versions: Int64 = 0
            var libraries: Int64 = 0
            for d in pyodide {
                let part = StorageModel.split(d, core: core)
                versions += part.core
                libraries += part.other
            }
            out[.files] = StorageModel.bytes(documents)
            out[.python] = versions
            out[.libraries] = libraries
            out[.pypi] = StorageModel.bytes(pip)
            let compiler = StorageModel.bytes(clang)
            out[.clang] = compiler
            let others = StorageModel.bytes(web.appendingPathComponent("languages", isDirectory: true))
            out[.languages] = others
            out[.models] = StorageModel.bytes(support.appendingPathComponent("Models", isDirectory: true))
            out[.webTools] = max(0, StorageModel.bytes(web) - compiler - others)
            out[.chats] = StorageModel.bytes(support.appendingPathComponent("Chats", isDirectory: true))
            out[.history] = StorageModel.bytes(support.appendingPathComponent("local-history", isDirectory: true))
            out[.trash] = StorageModel.bytes(trash)
            out[.browser] = StorageModel.bytes(library.appendingPathComponent("WebKit", isDirectory: true))
            out[.remote] = StorageModel.bytes(caches.appendingPathComponent("Remote", isDirectory: true))
            out[.temporary] = StorageModel.leftovers(temporary).reduce(Int64(0)) { $0 + StorageModel.bytes($1) }
            let result = out
            let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            let available: Int64 = values?.volumeAvailableCapacityForImportantUsage ?? 0
            DispatchQueue.main.async {
                self.sizes = result
                self.free = available
                self.loading = false
                if self.again { self.again = false; self.refresh() }
            }
        }
    }

    // the temporary files that can go: the ones of the last hour can still be in use (an export being shared…)
    nonisolated static func leftovers(_ folder: URL) -> [URL] {
        let old = Date().addingTimeInterval(-3600)
        let list = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return list.filter { u in
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            return d < old
        }
    }

    // a folder with everything in it, or one file
    nonisolated static func bytes(_ folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        if let v = try? folder.resourceValues(forKeys: Set(keys)), v.isRegularFile == true { return Int64(v.fileSize ?? 0) }
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        while let u = e.nextObject() as? URL {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.fileSize ?? 0)
        }
        return total
    }

    // a folder of Python: the version itself and the libraries downloaded for it
    nonisolated static func split(_ folder: URL, core: Set<String>) -> (core: Int64, other: Int64) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var a: Int64 = 0
        var b: Int64 = 0
        for f in files {
            let n = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if core.contains(f.lastPathComponent) { a += n } else { b += n }
        }
        return (a, b)
    }

    // nil = it can be freed; otherwise why not
    func blocked(_ k: StorageKind) -> String? {
        switch k {
        case .files:
            return "Only counted"
        case .python:
            let store = PythonStore.shared
            let others = PythonStore.catalog.contains { $0.id != store.active.id && store.isInstalled($0) }
            return others ? nil : "Only the version in use"
        case .libraries, .pypi:
            if !PythonStore.shared.busy.isEmpty || PythonStore.shared.pipBusy != nil { return "Downloading…" }
        case .clang:
            if ClangHost.shared.state != .idle { return "In use" }
        case .languages:
            if LangStore.shared.busy { return "Downloading…" }
        case .models:
            if LocalModels.shared.downloading { return "Downloading…" }
            if LocalModels.shared.openID != nil { return "In use" }
        case .remote:
            if RemoteSession.shared.connected != nil { return "Connected now" }
            let open = BridgeClient.shared.tools?.ws?.rootPath ?? ""
            if open.contains("/Caches/Remote/") { return "Open now" }
        default:
            break
        }
        return size(k) > 0 ? nil : "Empty"
    }

    // deleteChats comes from the window: its open chat has to start again
    func clear(_ k: StorageKind, deleteChats: () -> Void) {
        let fm = FileManager.default
        switch k {
        case .files:
            return
        case .python:
            let store = PythonStore.shared
            for v in PythonStore.catalog where v.id != store.active.id && store.isInstalled(v) { store.deleteVersion(v) }
        case .libraries:
            PythonStore.shared.deleteAllPackages()
        case .pypi:
            for e in PythonStore.shared.pip { PythonStore.shared.deletePip(e.name) }
            PythonRunner.current?.reload()
        case .clang:
            ClangHost.shared.removeDownload()
        case .languages:
            for l in Languages.all where l.download != nil { LangStore.shared.remove(l) }
        case .models:
            LocalModels.shared.removeAll()
        case .webTools:
            let compiler = String(ClangHost.package.split(separator: "/").first ?? "")
            for u in (try? fm.contentsOfDirectory(at: WebAssets.root, includingPropertiesForKeys: nil)) ?? []
            where u.lastPathComponent != compiler && u.lastPathComponent != "languages" {
                try? fm.removeItem(at: u)
            }
        case .chats:
            deleteChats()
        case .history:
            LocalHistory.shared.clearAll()
        case .trash:
            Workspace.emptyTrash()
        case .browser:
            BrowserStore.shared.clearStorage()
        case .remote:
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            try? fm.removeItem(at: caches.appendingPathComponent("Remote", isDirectory: true))
        case .temporary:
            URLCache.shared.removeAllCachedResponses()
            for u in StorageModel.leftovers(fm.temporaryDirectory) { try? fm.removeItem(at: u) }
        }
        // some of them finish a moment later (chats, websites)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.refresh() }
    }
}

// MARK: - The page

struct StorageBar: View {
    @ObservedObject private var model = StorageModel.shared

    private var used: [StorageKind] { StorageKind.allCases.filter { model.size($0) > 0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(PythonStore.fmt(model.total)).font(.system(size: 22, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                Text("used by Idle Pro").font(.system(size: 13)).foregroundStyle(VS.descFg)
                Spacer(minLength: 8)
                if model.loading {
                    ProgressView().controlSize(.small)
                } else {
                    Text(PythonStore.fmt(model.free) + " free on this iPad").font(.system(size: 12)).foregroundStyle(VS.descFg)
                }
                ActionButton(icon: .refresh, help: "Count Again", agentID: "settings.storage.refresh") { model.refresh() }
            }
            bar
        }
        .onAppear { model.refresh() }
    }

    private var bar: some View {
        GeometryReader { g in
            let all = Double(max(model.total, 1))
            let room = Double(max(0, g.size.width - CGFloat(max(0, used.count - 1)) * 2))
            HStack(spacing: 2) {
                ForEach(used) { k in
                    Color(hex: k.color).frame(width: CGFloat(room * Double(model.size(k)) / all))
                }
            }
        }
        .frame(height: 10)
        .background(VS.input)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct StorageRow: View {
    let kind: StorageKind
    let ask: (StorageKind) -> Void
    @ObservedObject private var model = StorageModel.shared

    var body: some View {
        let why = model.blocked(kind)
        return HStack(spacing: 10) {
            Codicon(kind.icon, size: 16, color: Color(hex: kind.color))
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).font(.system(size: 13)).foregroundStyle(VS.fg)
                Text(kind.detail).font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(model.sizes[kind] == nil ? "…" : PythonStore.fmt(model.size(kind)))
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(VS.fg)
            if let b = kind.button {
                SettingsButton(title: b, id: "settings.storage.\(kind.rawValue)/free",
                               label: "\(b): \(kind.title), \(PythonStore.fmt(model.size(kind)))" + (why.map { " (\($0))" } ?? ""),
                               secondary: true, enabled: why == nil) { ask(kind) }
            }
        }
        .onAppear { if model.sizes.isEmpty { model.refresh() } }          // found with the search: the bar isn't there
    }
}
