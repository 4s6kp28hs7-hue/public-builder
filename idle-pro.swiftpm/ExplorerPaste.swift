import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Copy and Paste of files in the Explorer (like VS Code)
// Copy (long press on a file) puts the file on the clipboard of iPadOS, so it can be pasted here, in Files or
// in another app. Paste (long press on a folder, or on the empty part of the Explorer) brings in what the
// clipboard has: files copied in Files or in Idle Pro, an image copied from Photos or Safari, or text
// (it becomes "Pasted Text.txt"). A name already there gets " copy", " copy 2"… like in VS Code.

extension Workspace {
    // something on the clipboard that Paste can bring in (only counted: reading it would make iPadOS ask
    // "Allow Paste?" every time a menu opens; it asks once, when Paste is chosen)
    static var clipboardHasItems: Bool { UIPasteboard.general.numberOfItems > 0 }

    // Copy: the file on the clipboard of iPadOS
    func copyToClipboard(_ path: String) {
        let u = absoluteURL(path)
        guard let provider = NSItemProvider(contentsOf: u) else { return }
        provider.suggestedName = Workspace.displayName(path)
        UIPasteboard.general.setItemProviders([provider], localOnly: false, expirationDate: nil)
        Clips.shared.ignoreLast()          // a file, not a text
    }

    // Paste into a folder of the workspace ("" = the top). done: the paths created (on the main thread)
    func pasteFromClipboard(into folder: String, _ done: @escaping ([String]) -> Void) {
        let providers = UIPasteboard.general.itemProviders
        guard !providers.isEmpty else { done([]); return }
        let dir = folder.isEmpty ? rootURL : absoluteURL(folder)
        let group = DispatchGroup()
        let lock = NSLock()
        var made: [String] = []
        func add(_ name: String) {
            lock.lock()
            made.append(folder.isEmpty ? name : folder + "/" + name)
            lock.unlock()
        }
        for (i, p) in providers.enumerated() {
            group.enter()
            Workspace.pasteOne(p, index: i, into: dir) { name in
                if let n = name { add(n) }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.refresh()
            done(made.sorted())
        }
    }

    // One item of the clipboard: a file, a file representation (image, PDF…), or text
    private static func pasteOne(_ p: NSItemProvider, index: Int, into dir: URL, _ done: @escaping (String?) -> Void) {
        let types = p.registeredTypeIdentifiers
        // a file copied in Files or in Idle Pro
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let u = url else { done(nil); return }
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                done(copyIn(u, name: u.lastPathComponent, into: dir))
            }
            return
        }
        // the best kind of data the item has, other than plain text (an image, a PDF, a zip…)
        let dataType = types.first { t in
            guard let ut = UTType(t) else { return false }
            return ut.conforms(to: .data) && !ut.conforms(to: .text) && !ut.conforms(to: .url)
        }
        if let t = dataType {
            _ = p.loadFileRepresentation(forTypeIdentifier: t) { url, _ in
                guard let u = url else { done(nil); return }
                let ext = UTType(t)?.preferredFilenameExtension ?? u.pathExtension
                var base = p.suggestedName ?? (UTType(t)?.conforms(to: .image) == true ? "Pasted Image" : "Pasted File")
                if !ext.isEmpty, (base as NSString).pathExtension.isEmpty { base += "." + ext }
                done(copyIn(u, name: base, into: dir))
            }
            return
        }
        // text: a new file with it
        if p.canLoadObject(ofClass: String.self) {
            _ = p.loadObject(ofClass: String.self) { s, _ in
                guard let text = s, !text.isEmpty else { done(nil); return }
                let name = uniqueName(index == 0 ? "Pasted Text.txt" : "Pasted Text \(index + 1).txt", in: dir)
                let target = dir.appendingPathComponent(name)
                Workspace.coordWrite(text, to: target)
                done(FileManager.default.fileExists(atPath: target.path) ? name : nil)
            }
            return
        }
        done(nil)
    }

    // "Open in Idle Pro" from the Share sheet or from Files: the file is copied to the top of the open folder
    // (with a new name if one is already there) and its path is returned. The copy that iPadOS puts in
    // Documents/Inbox is removed afterwards.
    func importShared(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // a file of this folder opened from Files: nothing to copy
        let rootPath = rootURL.standardizedFileURL.path
        let p = url.standardizedFileURL.path
        if p.hasPrefix(rootPath + "/") { return String(p.dropFirst(rootPath.count + 1)) }
        guard let name = Workspace.copyIn(url, name: url.lastPathComponent, into: rootURL) else { return nil }
        if p.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        refresh()
        return name
    }

    // copies a file (or a folder) into dir with a name not used yet; returns the name
    private static func copyIn(_ src: URL, name: String, into dir: URL) -> String? {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let n = uniqueName(name, in: dir)
        let target = dir.appendingPathComponent(n)
        var ok = false
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: src, options: [], writingItemAt: target, options: .forReplacing,
                                       error: &err) { r, w in
            ok = (try? fm.copyItem(at: r, to: w)) != nil
        }
        return ok ? n : nil
    }

    // "name.ext" → "name copy.ext", "name copy 2.ext"… if it's already there
    static func uniqueName(_ name: String, in dir: URL) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.appendingPathComponent(name).path) { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var i = 1
        while true {
            let candidate = (i == 1 ? "\(stem) copy" : "\(stem) copy \(i)") + (ext.isEmpty ? "" : "." + ext)
            if !fm.fileExists(atPath: dir.appendingPathComponent(candidate).path) { return candidate }
            i += 1
        }
    }
}
