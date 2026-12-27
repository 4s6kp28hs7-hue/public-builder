import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
    
    var hexValue: UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ x: CGFloat) -> UInt32 { UInt32(min(max(x, 0), 1) * 255 + 0.5) }
        return (c(r) << 16) | (c(g) << 8) | c(b)
    }
    
    // Mixes two colors given as hex (0 = a, 1 = b)
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func ch(_ x: UInt32, _ s: UInt32) -> Double { Double((x >> s) & 0xFF) }
        func m(_ s: UInt32) -> UInt32 { UInt32((ch(a, s) * (1 - t) + ch(b, s) * t).rounded()) << s }
        return m(16) | m(8) | m(0)
    }

    // Mixes the color with white (0 = same color, 1 = white)
    func softened(_ t: CGFloat) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: Double(r + (1 - r) * t), green: Double(g + (1 - g) * t), blue: Double(b + (1 - b) * t))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

struct AccentPreset: Identifiable {
    let name: String
    let hex: UInt32
    var id: String { name }
    
    static let all: [AccentPreset] = [
        AccentPreset(name: "Indigo", hex: 0x5B6CFF),          // the default one is the first; then around the color wheel
        AccentPreset(name: "Purple", hex: 0x9B5DE5),
        AccentPreset(name: "Pink", hex: 0xE5489B),
        AccentPreset(name: "Red", hex: 0xE5484D),
        AccentPreset(name: "Orange", hex: 0xF08A24),
        AccentPreset(name: "Yellow", hex: 0xD9A800),
        AccentPreset(name: "Green", hex: 0x2EA043),
        AccentPreset(name: "Teal", hex: 0x12A89D),
        AccentPreset(name: "VS Code Blue", hex: 0x0078D4)
    ]
}

// Workbench color themes, with the values of the real VS Code themes
// (extensions/theme-defaults/themes/dark_modern.json, dark_plus.json…)
struct AppBackground: Identifiable, Codable {
    let id: String
    let name: String
    // Chrome
    let titleBar: UInt32
    let titleFg: UInt32
    let activityBar: UInt32
    let activityFg: UInt32
    let activityInactive: UInt32
    let sideBar: UInt32
    let border: UInt32          // the 1 px lines between the parts
    let fg: UInt32              // standard text
    let descFg: UInt32          // secondary text
    // Editor
    let editor: UInt32
    let tabsBar: UInt32
    let tabActive: UInt32
    let tabInactive: UInt32
    let tabActiveFg: UInt32
    let tabInactiveFg: UInt32
    let lineNumber: UInt32
    let lineNumberActive: UInt32
    let lineHighlight: UInt32   // border of the cursor line
    let selection: UInt32
    // Panel / status bar
    let panel: UInt32
    let statusBar: UInt32
    let statusFg: UInt32
    let statusDebug: UInt32
    // Lists, inputs, widgets
    let input: UInt32
    let inputBorder: UInt32
    let widget: UInt32          // menus, command palette, suggest widget
    let widgetBorder: UInt32
    let listHover: UInt32
    let listInactiveSel: UInt32
    let listActiveSel: UInt32
    // Accent used by this theme when the accent color is left on "VS Code Blue"
    let accent: UInt32
    // Syntax colors that go with the theme (picked together with it; can be changed after)
    var syntax: String? = nil
    // custom themes: the parts (ThemeRegion) that follow the accent color; their own color is kept for when they stop
    var linked: [String]? = nil
    
    // Older names still used by some panels
    var card: UInt32 { editor }
    var glass: UInt32 { widget }
    var top: UInt32 { titleBar }
    var bottom: UInt32 { editor }
    
    // the built-in themes, then the ones made in Settings › Color theme › Custom
    static var all: [AppBackground] { builtIn + CustomThemes.shared.workbench }
    
