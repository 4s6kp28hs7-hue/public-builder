import SwiftUI
import UIKit
import Combine
import PhotosUI
import Charts

// MARK: - Profiles (like the Profiles of VS Code): each one has a name, a photo, its own settings
// and its own statistics. Switching profile switches the settings.

struct SettingsSnapshot: Codable, Equatable {
    var accent: UInt32
    var theme: String
    var syntax: String
    var fontSize: Double
    var autocomplete: Bool
    var cheat: Bool
    var pdf: Bool
    var hideTerminal: Bool
    var viz: Bool
    var python: String
    var fileIcons: FileIconPrefs?       // nil: saved before the icons could be chosen

    static func current() -> SettingsSnapshot {
        let s = SettingsStore.shared
        return SettingsSnapshot(accent: s.accentHex, theme: s.backgroundID, syntax: s.syntaxThemeID,
                                fontSize: s.editorFontSize, autocomplete: s.autocompleteEnabled,
                                cheat: s.cheatEnabled, pdf: s.pdfEnabled, hideTerminal: s.hideTerminalWhileTyping,
                                viz: s.vizEnabled, python: s.pythonVersion, fileIcons: s.fileIcons)
    }

    func apply() {
        let s = SettingsStore.shared
        if s.accentHex != accent { s.accentHex = accent }
        if s.backgroundID != theme { s.backgroundID = theme }      // also picks the theme's syntax colors…
        if s.syntaxThemeID != syntax { s.syntaxThemeID = syntax }  // …then the profile's own choice
        if s.editorFontSize != fontSize { s.editorFontSize = fontSize }
        if s.autocompleteEnabled != autocomplete { s.autocompleteEnabled = autocomplete }
        if s.cheatEnabled != cheat { s.cheatEnabled = cheat }
        if s.pdfEnabled != pdf { s.pdfEnabled = pdf }
        if s.hideTerminalWhileTyping != hideTerminal { s.hideTerminalWhileTyping = hideTerminal }
        if s.vizEnabled != viz { s.vizEnabled = viz }
        if s.pythonVersion != python { s.pythonVersion = python }
        if let i = fileIcons, s.fileIcons != i { s.fileIcons = i }
    }
}

struct Profile: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var settings: SettingsSnapshot
    var created: Date

    var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Default" : name }

    var initials: String {
        let words = name.split(separator: " ").prefix(2)
        let s = words.compactMap { $0.first.map(String.init) }.joined()
        return s.uppercased()
    }
}

// What is written to the sync file in iCloud Drive
struct SyncFile: Codable {
    var updated: Date
    var activeID: UUID?
    var profiles: [Profile]
    var photos: [String: Data]          // profile id → JPEG
}

final class AccountStore: ObservableObject {
    static let shared = AccountStore()

    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var activeID: UUID
    @Published private(set) var photos: [UUID: UIImage] = [:]
    // Settings Sync (a file in a folder of iCloud Drive chosen by you)
    @Published private(set) var syncFolderName: String?
    @Published private(set) var lastSync: Date?
    @Published var syncMessage: String?
    @Published var autoSync: Bool { didSet { UserDefaults.standard.set(autoSync, forKey: "acct.autoSync") } }
    @Published private(set) var syncing = false

    private var updated: Date
    private var settingsSub: AnyCancellable?
    private var syncWork: DispatchWorkItem?
    private var applying = false
    private let photoDir: URL
    private static let fileName = "Idle Settings Sync.json"

    var active: Profile { profiles.first { $0.id == activeID } ?? profiles[0] }
    var activePhoto: UIImage? { photos[activeID] }

