import SwiftUI

// MARK: - Notifications (the bell of the status bar), like VS Code
// Every message of the app (ws.notice, Git, SSH, extensions…) appears as a toast in the bottom right
// corner and stays in the Notifications center (the bell), until "Clear All". Do Not Disturb keeps
// them in the center without the toasts.

struct AppNotification: Identifiable, Equatable {
    enum Kind { case info, warning, error }
    let id = UUID()
    let message: String
    let kind: Kind
    let date = Date()
    var undo: UndoDelete? = nil          // something deleted: the button brings it back
    var seconds: Double = 0              // how long the toast stays, for the bar of the Undo (0: until it is closed)

    static func == (a: AppNotification, b: AppNotification) -> Bool { a.id == b.id }

    var icon: CI {
        switch kind {
        case .info: return .info
        case .warning: return .warning
        case .error: return .error
        }
    }

    // notificationsInfoIcon / WarningIcon / ErrorIcon of VS Code
    var color: Color {
        switch kind {
        case .info: return Color(hex: 0x3794FF)
        case .warning: return Color(hex: 0xCCA700)
        case .error: return Color(hex: 0xF14C4C)
        }
    }

    static func kind(of m: String) -> Kind {
        let l = m.lowercased()
        if l.hasPrefix("warning") || l.contains("changed!") { return .warning }
        let bad = ["can't", "couldn't", "could not", "cannot", "error", "failed", "denied", "not valid", "lost", "refused"]
        return bad.contains { l.contains($0) } ? .error : .info
    }
}

// The Undo of a file or folder that was deleted
struct UndoDelete {
    let stored: String                   // where it is in the Trash of Idle
    let name: String
    let run: () -> Void
}

final class AppNotifications: ObservableObject {
    static let shared = AppNotifications()

    @Published private(set) var items: [AppNotification] = []
    @Published private(set) var toasts: [AppNotification] = []
    @Published var centerOpen = false {
        didSet { if centerOpen { unread = false; toasts = [] } }
    }
    @Published private(set) var unread = false
    @Published var doNotDisturb: Bool {
        didSet { UserDefaults.standard.set(doNotDisturb, forKey: "notifications.dnd") }
    }

    private init() {
        doNotDisturb = UserDefaults.standard.bool(forKey: "notifications.dnd")
    }

    // seconds: how long the toast stays (0: until it is closed)
    func post(_ message: String, undo: UndoDelete? = nil, seconds: Double? = nil) {
        // "Deleted error.py" isn't an error
        let n = AppNotification(message: message, kind: undo == nil ? AppNotification.kind(of: message) : .info, undo: undo,
                                seconds: seconds ?? 0)
        items.insert(n, at: 0)
        if items.count > 100 { items.removeLast(items.count - 100) }
        if centerOpen { return }
        unread = true
        // Do Not Disturb: only the errors still pop up (like VS Code)
        // and the Undo of a deletion, which has its own switch in Settings
        guard !doNotDisturb || n.kind == .error || undo != nil else { return }
        toasts.append(n)
        if toasts.count > 3 { toasts.removeFirst(toasts.count - 3) }
        if let s = seconds, s <= 0 { return }
        let id = n.id
        DispatchQueue.main.asyncAfter(deadline: .now() + (seconds ?? (n.kind == .error ? 12 : 7))) { [weak self] in
            self?.toasts.removeAll { $0.id == id }
        }
    }

    // the file came back, or the Trash was emptied (nil: all of them)
    func clearUndo(_ stored: String? = nil) {
        func gone(_ n: AppNotification) -> Bool { n.undo != nil && (stored == nil || n.undo?.stored == stored) }
        items.removeAll(where: gone)
        toasts.removeAll(where: gone)
    }

    func hideToast(_ id: UUID) { toasts.removeAll { $0.id == id } }

    func clear(_ id: UUID) {
        items.removeAll { $0.id == id }
        toasts.removeAll { $0.id == id }
    }

