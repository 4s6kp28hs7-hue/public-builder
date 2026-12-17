import Foundation
import Combine

// MARK: - Settings/ in the app's folder of Files: settings.json and keybindings.json, both ways.
// The app writes them when a setting changes; if you edit one in Files (or another app), the app
// reads it back when it opens or comes back to the front.

enum SettingsFiles {
    private static var subs: [AnyCancellable] = []
    private static var writing = false

    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Settings", isDirectory: true)
    }

    private static var settingsURL: URL { folder.appendingPathComponent("settings.json") }
    private static var keysURL: URL { folder.appendingPathComponent("keybindings.json") }

    // at launch: read what changed in Files, then keep the files up to date
    static func start() {
        sync()
        guard subs.isEmpty else { return }
        subs.append(SettingsStore.shared.objectWillChange
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { _ in write() })
        subs.append(Keybindings.shared.objectWillChange
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { _ in write() })
    }

    // back to the app: maybe the files were edited meanwhile
    static func sync() {
        Perf.measure("Settings files", over: 20) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            readIfChanged(settingsURL, key: "files.settings.date") { text in _ = SettingsJSON.apply(text) }
            readIfChanged(keysURL, key: "files.keys.date") { text in _ = Keybindings.shared.apply(json: text) }
            write()
        }
    }

    private static func modified(_ u: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
    }

    private static func readIfChanged(_ u: URL, key: String, _ apply: (String) -> Void) {
        guard let date = modified(u) else { return }
        let last = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        // written by someone else after our last write
        if date.timeIntervalSince(last) > 1, let text = try? String(contentsOf: u, encoding: .utf8) {
            apply(text)
        }
    }

    static func write() {
        guard !writing else { return }
        writing = true
        defer { writing = false }
        save(SettingsJSON.export(), to: settingsURL, key: "files.settings.date")
        save(Keybindings.shared.json(), to: keysURL, key: "files.keys.date")
    }

    private static func save(_ text: String, to u: URL, key: String) {
        if let old = try? String(contentsOf: u, encoding: .utf8), old == text { return }
        try? text.write(to: u, atomically: true, encoding: .utf8)
        UserDefaults.standard.set(modified(u) ?? Date(), forKey: key)
    }
}