    private init() {
        LaunchGuard.mark("profiles")
        let d = UserDefaults.standard
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        photoDir = base.appendingPathComponent("profiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: photoDir, withIntermediateDirectories: true)
        var list: [Profile] = []
        if let data = d.data(forKey: "acct.profiles"),
           let p = try? JSONDecoder().decode([Profile].self, from: data) {
            list = p
        }
        if list.isEmpty {
            list = [Profile(id: UUID(), name: "", settings: SettingsSnapshot.current(), created: Date())]
        }
        profiles = list
        let saved = d.string(forKey: "acct.active").flatMap(UUID.init(uuidString:))
        activeID = list.contains { $0.id == saved } ? (saved ?? list[0].id) : list[0].id
        updated = d.object(forKey: "acct.updated") as? Date ?? .distantPast
        autoSync = d.object(forKey: "acct.autoSync") as? Bool ?? true
        lastSync = d.object(forKey: "acct.lastSync") as? Date
        syncFolderName = d.string(forKey: "acct.syncFolderName")
        for p in list {
            if let img = UIImage(contentsOfFile: photoURL(p.id).path) { photos[p.id] = img }
        }
        // every change of the settings is kept in the active profile (and synced)
        settingsSub = SettingsStore.shared.objectWillChange
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.captureSettings() }
        LaunchGuard.mark("profiles ok")
    }

    private func photoURL(_ id: UUID) -> URL { photoDir.appendingPathComponent(id.uuidString + ".jpg") }

    private func save(touch: Bool = true) {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(profiles) { d.set(data, forKey: "acct.profiles") }
        d.set(activeID.uuidString, forKey: "acct.active")
        if touch {
            updated = Date()
            scheduleSync()
        }
        d.set(updated, forKey: "acct.updated")
    }

    private func captureSettings() {
        guard !applying, let i = profiles.firstIndex(where: { $0.id == activeID }) else { return }
        var snap = SettingsSnapshot.current()
        FocusStore.shared.unoverride(&snap)        // a Focus's theme or font size isn't the profile's
        guard profiles[i].settings != snap else { return }
        profiles[i].settings = snap
        save()
    }

    // MARK: Editing profiles

    func rename(_ name: String) {
        guard let i = profiles.firstIndex(where: { $0.id == activeID }), profiles[i].name != name else { return }
        profiles[i].name = name
        save()
    }

    func setPhoto(_ image: UIImage?) {
        if let img = image {
            let small = AccountStore.square(img, side: 256)
            photos[activeID] = small
            if let data = small.jpegData(compressionQuality: 0.82) { try? data.write(to: photoURL(activeID)) }
        } else {
            photos[activeID] = nil
            try? FileManager.default.removeItem(at: photoURL(activeID))
        }
        save()
    }

    // A new profile starts from the current settings
    func addProfile() {
        captureSettings()
        let n = profiles.count + 1
        let p = Profile(id: UUID(), name: "Profile \(n)", settings: SettingsSnapshot.current(), created: Date())
        profiles.append(p)
        switchTo(p.id)
    }