    static let builtIn: [AppBackground] = [
        // The default theme of VS Code with the modern UI (floating cards): measured on VS Code 2026
        AppBackground(id: "dark2026", name: "Dark 2026",
                      titleBar: 0x121314, titleFg: 0xCCCCCC, activityBar: 0x191A1B, activityFg: 0xE4E4E4,
                      activityInactive: 0x8C8C8C, sideBar: 0x191A1B, border: 0x2A2B2C, fg: 0xCCCCCC,
                      descFg: 0x9D9D9D, editor: 0x121314, tabsBar: 0x202122, tabActive: 0x121314,
                      tabInactive: 0x202122, tabActiveFg: 0xFFFFFF, tabInactiveFg: 0x9D9D9D,
                      lineNumber: 0x6E7681, lineNumberActive: 0xCCCCCC, lineHighlight: 0x242526,
                      selection: 0x264F78, panel: 0x191A1B, statusBar: 0x121314, statusFg: 0xCCCCCC,
                      statusDebug: 0x0078D4, input: 0x202122, inputBorder: 0x2C2D2E, widget: 0x202122,
                      widgetBorder: 0x2C2D2E, listHover: 0x252627, listInactiveSel: 0x2C2D2E,
                      listActiveSel: 0x04395E, accent: 0x0078D4, syntax: "darkplus"),
        AppBackground(id: "darkmodern", name: "Dark Modern",
                      titleBar: 0x181818, titleFg: 0xCCCCCC, activityBar: 0x181818, activityFg: 0xD7D7D7,
                      activityInactive: 0x868686, sideBar: 0x181818, border: 0x2B2B2B, fg: 0xCCCCCC,
                      descFg: 0x9D9D9D, editor: 0x1F1F1F, tabsBar: 0x181818, tabActive: 0x1F1F1F,
                      tabInactive: 0x181818, tabActiveFg: 0xFFFFFF, tabInactiveFg: 0x9D9D9D,
                      lineNumber: 0x6E7681, lineNumberActive: 0xCCCCCC, lineHighlight: 0x282828,
                      selection: 0x264F78, panel: 0x181818, statusBar: 0x181818, statusFg: 0xCCCCCC,
                      statusDebug: 0x0078D4, input: 0x313131, inputBorder: 0x3C3C3C, widget: 0x202020,
                      widgetBorder: 0x454545, listHover: 0x2A2D2E, listInactiveSel: 0x37373D,
                      listActiveSel: 0x04395E, accent: 0x0078D4, syntax: "darkplus"),
        AppBackground(id: "darkplus", name: "Dark+",
                      titleBar: 0x3C3C3C, titleFg: 0xCCCCCC, activityBar: 0x333333, activityFg: 0xFFFFFF,
                      activityInactive: 0x858585, sideBar: 0x252526, border: 0x2B2B2B, fg: 0xCCCCCC,
                      descFg: 0xA0A0A0, editor: 0x1E1E1E, tabsBar: 0x252526, tabActive: 0x1E1E1E,
                      tabInactive: 0x2D2D2D, tabActiveFg: 0xFFFFFF, tabInactiveFg: 0x969696,
                      lineNumber: 0x858585, lineNumberActive: 0xC6C6C6, lineHighlight: 0x282828,
                      selection: 0x264F78, panel: 0x1E1E1E, statusBar: 0x007ACC, statusFg: 0xFFFFFF,
                      statusDebug: 0xCC6633, input: 0x3C3C3C, inputBorder: 0x3C3C3C, widget: 0x252526,
                      widgetBorder: 0x454545, listHover: 0x2A2D2E, listInactiveSel: 0x37373D,
                      listActiveSel: 0x04395E, accent: 0x007ACC, syntax: "darkplus"),
        AppBackground(id: "black", name: "Black",
                      titleBar: 0x000000, titleFg: 0xCCCCCC, activityBar: 0x000000, activityFg: 0xE0E0E0,
                      activityInactive: 0x7A7A7A, sideBar: 0x000000, border: 0x262626, fg: 0xCCCCCC,
                      descFg: 0x8F8F8F, editor: 0x0A0A0A, tabsBar: 0x000000, tabActive: 0x0A0A0A,
                      tabInactive: 0x000000, tabActiveFg: 0xFFFFFF, tabInactiveFg: 0x8F8F8F,
                      lineNumber: 0x5A5F66, lineNumberActive: 0xCCCCCC, lineHighlight: 0x1C1C1C,
                      selection: 0x264F78, panel: 0x000000, statusBar: 0x000000, statusFg: 0xCCCCCC,
                      statusDebug: 0x0078D4, input: 0x1A1A1A, inputBorder: 0x333333, widget: 0x141414,
                      widgetBorder: 0x3A3A3A, listHover: 0x1E2224, listInactiveSel: 0x2A2A30,
                      listActiveSel: 0x04395E, accent: 0x0078D4),
        AppBackground(id: "monokai", name: "Monokai",
                      titleBar: 0x1E1F1C, titleFg: 0xCCCCCC, activityBar: 0x272822, activityFg: 0xF8F8F2,
                      activityInactive: 0x8F908A, sideBar: 0x1E1F1C, border: 0x1E1F1C, fg: 0xF8F8F2,
                      descFg: 0x90908A, editor: 0x272822, tabsBar: 0x1E1F1C, tabActive: 0x272822,
                      tabInactive: 0x34352F, tabActiveFg: 0xFFFFFF, tabInactiveFg: 0xA0A09A,
                      lineNumber: 0x90908A, lineNumberActive: 0xC2C2BF, lineHighlight: 0x3E3D32,
                      selection: 0x49483E, panel: 0x1E1F1C, statusBar: 0x414339, statusFg: 0xF8F8F2,
                      statusDebug: 0x75715E, input: 0x414339, inputBorder: 0x414339, widget: 0x1E1F1C,
                      widgetBorder: 0x414339, listHover: 0x3E3D32, listInactiveSel: 0x414339,
                      listActiveSel: 0x75715E, accent: 0xA6E22E, syntax: "monokai"),
        AppBackground(id: "githubdark", name: "GitHub Dark",
                      titleBar: 0x010409, titleFg: 0x7D8590, activityBar: 0x0D1117, activityFg: 0xE6EDF3,
                      activityInactive: 0x7D8590, sideBar: 0x010409, border: 0x30363D, fg: 0xE6EDF3,
                      descFg: 0x7D8590, editor: 0x0D1117, tabsBar: 0x010409, tabActive: 0x0D1117,
                      tabInactive: 0x010409, tabActiveFg: 0xE6EDF3, tabInactiveFg: 0x7D8590,
                      lineNumber: 0x6E7681, lineNumberActive: 0xE6EDF3, lineHighlight: 0x161B22,
                      selection: 0x264F78, panel: 0x010409, statusBar: 0x0D1117, statusFg: 0x7D8590,
                      statusDebug: 0x1F6FEB, input: 0x0D1117, inputBorder: 0x30363D, widget: 0x161B22,
                      widgetBorder: 0x30363D, listHover: 0x15191F, listInactiveSel: 0x2D333B,
                      listActiveSel: 0x2D333B, accent: 0x1F6FEB, syntax: "github"),
        AppBackground(id: "onedark", name: "One Dark Pro",
                      titleBar: 0x21252B, titleFg: 0x9DA5B4, activityBar: 0x282C34, activityFg: 0xD7DAE0,
                      activityInactive: 0x6B717D, sideBar: 0x21252B, border: 0x181A1F, fg: 0xABB2BF,
                      descFg: 0x7F848E, editor: 0x282C34, tabsBar: 0x21252B, tabActive: 0x282C34,
                      tabInactive: 0x21252B, tabActiveFg: 0xD7DAE0, tabInactiveFg: 0x9DA5B4,
                      lineNumber: 0x495162, lineNumberActive: 0xABB2BF, lineHighlight: 0x2C313C,
                      selection: 0x3E4451, panel: 0x21252B, statusBar: 0x21252B, statusFg: 0x9DA5B4,
                      statusDebug: 0x4D78CC, input: 0x1D1F23, inputBorder: 0x181A1F, widget: 0x21252B,
                      widgetBorder: 0x181A1F, listHover: 0x2C313A, listInactiveSel: 0x323842,
                      listActiveSel: 0x2C313A, accent: 0x4D78CC, syntax: "onedark"),
        AppBackground(id: "dracula", name: "Dracula",
                      titleBar: 0x21222C, titleFg: 0xF8F8F2, activityBar: 0x343746, activityFg: 0xF8F8F2,
                      activityInactive: 0x6272A4, sideBar: 0x21222C, border: 0x191A21, fg: 0xF8F8F2,
                      descFg: 0x6272A4, editor: 0x282A36, tabsBar: 0x191A21, tabActive: 0x282A36,
                      tabInactive: 0x21222C, tabActiveFg: 0xF8F8F2, tabInactiveFg: 0x6272A4,
                      lineNumber: 0x6272A4, lineNumberActive: 0xF8F8F2, lineHighlight: 0x44475A,
                      selection: 0x44475A, panel: 0x21222C, statusBar: 0x191A21, statusFg: 0xF8F8F2,
                      statusDebug: 0xBD93F9, input: 0x282A36, inputBorder: 0x191A21, widget: 0x21222C,
                      widgetBorder: 0x191A21, listHover: 0x353746, listInactiveSel: 0x44475A,
                      listActiveSel: 0x44475A, accent: 0xBD93F9, syntax: "dracula"),
        AppBackground(id: "solarized", name: "Solarized Dark",
                      titleBar: 0x002C39, titleFg: 0x93A1A1, activityBar: 0x003847, activityFg: 0xEEE8D5,
                      activityInactive: 0x586E75, sideBar: 0x00212B, border: 0x003847, fg: 0x93A1A1,
                      descFg: 0x657B83, editor: 0x002B36, tabsBar: 0x00212B, tabActive: 0x002B36,
                      tabInactive: 0x004052, tabActiveFg: 0xEEE8D5, tabInactiveFg: 0x839496,
                      lineNumber: 0x586E75, lineNumberActive: 0x93A1A1, lineHighlight: 0x073642,
                      selection: 0x274642, panel: 0x00212B, statusBar: 0x00212B, statusFg: 0x93A1A1,
                      statusDebug: 0x2AA198, input: 0x003847, inputBorder: 0x003847, widget: 0x00212B,
                      widgetBorder: 0x0B4F5E, listHover: 0x003A47, listInactiveSel: 0x00394A,
                      listActiveSel: 0x005A6F, accent: 0x2AA198, syntax: "solarized"),
        AppBackground(id: "nord", name: "Nord",
                      titleBar: 0x2E3440, titleFg: 0xD8DEE9, activityBar: 0x2E3440, activityFg: 0xD8DEE9,
                      activityInactive: 0x7B88A1, sideBar: 0x2E3440, border: 0x3B4252, fg: 0xD8DEE9,
                      descFg: 0x7B88A1, editor: 0x2E3440, tabsBar: 0x2E3440, tabActive: 0x3B4252,
                      tabInactive: 0x2E3440, tabActiveFg: 0xECEFF4, tabInactiveFg: 0x8D97A8,
                      lineNumber: 0x4C566A, lineNumberActive: 0xD8DEE9, lineHighlight: 0x3B4252,
                      selection: 0x434C5E, panel: 0x2E3440, statusBar: 0x3B4252, statusFg: 0xD8DEE9,
                      statusDebug: 0x5E81AC, input: 0x3B4252, inputBorder: 0x3B4252, widget: 0x2E3440,
                      widgetBorder: 0x4C566A, listHover: 0x3B4252, listInactiveSel: 0x434C5E,
                      listActiveSel: 0x434C5E, accent: 0x88C0D0, syntax: "nord"),
        AppBackground(id: "tokyonight", name: "Tokyo Night",
                      titleBar: 0x16161E, titleFg: 0x787C99, activityBar: 0x16161E, activityFg: 0xA9B1D6,
                      activityInactive: 0x565F89, sideBar: 0x16161E, border: 0x101014, fg: 0xA9B1D6,
                      descFg: 0x565F89, editor: 0x1A1B26, tabsBar: 0x16161E, tabActive: 0x1A1B26,
                      tabInactive: 0x16161E, tabActiveFg: 0xC0CAF5, tabInactiveFg: 0x565F89,
                      lineNumber: 0x363B54, lineNumberActive: 0x737AA2, lineHighlight: 0x1E202E,
                      selection: 0x283457, panel: 0x16161E, statusBar: 0x16161E, statusFg: 0x787C99,
                      statusDebug: 0x3D59A1, input: 0x14141B, inputBorder: 0x0F0F14, widget: 0x16161E,
                      widgetBorder: 0x101014, listHover: 0x1C1D29, listInactiveSel: 0x1F2030,
                      listActiveSel: 0x202330, accent: 0x7AA2F7, syntax: "tokyonight"),
        AppBackground(id: "catppuccin", name: "Catppuccin Mocha",
                      titleBar: 0x11111B, titleFg: 0xCDD6F4, activityBar: 0x11111B, activityFg: 0xCBA6F7,
                      activityInactive: 0x6C7086, sideBar: 0x181825, border: 0x11111B, fg: 0xCDD6F4,
                      descFg: 0xA6ADC8, editor: 0x1E1E2E, tabsBar: 0x181825, tabActive: 0x1E1E2E,
                      tabInactive: 0x181825, tabActiveFg: 0xCDD6F4, tabInactiveFg: 0x6C7086,
                      lineNumber: 0x45475A, lineNumberActive: 0xB4BEFE, lineHighlight: 0x313244,
                      selection: 0x45475A, panel: 0x181825, statusBar: 0x11111B, statusFg: 0xCDD6F4,
                      statusDebug: 0xCBA6F7, input: 0x313244, inputBorder: 0x45475A, widget: 0x181825,
                      widgetBorder: 0x313244, listHover: 0x313244, listInactiveSel: 0x45475A,
                      listActiveSel: 0x45475A, accent: 0xCBA6F7, syntax: "catppuccin")
    ]
}