    func clearAll() {
        items = []
        toasts = []
        unread = false
    }
}

// The toasts and the center, in the bottom right corner over the status bar
struct NotificationsLayer: View {
    @ObservedObject var store: AppNotifications
    @ObservedObject private var settings = SettingsStore.shared       // the status bar can be hidden

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Spacer(minLength: 0)
            if store.centerOpen {
                NotificationCenterCard(store: store)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                ForEach(store.toasts) { n in
                    NotificationRow(n: n, toast: true) { store.hideToast(n.id) }
                        .frame(maxWidth: 450)
                        .background(VS.widget)
                        .overlay(alignment: .bottom) {
                            if n.undo != nil && n.seconds > 0 { UndoTimeBar(start: n.date, seconds: n.seconds) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
                        .onTapGesture { store.centerOpen = true }
                        .agentControl("notification.toast:" + String(n.message.prefix(40)),
                                      "Notification: \(n.message) (opens the notification center)") { store.centerOpen = true }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, (settings.showStatusBar ? VS.statusBarHeight : 0) + 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: store.toasts)
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: store.centerOpen)
    }
}

// The time left to undo a deletion: a thin line in the accent color that gets shorter (25 Dec, asked by Tommaso)
struct UndoTimeBar: View {
    let start: Date
    let seconds: Double
    @State private var left: CGFloat = 1

    var body: some View {
        Rectangle()
            .fill(VS.accent)
            .frame(height: 3)
            .scaleEffect(x: left, y: 1, anchor: .leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                let rest = max(0, seconds - Date().timeIntervalSince(start))
                left = CGFloat(rest / seconds)
                // after the toast has come in, whose spring would run this one too
                DispatchQueue.main.async { withAnimation(.linear(duration: rest)) { left = 0 } }
            }
    }
}

struct NotificationCenterCard: View {
    @ObservedObject var store: AppNotifications

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text(store.items.isEmpty ? "NO NEW NOTIFICATIONS" : "NOTIFICATIONS")
                    .font(.system(size: 11)).foregroundStyle(VS.fg)
                Spacer(minLength: 4)
                ActionButton(icon: .clearAll, help: "Clear All Notifications", enabled: !store.items.isEmpty) {
                    store.clearAll()
                }
                ActionButton(icon: store.doNotDisturb ? .bellSlash : .bell,
                             help: store.doNotDisturb ? "Turn Off Do Not Disturb" : "Toggle Do Not Disturb Mode",
                             active: store.doNotDisturb) {
                    store.doNotDisturb.toggle()
                }
                ActionButton(icon: .chevronDown, help: "Hide Notifications") { store.centerOpen = false }
            }
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(height: 35)
            if !store.items.isEmpty {
                VS.border.frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.items) { n in
                            NotificationRow(n: n, toast: false) { store.clear(n.id) }
                            VS.border.opacity(0.6).frame(height: 1)
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 450)
        .fixedSize(horizontal: false, vertical: true)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
        .background {
            Button("") { store.centerOpen = false }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }
}

struct NotificationRow: View {
    let n: AppNotification
    let toast: Bool
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Codicon(n.icon, size: 16, color: n.color)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(n.message)
                    .font(.system(size: 13))
                    .foregroundStyle(VS.fg)
                    .lineLimit(toast ? 5 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .copyMenu { n.message }
                Text(RelativeTime.short(n.date) == "now" ? "Just now" : RelativeTime.short(n.date) + " ago")
                    .font(.system(size: 11)).foregroundStyle(VS.descFg)
            }
            Spacer(minLength: 4)
            if let u = n.undo {
                SettingsButton(title: "Undo", id: "notification.undo:" + u.name, label: "Undo: bring back " + u.name) { u.run() }
            }
            ActionButton(icon: .close, help: toast ? "Hide" : "Clear Notification", action: onClose)
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