    func switchTo(_ id: UUID) {
        guard id != activeID, let p = profiles.first(where: { $0.id == id }) else { return }
        FocusStore.shared.profileWillChange()      // the Focus of this profile turns off
        captureSettings()
        activeID = id
        applying = true
        p.settings.apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.applying = false }
        CodingStats.shared.load(id)
        FocusStore.shared.profileDidChange(id)
        save()
    }

    func delete(_ id: UUID) {
        guard id != activeID, profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        photos[id] = nil
        try? FileManager.default.removeItem(at: photoURL(id))
        CodingStats.shared.remove(id)
        save()
    }

    static func square(_ img: UIImage, side: CGFloat) -> UIImage {
        let s = img.size
        let scale = max(side / max(s.width, 1), side / max(s.height, 1))
        let w = s.width * scale, h = s.height * scale
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { _ in
            img.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
    }

    // MARK: Settings Sync through a folder of iCloud Drive
    // (a file the app writes and reads: it needs no iCloud permission, so it works with SideStore too)

    func chooseSyncFolder(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let bm = try? url.bookmarkData() else {
            syncMessage = "Couldn't remember this folder. Choose it again."
            return
        }
        UserDefaults.standard.set(bm, forKey: "acct.syncBookmark")
        syncFolderName = url.lastPathComponent
        UserDefaults.standard.set(syncFolderName, forKey: "acct.syncFolderName")
        syncNow()
    }

    func stopSync() {
        UserDefaults.standard.removeObject(forKey: "acct.syncBookmark")
        UserDefaults.standard.removeObject(forKey: "acct.syncFolderName")
        syncFolderName = nil
        lastSync = nil
        syncMessage = nil
    }

    private func syncFolder() -> URL? {
        guard let bm = UserDefaults.standard.data(forKey: "acct.syncBookmark") else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bm, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: "acct.syncBookmark") }
        return url
    }

    private func scheduleSync() {
        guard autoSync, syncFolderName != nil else { return }
        syncWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.syncNow() }
        syncWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    // The newer side wins: the file in iCloud Drive, or what is on this device
    func syncNow() {
        guard let dir = syncFolder(), !syncing else { return }
        syncing = true
        syncMessage = nil
        let local = SyncFile(updated: updated, activeID: activeID, profiles: profiles,
                             photos: Dictionary(uniqueKeysWithValues: photos.compactMap { k, v in
                                 v.jpegData(compressionQuality: 0.82).map { (k.uuidString, $0) } }))
        DispatchQueue.global(qos: .utility).async {
            let ok = dir.startAccessingSecurityScopedResource()
            defer { if ok { dir.stopAccessingSecurityScopedResource() } }
            let file = dir.appendingPathComponent(AccountStore.fileName)
            let coordinator = NSFileCoordinator()
            var remote: SyncFile?
            var failure: String?
            var err: NSError?
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            coordinator.coordinate(readingItemAt: file, options: [], error: &err) { u in
                if let d = try? Data(contentsOf: u) {
                    let dec = JSONDecoder()
                    dec.dateDecodingStrategy = .iso8601
                    remote = try? dec.decode(SyncFile.self, from: d)
                }
            }
            let useRemote = (remote?.updated ?? .distantPast) > local.updated
            if !useRemote {
                coordinator.coordinate(writingItemAt: file, options: .forReplacing, error: &err) { u in
                    let enc = JSONEncoder()
                    enc.dateEncodingStrategy = .iso8601
                    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                    do { try enc.encode(local).write(to: u, options: .atomic) } catch {
                        failure = "Couldn't write to \(dir.lastPathComponent): \(error.localizedDescription)"
                    }
                }
            }
            DispatchQueue.main.async {
                self.syncing = false
                if let f = failure { self.syncMessage = f; return }
                if useRemote, let r = remote { self.applyRemote(r) }
                self.lastSync = Date()
                UserDefaults.standard.set(self.lastSync, forKey: "acct.lastSync")
                self.syncMessage = useRemote ? "Settings received from iCloud Drive." : "Settings saved to iCloud Drive."
            }
        }
    }

    private func applyRemote(_ r: SyncFile) {
        guard !r.profiles.isEmpty else { return }
        profiles = r.profiles
        photos = [:]
        for p in r.profiles {
            if let d = r.photos[p.id.uuidString], let img = UIImage(data: d) {
                photos[p.id] = img
                try? d.write(to: photoURL(p.id))
            } else {
                try? FileManager.default.removeItem(at: photoURL(p.id))
            }
        }
        let keep = r.activeID.flatMap { id in r.profiles.contains { $0.id == id } ? id : nil } ?? r.profiles[0].id
        activeID = keep
        applying = true
        active.settings.apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.applying = false }
        CodingStats.shared.load(activeID, force: true)
        updated = r.updated
        save(touch: false)
    }
}

// MARK: - Statistics of the profile (kept on this device)

struct DayStats: Codable {
    var seconds: Double = 0
    var runs = 0
    var debugs = 0
    var visualizations = 0
    var errors: [String: Int] = [:]
}

final class CodingStats: ObservableObject {
    static let shared = CodingStats()
    @Published private(set) var days: [String: DayStats] = [:]
    private var profileID: UUID?
    private var lastActivity: Date?
    private var saveWork: DispatchWorkItem?

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private init() {}

    private func key(_ id: UUID) -> String { "stats." + id.uuidString }

    // force: read again what's saved (after a sync brought data from another device)
    func load(_ id: UUID, force: Bool = false) {
        guard force || profileID != id else { return }               // already loaded: memory is up to date
        if profileID != nil && profileID != id {
            flushActivity()                                           // the time typed so far goes to the old profile
            saveNow()
        }
        profileID = id
        lastActivity = nil
        if let d = UserDefaults.standard.data(forKey: key(id)),
           let s = try? JSONDecoder().decode([String: DayStats].self, from: d) {
            days = s
        } else {
            days = [:]
        }
    }