// Colors of the code (Settings › Syntax colors)
struct SyntaxTheme: Identifiable, Codable {
    let id: String
    let name: String
    let text: UInt32
    let keyword: UInt32
    let builtin: UInt32
    let function: UInt32
    let string: UInt32
    let number: UInt32
    let comment: UInt32
    let constant: UInt32
    let className: UInt32
    
    static var all: [SyntaxTheme] { builtIn + CustomThemes.shared.syntax }
    
    static let builtIn: [SyntaxTheme] = [
        SyntaxTheme(id: "darkplus", name: "Dark+", text: 0xE0E0E0, keyword: 0xC586C0, builtin: 0x4EC9B0,
                    function: 0xDCDCAA, string: 0xCE9178, number: 0xB5CEA8, comment: 0x6A9955,
                    constant: 0x569CD6, className: 0x4EC9B0),
        SyntaxTheme(id: "monokai", name: "Monokai", text: 0xF8F8F2, keyword: 0xF92672, builtin: 0x66D9EF,
                    function: 0xA6E22E, string: 0xE6DB74, number: 0xAE81FF, comment: 0x88846F,
                    constant: 0xAE81FF, className: 0xA6E22E),
        SyntaxTheme(id: "github", name: "GitHub Dark", text: 0xE6EDF3, keyword: 0xFF7B72, builtin: 0x79C0FF,
                    function: 0xD2A8FF, string: 0xA5D6FF, number: 0x79C0FF, comment: 0x8B949E,
                    constant: 0x79C0FF, className: 0xFFA657),
        SyntaxTheme(id: "onedark", name: "One Dark", text: 0xABB2BF, keyword: 0xC678DD, builtin: 0x56B6C2,
                    function: 0x61AFEF, string: 0x98C379, number: 0xD19A66, comment: 0x7F848E,
                    constant: 0xD19A66, className: 0xE5C07B),
        SyntaxTheme(id: "dracula", name: "Dracula", text: 0xF8F8F2, keyword: 0xFF79C6, builtin: 0x8BE9FD,
                    function: 0x50FA7B, string: 0xF1FA8C, number: 0xBD93F9, comment: 0x6272A4,
                    constant: 0xBD93F9, className: 0x8BE9FD),
        SyntaxTheme(id: "solarized", name: "Solarized", text: 0x93A1A1, keyword: 0x859900, builtin: 0x268BD2,
                    function: 0x268BD2, string: 0x2AA198, number: 0xD33682, comment: 0x586E75,
                    constant: 0xCB4B16, className: 0xB58900),
        SyntaxTheme(id: "nord", name: "Nord", text: 0xD8DEE9, keyword: 0x81A1C1, builtin: 0x88C0D0,
                    function: 0x88C0D0, string: 0xA3BE8C, number: 0xB48EAD, comment: 0x616E88,
                    constant: 0x81A1C1, className: 0x8FBCBB),
        SyntaxTheme(id: "tokyonight", name: "Tokyo Night", text: 0xA9B1D6, keyword: 0xBB9AF7, builtin: 0x2AC3DE,
                    function: 0x7AA2F7, string: 0x9ECE6A, number: 0xFF9E64, comment: 0x565F89,
                    constant: 0xFF9E64, className: 0x0DB9D7),
        SyntaxTheme(id: "catppuccin", name: "Catppuccin", text: 0xCDD6F4, keyword: 0xCBA6F7, builtin: 0xF38BA8,
                    function: 0x89B4FA, string: 0xA6E3A1, number: 0xFAB387, comment: 0x9399B2,
                    constant: 0xFAB387, className: 0xF9E2AF)
    ]
    
