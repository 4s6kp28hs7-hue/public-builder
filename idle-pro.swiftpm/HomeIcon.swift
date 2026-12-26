import SwiftUI
import UIKit

// MARK: - The icon on the Home Screen in the accent color (asked by Tommaso on 26 Dec)
// The colored icons (icon/AppIcon<Name>.icon, made by tools/app_icons.py) are put in the app by tools/app_icon.sh.
// Indigo is the icon of the app. About and the loading screen always show the classic one.
// iPadOS tells the user every time the icon changes: only when it really changes, and a moment after the last color.

enum HomeIcon {
    private static var work: DispatchWorkItem?          // only on the main thread, like the settings

    static func follow() {
        work?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated { apply() } }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    @MainActor private static func apply() {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else { return }
        // not on screen now (a shortcut, a sync): when the app comes back
        guard app.applicationState == .active else {
            NotificationCenter.default.removeObserver(waiter)
            NotificationCenter.default.addObserver(waiter, selector: #selector(Waiter.active), name: UIApplication.didBecomeActiveNotification, object: nil)
            return
        }
        let s = SettingsStore.shared
        let name = s.homeIconFollows ? icon(for: s.accentHex) : nil
        guard name != app.alternateIconName else { return }
        app.setAlternateIconName(name) { e in
            if let e { DispatchQueue.main.async { Perf.note("The icon of the Home Screen didn't change: \(e.localizedDescription)") } }
        }
    }

    private static let waiter = Waiter()
    private final class Waiter: NSObject {
        @objc func active() {
            NotificationCenter.default.removeObserver(self)
            HomeIcon.follow()
        }
    }

    // nil = the icon of the app (Indigo). A color of the user: the preset with the nearest hue; a gray: the classic icon
    static func icon(for hex: UInt32) -> String? {
        let c = hsb(hex)
        let exact = AccentPreset.all.first { $0.hex == hex }
        guard exact != nil || (c.s > 0.15 && c.b > 0.15) else { return nil }
        func far(_ p: AccentPreset) -> CGFloat {
            let d = abs(hsb(p.hex).h - c.h)
            return min(d, 1 - d)
        }
        guard let p = exact ?? AccentPreset.all.min(by: { far($0) < far($1) }), p.hex != SettingsStore.defaultAccent else { return nil }
        return "AppIcon" + p.name.replacingOccurrences(of: " ", with: "")
    }

    private static func hsb(_ hex: UInt32) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
        UIColor(hex: hex).getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        return (h, s, b)
    }
}