    func remove(_ id: UUID) { UserDefaults.standard.removeObject(forKey: key(id)) }

    private func change(_ f: (inout DayStats) -> Void) {
        if profileID == nil { load(AccountStore.shared.activeID) }
        let today = CodingStats.dayFormat.string(from: Date())
        var d = days[today] ?? DayStats()
        f(&d)
        days[today] = d
        saveSoon()
    }

    // Writes right away what saveSoon would write (before another profile is loaded)
    private func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        guard let id = profileID, let data = try? JSONEncoder().encode(days) else { return }
        UserDefaults.standard.set(data, forKey: key(id))
    }

    private func saveSoon() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, let id = self.profileID,
                  let data = try? JSONEncoder().encode(self.days) else { return }
            UserDefaults.standard.set(data, forKey: self.key(id))
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    func addRun() { change { $0.runs += 1 } }
    func addDebug() { change { $0.debugs += 1 } }
    func addVisualization() { change { $0.visualizations += 1 } }

    // "TypeError: string indices…" → TypeError
    func addError(_ message: String) {
        let head = message.split(separator: ":").first.map(String.init) ?? "Error"
        let type = head.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." } && !head.isEmpty ? head : "Error"
        change { $0.errors[type, default: 0] += 1 }
    }

    // Coding time: the time between two edits counts if they are less than 2 minutes apart
    // Called at every key press: the time is added up here and written to the statistics
    // every 15 seconds (or when they are read), so typing doesn't redraw or save anything
    private var pendingSeconds: Double = 0
    private var lastFlush = Date()
    
    func noteActivity() {
        let now = Date()
        if let last = lastActivity {
            let gap = now.timeIntervalSince(last)
            if gap > 0, gap < 120 { pendingSeconds += gap }
        }
        lastActivity = now
        if now.timeIntervalSince(lastFlush) > 15 { flushActivity() }
    }
    
    func flushActivity() {
        lastFlush = Date()
        guard pendingSeconds > 0 else { return }
        let s = pendingSeconds
        pendingSeconds = 0
        change { $0.seconds += s }
    }

    struct Day: Identifiable {
        let id: String
        let label: String
        let stats: DayStats
    }

    // The last 7 days, oldest first
    func week() -> [Day] {
        let cal = Calendar.current
        let label = DateFormatter()
        label.dateFormat = "EEE"
        return (0..<7).reversed().compactMap { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: Date()) else { return nil }
            let k = CodingStats.dayFormat.string(from: d)
            return Day(id: k, label: label.string(from: d), stats: days[k] ?? DayStats())
        }
    }
}

// MARK: - Avatar

struct ProfileAvatar: View {
    let profile: Profile
    let photo: UIImage?
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let p = photo {
                Image(uiImage: p).resizable().scaledToFill()
            } else if !profile.initials.isEmpty {
                Text(profile.initials)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(VS.accent)
            } else {
                Codicon(.account, size: size * 0.8, color: VS.fg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.08))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

// The account icon of the activity bar: the photo of the profile when there is one
struct AccountActivityIcon: View {
    let lit: Bool
    let action: () -> Void
    @ObservedObject private var store = AccountStore.shared
    @State private var hover = false