    static var current: SyntaxTheme {
        let id = SettingsStore.shared.syntaxThemeID
        return builtIn.first { $0.id == id } ?? CustomThemes.shared.syntax.first { $0.id == id } ?? builtIn[0]
    }
}

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    
    static let fontRange: ClosedRange<Double> = 11...24
    static let defaultFontSize: Double = 14
    
    // the accent of a new install: Indigo, between VS Code Blue and Purple (chosen by Tommaso on 15 Dec)
    static let defaultAccent: UInt32 = 0x5B6CFF
    @Published var accentHex: UInt32 {
        didSet {
            UserDefaults.standard.set(Int(accentHex), forKey: "set.accent")
            if accentHex != oldValue { HomeIcon.follow() }
            if background.linked?.isEmpty == false { reloadTheme() }       // some parts of the theme follow the accent
        }
    }
    @Published var backgroundID: String {
        didSet {
            UserDefaults.standard.set(backgroundID, forKey: "set.bg")
            background = SettingsStore.theme(backgroundID).resolved(accentHex)
            if let s = background.syntax, s != syntaxThemeID { syntaxThemeID = s }
        }
    }
    // The current workbench theme, kept ready: the interface reads its colors hundreds of times per frame
    private(set) var background: AppBackground = AppBackground.builtIn[0]
    
    // a custom theme was edited: the colors of the interface are read again
    func reloadTheme() {
        let id = backgroundID
        backgroundID = id            // set again: everything that follows the theme (also the editor) updates
    }
    
    static func theme(_ id: String) -> AppBackground {
        AppBackground.all.first { $0.id == id } ?? AppBackground.builtIn[0]
    }
    @Published var cheatEnabled: Bool { didSet { UserDefaults.standard.set(cheatEnabled, forKey: "set.cheat") } }
    @Published var pdfEnabled: Bool { didSet { UserDefaults.standard.set(pdfEnabled, forKey: "set.pdf") } }
    @Published var hideTerminalWhileTyping: Bool { didSet { UserDefaults.standard.set(hideTerminalWhileTyping, forKey: "set.hideTerm") } }
    @Published var pythonVersion: String { didSet { UserDefaults.standard.set(pythonVersion, forKey: "set.pyver") } }
    @Published var editorFontSize: Double { didSet { UserDefaults.standard.set(editorFontSize, forKey: "set.font") } }
    @Published var autocompleteEnabled: Bool { didSet { UserDefaults.standard.set(autocompleteEnabled, forKey: "set.autocomplete") } }
    @Published var syntaxThemeID: String { didSet { UserDefaults.standard.set(syntaxThemeID, forKey: "set.syntax") } }
    @Published var vizEnabled: Bool { didSet { UserDefaults.standard.set(vizEnabled, forKey: "set.viz") } }
    // Modern UI of VS Code: side bar, editor and panel as rounded cards with a gap between them
    @Published var modernLayout: Bool { didSet { UserDefaults.standard.set(modernLayout, forKey: "set.modern") } }
    // editor.guides.indentation of VS Code
    @Published var indentGuides: Bool { didSet { UserDefaults.standard.set(indentGuides, forKey: "set.guides") } }
    // editor.minimap.enabled, editor.stickyScroll.enabled, editor.bracketPairColorization.enabled
    @Published var minimap: Bool { didSet { UserDefaults.standard.set(minimap, forKey: "set.minimap") } }
    @Published var stickyScroll: Bool { didSet { UserDefaults.standard.set(stickyScroll, forKey: "set.sticky") } }
    @Published var bracketColors: Bool { didSet { UserDefaults.standard.set(bracketColors, forKey: "set.brackets") } }
    // the problems written at the end of the line, with the line colored (like the Error Lens extension of VS Code);
    // off: they stay in PROBLEMS and in the status bar
    @Published var inlineProblems: Bool { didSet { UserDefaults.standard.set(inlineProblems, forKey: "set.inlineProblems") } }
    // the gray code while you type, from a local model (InlineSuggestion.swift); inlineModel: "" = chosen by Idle Pro
    @Published var inlineSuggest: Bool { didSet { UserDefaults.standard.set(inlineSuggest, forKey: "set.inlineSuggest") } }
    @Published var inlineModel: String { didSet { UserDefaults.standard.set(inlineModel, forKey: "set.inlineModel") } }
    // the notification with Undo after deleting a file or a folder, and how many seconds it stays (0: until it is closed)
    // the icon on the Home Screen takes the accent color (HomeIcon.swift)
    @Published var homeIconFollows: Bool {
        didSet {
            UserDefaults.standard.set(homeIconFollows, forKey: "set.homeIcon")
            if homeIconFollows != oldValue { HomeIcon.follow() }
        }
    }
    @Published var undoDelete: Bool { didSet { UserDefaults.standard.set(undoDelete, forKey: "set.undoDelete") } }
    // the history of what is copied (Clipboard.swift), and how many texts it keeps
    @Published var clipboardHistory: Bool { didSet { UserDefaults.standard.set(clipboardHistory, forKey: "set.clipboardHistory") } }
    @Published var clipboardItems: Int { didSet { UserDefaults.standard.set(clipboardItems, forKey: "set.clipboardItems") } }
    // the bar of Esc, Tab, Ctrl and the arrows of a real terminal
    @Published var terminalKeyBar: TerminalKeyBar { didSet { UserDefaults.standard.set(terminalKeyBar.rawValue, forKey: "set.terminalKeyBar") } }
    @Published var undoSeconds: Int { didSet { UserDefaults.standard.set(undoSeconds, forKey: "set.undoSeconds") } }
    // the order of the files in Explorer (ExplorerOrder.swift)
    @Published var explorerSort: ExplorerSort { didSet { UserDefaults.standard.set(explorerSort.rawValue, forKey: "set.explorerSort") } }
    static let undoTimes = [5, 10, 20, 30, 60, 0]
    // Customize Layout (like VS Code): the parts of the window that can be hidden
    @Published var showMenuBar: Bool { didSet { UserDefaults.standard.set(showMenuBar, forKey: "set.showMenuBar") } }
    @Published var showActivityBar: Bool { didSet { UserDefaults.standard.set(showActivityBar, forKey: "set.showActivityBar") } }
    @Published var showStatusBar: Bool { didSet { UserDefaults.standard.set(showStatusBar, forKey: "set.showStatusBar") } }
    // where the parts are (WindowFrames.swift)
    @Published var sideBarRight: Bool { didSet { UserDefaults.standard.set(sideBarRight, forKey: "set.sideBarRight") } }
    @Published var panelPosition: PanelPosition { didSet { UserDefaults.standard.set(panelPosition.rawValue, forKey: "set.panelPosition") } }
    @Published var panelAlignment: PanelAlignment { didSet { UserDefaults.standard.set(panelAlignment.rawValue, forKey: "set.panelAlignment") } }
    @Published var centeredLayout: Bool { didSet { UserDefaults.standard.set(centeredLayout, forKey: "set.centeredLayout") } }
    @Published var quickInputCenter: Bool { didSet { UserDefaults.standard.set(quickInputCenter, forKey: "set.quickInputCenter") } }
    // density: the tabs of the editor (window.density.editorTabHeight of VS Code), and the lists with the bars
    @Published var compactTabs: Bool { didSet { UserDefaults.standard.set(compactTabs, forKey: "set.compactTabs") } }
    @Published var compactBars: Bool { didSet { UserDefaults.standard.set(compactBars, forKey: "set.compactBars") } }
    
    // the icons of the files and of the folders (FileIcons.swift)
    @Published var fileIcons: FileIconPrefs { didSet { if fileIcons != oldValue { fileIcons.save() } } }
    // the pointer of the AI at work: off, default, full (AgentShow.swift)
    @Published var aiCursor: AICursor { didSet { UserDefaults.standard.set(aiCursor.rawValue, forKey: "set.aiCursor") } }
    
    private init() {
        let d = UserDefaults.standard
        fileIcons = FileIconPrefs.load()
        aiCursor = AICursor(rawValue: d.string(forKey: "set.aiCursor") ?? "") ?? .normal
        let accent = UInt32(d.object(forKey: "set.accent") as? Int ?? Int(SettingsStore.defaultAccent))
        accentHex = accent
        let bg = d.string(forKey: "set.bg") ?? "dark2026"
        backgroundID = bg
        background = SettingsStore.theme(bg).resolved(accent)
        cheatEnabled = d.object(forKey: "set.cheat") as? Bool ?? true
        pdfEnabled = d.object(forKey: "set.pdf") as? Bool ?? true
        hideTerminalWhileTyping = d.object(forKey: "set.hideTerm") as? Bool ?? false
        pythonVersion = d.string(forKey: "set.pyver") ?? "0.26.4"
        editorFontSize = d.object(forKey: "set.font") as? Double ?? SettingsStore.defaultFontSize
        autocompleteEnabled = d.object(forKey: "set.autocomplete") as? Bool ?? true
        syntaxThemeID = d.string(forKey: "set.syntax") ?? "darkplus"
        vizEnabled = d.object(forKey: "set.viz") as? Bool ?? false
        modernLayout = d.object(forKey: "set.modern") as? Bool ?? true
        indentGuides = d.object(forKey: "set.guides") as? Bool ?? true
        minimap = d.object(forKey: "set.minimap") as? Bool ?? true
        stickyScroll = d.object(forKey: "set.sticky") as? Bool ?? true
        bracketColors = d.object(forKey: "set.brackets") as? Bool ?? true
        inlineProblems = d.object(forKey: "set.inlineProblems") as? Bool ?? true
        inlineSuggest = d.object(forKey: "set.inlineSuggest") as? Bool ?? true
        inlineModel = d.string(forKey: "set.inlineModel") ?? ""
        explorerSort = ExplorerSort(rawValue: d.string(forKey: "set.explorerSort") ?? "") ?? .name
        homeIconFollows = d.object(forKey: "set.homeIcon") as? Bool ?? true
        undoDelete = d.object(forKey: "set.undoDelete") as? Bool ?? true
        clipboardHistory = d.object(forKey: "set.clipboardHistory") as? Bool ?? true
        clipboardItems = d.object(forKey: "set.clipboardItems") as? Int ?? 50
        terminalKeyBar = TerminalKeyBar(rawValue: d.string(forKey: "set.terminalKeyBar") ?? "") ?? .keyboard
        undoSeconds = d.object(forKey: "set.undoSeconds") as? Int ?? 10
        showMenuBar = d.object(forKey: "set.showMenuBar") as? Bool ?? true
        showActivityBar = d.object(forKey: "set.showActivityBar") as? Bool ?? true
        showStatusBar = d.object(forKey: "set.showStatusBar") as? Bool ?? true
        sideBarRight = d.bool(forKey: "set.sideBarRight")
        panelPosition = PanelPosition(rawValue: d.string(forKey: "set.panelPosition") ?? "") ?? .bottom
        panelAlignment = PanelAlignment(rawValue: d.string(forKey: "set.panelAlignment") ?? "") ?? .center
        centeredLayout = d.bool(forKey: "set.centeredLayout")
        quickInputCenter = d.bool(forKey: "set.quickInputCenter")
        compactTabs = d.bool(forKey: "set.compactTabs")
        compactBars = d.bool(forKey: "set.compactBars")
    }
    

    
    func changeFont(_ delta: Double) {
        let r = SettingsStore.fontRange
        editorFontSize = min(max(editorFontSize + delta, r.lowerBound), r.upperBound)
    }
    
    func resetFont() { editorFontSize = SettingsStore.defaultFontSize }
}

