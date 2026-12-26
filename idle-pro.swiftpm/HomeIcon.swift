import SwiftUI
import UIKit

// MARK: - The icon on the Home Screen in the accent color (asked by Tommaso on 26 Dec)
// The colored icons (icon/AppIcon<Name>.icon, made by tools/app_icons.py) are put in the app by tools/app_icon.sh.
// Indigo is the icon of the app, and there is a copy of it with the others (AppIconIndigo): from iPadOS 26.1 going back
// to the icon of the app (nil) can leave the old color on the Home Screen, while the Dock is right (seen by Tommaso on
// 26 Dec; developer.apple.com/forums/thread/809474). So after a color the classic icon is the copy, never nil. About and the loading screen always show the classic one.
// iPadOS tells the user every time the icon changes: only when it really changes, and a moment after the last color.

enum HomeIcon {
    private static var work: DispatchWorkItem?          // only on the main thread, like the settings

    private static var changing = false                 // one change at a time
    private static var repair = false

    // once, at the first launch with the copy: an icon left with the old color by nil (builds 158 and before)
    @MainActor static func repairOnce() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "homeIcon.repaired"), UIApplication.shared.supportsAlternateIcons else { return }
        d.set(true, forKey: "homeIcon.repaired")
        guard d.object(forKey: "set.accent") != nil, UIApplication.shared.alternateIconName == nil else { return }
        repair = true
        follow()
    }

    static func follow() {
        work?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated { apply() } }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    @MainActor private static func apply() {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons, !changing else { return }
        // not on screen now (a shortcut, a sync): when the app comes back
        guard app.applicationState == .active else {
            NotificationCenter.default.removeObserver(waiter)
            NotificationCenter.default.addObserver(waiter, selector: #selector(Waiter.active), name: UIApplication.didBecomeActiveNotification, object: nil)
            return
        }
        let s = SettingsStore.shared
        let accent = s.accentHex, follows = s.homeIconFollows
        var name = follows ? icon(for: accent) : nil
        if name == nil, repair || app.alternateIconName != nil { name = "AppIconIndigo" }
        repair = false
        guard name != app.alternateIconName else { return }
        changing = true
        app.setAlternateIconName(name) { e in
            DispatchQueue.main.async {
                changing = false
                if let e { Perf.note("The icon of the Home Screen didn't change: \(e.localizedDescription)") }
                // another color was picked in the meantime
                let s = SettingsStore.shared
                if s.accentHex != accent || s.homeIconFollows != follows { follow() }
            }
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