    var body: some View {
        Group {
            if store.activePhoto != nil || !store.active.initials.isEmpty {
                ProfileAvatar(profile: store.active, photo: store.activePhoto, size: 24)
                    .opacity(lit || hover ? 1 : 0.8)
            } else {
                Codicon(.account, size: 24, color: (lit || hover) ? VS.activityFg : VS.activityInactive)
            }
        }
        .frame(width: VS.activityBarWidth, height: VS.activityBarWidth)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: action)
        .help("Accounts: \(store.active.displayName)")
        .accessibilityLabel("Account")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Account window

struct AccountOverlay: View {
    let onClose: () -> Void
    @ObservedObject private var store = AccountStore.shared
    @ObservedObject private var stats = CodingStats.shared
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var photoItem: PhotosPickerItem?
    @State private var pickFolder = false
    @State private var confirmDelete: Profile?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                VStack(spacing: 0) {
                    header
                    Rectangle().fill(VS.border).frame(height: 1)
                    ScrollView {
                        VStack(spacing: 16) {
                            profileCard
                            profilesCard
                            syncCard
                            statsCard
                        }
                        .padding(16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                .frame(width: max(300, min(geo.size.width - 40, 680)),
                       height: max(300, min(geo.size.height - 60, 900)))
                .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.5), radius: 20, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            name = store.active.name
            CodingStats.shared.flushActivity()
            CodingStats.shared.load(store.activeID)
        }
        .onChange(of: store.activeID) { _, _ in name = store.active.name }
        .onChange(of: photoItem) { _, item in loadPhoto(item) }
        .sheet(isPresented: $pickFolder) {
            FolderPicker { url in store.chooseSyncFolder(url) }.ignoresSafeArea()
        }
        .confirmationDialog("Delete the profile \"\(confirmDelete?.displayName ?? "")\"?",
                            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let p = confirmDelete { store.delete(p.id) }
                confirmDelete = nil
            }
        } message: { Text("Its settings, photo and statistics are removed from this iPad.") }
    }

    private var header: some View {
        HStack {
            Text("Accounts").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.white)
            Spacer()
            ActionButton(icon: .close, help: "Close (Esc)", size: 28, action: onClose)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
    }