// The whole app reads its colors from here, so changing the accent in Settings updates everything
enum Theme {
    static var blue: Color { Color(hex: SettingsStore.shared.accentHex) }
    static var lightBlue: Color { blue.softened(0.3) }
    static var uiBlue: UIColor { UIColor(hex: SettingsStore.shared.accentHex) }
    static var uiLightBlue: UIColor { UIColor(Color(hex: SettingsStore.shared.accentHex).softened(0.3)) }
    static var bg: AppBackground { SettingsStore.shared.background }
    static let errorRed = Color(hex: 0xF85149)
}

// MARK: - Workbench colors (VS Code names)

enum VS {
    private static var t: AppBackground { SettingsStore.shared.background }
    static var titleBar: Color { Color(hex: t.titleBar) }
    static var titleFg: Color { Color(hex: t.titleFg) }
    static var activityBar: Color { Color(hex: t.activityBar) }
    static var activityFg: Color { Color(hex: t.activityFg) }
    static var activityInactive: Color { Color(hex: t.activityInactive) }
    static var sideBar: Color { Color(hex: t.sideBar) }
    static var border: Color { Color(hex: t.border) }
    static var fg: Color { Color(hex: t.fg) }
    static var descFg: Color { Color(hex: t.descFg) }
    static var editor: Color { Color(hex: t.editor) }
    static var tabsBar: Color { Color(hex: t.tabsBar) }
    static var tabActive: Color { Color(hex: t.tabActive) }
    static var tabInactive: Color { Color(hex: t.tabInactive) }
    static var tabActiveFg: Color { Color(hex: t.tabActiveFg) }
    static var tabInactiveFg: Color { Color(hex: t.tabInactiveFg) }
    static var panel: Color { Color(hex: t.panel) }
    static var statusBar: Color { Color(hex: t.statusBar) }
    static var statusFg: Color { Color(hex: t.statusFg) }
    static var input: Color { Color(hex: t.input) }
    static var inputBorder: Color { Color(hex: t.inputBorder) }
    static var widget: Color { Color(hex: t.widget) }
    static var widgetBorder: Color { Color(hex: t.widgetBorder) }
    static var listHover: Color { Color(hex: t.listHover) }
    static var listInactiveSel: Color { Color(hex: t.listInactiveSel) }
    // the selected row (lists, palette, completion): with an accent picked in Settings it takes its tint
    static var listActiveSel: Color {
        let a = SettingsStore.shared.accentHex
        return a == 0x0078D4 ? Color(hex: t.listActiveSel) : Color(hex: Color.mix(t.sideBar, a, 0.38))
    }
    static var lineNumber: UIColor { UIColor(hex: t.lineNumber) }
    static var lineNumberActive: UIColor { UIColor(hex: t.lineNumberActive) }
    static var lineHighlight: UIColor { UIColor(hex: t.lineHighlight) }
    static var selection: UIColor { UIColor(hex: t.selection) }
    // The accent: the one picked in Settings (VS Code Blue by default)
    static var accent: Color {
        SettingsStore.shared.accentHex == 0x0078D4 ? Color(hex: t.accent) : Theme.blue
    }
    static var statusDebug: Color {
        SettingsStore.shared.accentHex == 0x0078D4 ? Color(hex: t.statusDebug) : Theme.blue
    }
    // the accent under the pointer (buttons): a bit darker, like VS Code's button.hoverBackground
    static var accentHover: Color { Color(hex: Color.mix(accentHex, 0x000000, 0.14)) }
    private static var accentHex: UInt32 {
        SettingsStore.shared.accentHex == 0x0078D4 ? t.accent : SettingsStore.shared.accentHex
    }
    // menus: the highlighted item
    static var menuSelection: Color { Color(hex: accentHex) }
    // toggles that are on (Aa, ab, .* of Search): the accent, transparent
    static var toggleOn: Color { Color(hex: accentHex) }
    static let link = Color(hex: 0x4DAAFC)
    static let errorFg = Color(hex: 0xF85149)
    static let warningFg = Color(hex: 0xCCA700)
    static let debugBlue = Color(hex: 0x75BEFF)
    static let debugGreen = Color(hex: 0x89D185)
    static let debugRed = Color(hex: 0xF48771)
    static let breakpoint = Color(hex: 0xE51400)
    