    private func card<Content: View>(_ title: String, _ icon: CI, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Codicon(icon, size: 16, color: VS.accent)
                Text(title).font(.headline).foregroundStyle(VS.fg)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.border, lineWidth: 1))
    }

    // MARK: Profile: photo and name

    private var profileCard: some View {
        card("Profile", .account) {
            HStack(alignment: .center, spacing: 16) {
                ProfileAvatar(profile: store.active, photo: store.activePhoto, size: 84)
                VStack(alignment: .leading, spacing: 8) {
                    TextField("", text: $name, prompt: Text("Your name").foregroundStyle(Color(hex: 0x989898)))
                        .agentField("accounts.name", "Your name (profile)", text: $name, submit: { store.rename(name) }, focus: { nameFocused = true })
                        .font(.system(size: 14))
                        .foregroundStyle(VS.fg)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                        .focused($nameFocused)
                        .onSubmit { store.rename(name) }
                        .onChange(of: name) { _, n in if !n.trimmingCharacters(in: .whitespaces).isEmpty { store.rename(n) } }
                    HStack(spacing: 8) {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Text(store.activePhoto == nil ? "Choose Photo…" : "Change Photo…")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 14)
                                .frame(height: 26)
                                .background(VS.accent, in: RoundedRectangle(cornerRadius: 2))
                        }
                        .buttonStyle(.plain)
                        if store.activePhoto != nil {
                            VSButton(title: "Remove", secondary: true) { store.setPhoto(nil) }
                        }
                    }
                }
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item = item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                await MainActor.run {
                    store.setPhoto(img)
                    photoItem = nil
                }
            }
        }
    }

    // MARK: Profiles

    private var profilesCard: some View {
        card("Profiles", .account) {
            Text("Each profile has its own settings, theme, Python version, photo and statistics. Switch profile to switch all of them.")
                .font(.system(size: 13)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(store.profiles) { p in profileRow(p) }
            }
            .overlay(Rectangle().stroke(VS.border, lineWidth: 1))
            VSButton(title: "New Profile", secondary: true) {
                store.addProfile()
                // like VS Code: the new profile asks for its name right away
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    name = ""
                    nameFocused = true
                }
            }
        }
    }

    private func profileRow(_ p: Profile) -> some View {
        let isActive = p.id == store.activeID
        return HStack(spacing: 10) {
            ProfileAvatar(profile: p, photo: store.photos[p.id], size: 26)
            Text(p.displayName).font(.system(size: 13)).foregroundStyle(VS.fg)
            if isActive {
                Text("Active")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(VS.accent, in: Capsule())
            }
            Spacer(minLength: 0)
            if !isActive {
                ActionButton(icon: .trash, help: "Delete Profile") { confirmDelete = p }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .contentShape(Rectangle())
        .listRow(selected: isActive)
        .onTapGesture { store.switchTo(p.id) }
        .agentControl("accounts.profile:" + p.displayName, "Profile " + p.displayName + (isActive ? " (active)" : ": tap to switch to it"),
                      role: "item", selected: isActive) { store.switchTo(p.id) }
    }

    // MARK: Settings Sync

    private var syncCard: some View {
        card("Settings Sync", .sync) {
            Text("Keeps profiles, photos and settings the same on all your devices with Idle: they are saved in a file inside a folder of iCloud Drive that you choose (pick the same folder on every device).")
                .font(.system(size: 13)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
            if let f = store.syncFolderName {
                HStack(spacing: 6) {
                    Codicon(.cloud, size: 16, color: VS.fg)
                    Text(f).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                    Spacer(minLength: 0)
                    if store.syncing { ProgressView().controlSize(.small) }
                }
                if let d = store.lastSync {
                    Text("Last sync: \(d.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 12)).foregroundStyle(VS.descFg)
                }
                Toggle("Sync automatically", isOn: $store.autoSync)
                    .agentToggle("accounts.autoSync", "Sync automatically", isOn: $store.autoSync)
                    .font(.system(size: 13))
                    .foregroundStyle(VS.fg)
                HStack(spacing: 8) {
                    VSButton(title: "Sync Now", enabled: !store.syncing) { store.syncNow() }
                    VSButton(title: "Change Folder…", secondary: true) { pickFolder = true }
                    VSButton(title: "Turn Off", secondary: true) { store.stopSync() }
                }
            } else {
                VSButton(title: "Choose a Folder in iCloud Drive…") { pickFolder = true }
            }
            if let m = store.syncMessage {
                Text(m).font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
        }
    }

    // MARK: Statistics

    private var statsCard: some View {
        let week = stats.week()
        let total = week.reduce(DayStats()) { acc, d in
            var a = acc
            a.seconds += d.stats.seconds
            a.runs += d.stats.runs
            a.debugs += d.stats.debugs
            a.visualizations += d.stats.visualizations
            for (k, v) in d.stats.errors { a.errors[k, default: 0] += v }
            return a
        }
        let errorsTotal = total.errors.values.reduce(0, +)
        let top = total.errors.sorted { $0.value > $1.value }.prefix(5)
        return card("This Week", .graph) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                let _ = DispatchQueue.main.async { stats.flushActivity() }    // the minutes typed just now count too
                tile(duration(total.seconds), "coding time")
                tile("\(total.runs)", "runs")
                tile("\(total.debugs)", "debug sessions")
                tile("\(total.visualizations)", "visualizations")
                tile("\(errorsTotal)", "errors")
            }
            Text("Coding time per day (minutes)")
                .font(.system(size: 12)).foregroundStyle(VS.descFg)
            Chart(week) { d in
                BarMark(x: .value("Day", d.label), y: .value("Minutes", Int(d.stats.seconds / 60)))
                    .foregroundStyle(VS.accent)
                    .cornerRadius(2)
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 140)
            if !top.isEmpty {
                Text("Most frequent errors")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(top), id: \.key) { e in
                        HStack {
                            Codicon(.error, size: 14, color: VS.errorFg)
                            Text(e.key).font(MonoFont.font(12)).foregroundStyle(VS.fg)
                            Spacer()
                            Text("\(e.value)").font(.system(size: 12).monospacedDigit()).foregroundStyle(VS.descFg)
                        }
                    }
                }
            }
            Text("Statistics stay on this device and belong to the active profile.")
                .font(.system(size: 11)).foregroundStyle(VS.descFg)
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 20, weight: .semibold).monospacedDigit()).foregroundStyle(VS.fg)
            Text(label).font(.system(size: 11)).foregroundStyle(VS.descFg)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(VS.border, lineWidth: 1))
    }

    private func duration(_ s: Double) -> String {
        let m = Int(s / 60)
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h \(m % 60) min"
    }
}