    // Modern UI: the cards and the gap between them
    static var modern: Bool { SettingsStore.shared.modernLayout }
    static let cardRadius: CGFloat = 8
    static let cardGap: CGFloat = 4
    
    // Sizes of the VS Code workbench (at 100% zoom), and the compact ones (Customize Layout › Density)
    private static var tight: Bool { SettingsStore.shared.compactBars }
    static var titleBarHeight: CGFloat { tight ? 30 : 35 }            // also the titles of the side bar and of the panel
    static var activityBarWidth: CGFloat { tight ? 36 : 48 }
    static var activityIcon: CGFloat { tight ? 18 : 24 }
    static var activityMark: CGFloat { tight ? 28 : 32 }              // the square behind the active icon
    static let tabHeight: CGFloat = 35                                // the headers of the windows
    static var editorTabHeight: CGFloat { SettingsStore.shared.compactTabs ? 22 : 35 }
    static let breadcrumbHeight: CGFloat = 22
    static var statusBarHeight: CGFloat { tight ? 20 : 22 }
    static var rowHeight: CGFloat { tight ? 18 : 22 }
    static let uiFont = Font.system(size: 13)
    static let smallFont = Font.system(size: 11)
    static let headerFont = Font.system(size: 11, weight: .bold)
}

// The mono font of VS Code on Apple devices (Menlo), with the system mono font as fallback
enum MonoFont {
    // Fonts are looked up once per size (UIFont(name:) is slow and the terminal asks for it on every line)
    private static var uiCache: [CGFloat: UIFont] = [:]
    private static var uiBoldCache: [CGFloat: UIFont] = [:]
    private static var fontCache: [CGFloat: Font] = [:]
    
    static func ui(_ size: CGFloat, bold: Bool = false) -> UIFont {
        if let f = bold ? uiBoldCache[size] : uiCache[size] { return f }
        let name = bold ? "Menlo-Bold" : "Menlo-Regular"
        let f = UIFont(name: name, size: size)
            ?? UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        if bold { uiBoldCache[size] = f } else { uiCache[size] = f }
        return f
    }
    
    static func font(_ size: CGFloat, bold: Bool = false) -> Font {
        if !bold, let f = fontCache[size] { return f }
        let f = Font(ui(size, bold: bold))
        if !bold { fontCache[size] = f }
        return f
    }
}
