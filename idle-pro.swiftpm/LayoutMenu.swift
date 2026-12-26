import SwiftUI

// MARK: - Customize Layout (the button with the two squares in the title bar, like VS Code)
// A panel at the top of the window, in the style of the Quick Input of VS Code: what to show of the window
// (menu bar, activity bar, side bars, panel, status bar), where the parts are (WindowFrames.swift), the density,
// Zen Mode and Centered Layout. It stays open while you switch things
// on and off; ↺ puts everything back as it was at the start, ✕ or a tap outside closes it.

extension ContentView {

    @ViewBuilder var layoutMenuOverlay: some View {
        if showLayoutMenu {
            ZStack(alignment: .top) {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closeLayoutMenu() }
                layoutMenuCard
                    .padding(.top, VS.titleBarHeight - 2)
            }
            .background {
                Button("") { closeLayoutMenu() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
            }
            .transition(.opacity)
            .agentWindow("customizeLayout", "Customize Layout") { closeLayoutMenu() }
        }
    }

    private var layoutMenuCard: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Customize Layout").font(.system(size: 13)).foregroundStyle(VS.fg)
                HStack(spacing: 2) {
                    Spacer()
                    ActionButton(icon: .discard, help: "Reset Layout", agentID: "customizeLayout.reset") { resetLayout() }
                    ActionButton(icon: .close, help: "Close", agentID: "customizeLayout.close") { closeLayoutMenu() }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            VS.border.frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    layoutVisibilityRows
                    layoutSeparator
                    layoutSideRows
                    layoutSeparator
                    layoutPanelRows
                    layoutSeparator
                    layoutAlignRows
                    layoutSeparator
                    layoutQuickRows
                    layoutSeparator
                    layoutDensityRows
                    layoutSeparator
                    layoutModeRows
                }
                .padding(6)
            }
            .frame(maxHeight: 670)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 560)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var layoutSideRows: some View {
        let right = settings.sideBarRight
        layoutChoice("side:left", .layoutSidebarLeft, "Left", !right, section: "Primary Side Bar Position") { setSideBarRight(false) }
        layoutChoice("side:right", .layoutSidebarRight, "Right", right) { setSideBarRight(true) }
    }

    @ViewBuilder private var layoutPanelRows: some View {
        ForEach(PanelPosition.allCases, id: \.self) { p in
            layoutChoice("position:" + p.rawValue, p.icon, p.title, settings.panelPosition == p,
                         section: p == .bottom ? "Panel Position" : nil) { setPanelPosition(p) }
        }
    }

    // for a panel at the side none is checked: choosing one brings it back to the bottom
    @ViewBuilder private var layoutAlignRows: some View {
        ForEach(PanelAlignment.allCases, id: \.self) { a in
            layoutChoice("align:" + a.rawValue, a.icon, a.title, settings.panelPosition.horizontal && settings.panelAlignment == a,
                         section: a == .left ? "Panel Alignment" : nil) { setPanelAlignment(a) }
        }
    }

    @ViewBuilder private var layoutQuickRows: some View {
        let center = settings.quickInputCenter
        layoutChoice("quickInput:top", .arrowUp, "Top", !center, section: "Quick Input Position") { settings.quickInputCenter = false }
        layoutChoice("quickInput:center", .debugBreakpointUnverified, "Center", center) { settings.quickInputCenter = true }
    }

    @ViewBuilder private var layoutDensityRows: some View {
        layoutRow(id: "compactTabs", icon: .layoutMenubar, title: "Compact Tabs", on: settings.compactTabs,
                  keys: [], section: "Density") { setCompactTabs(!settings.compactTabs) }
        layoutRow(id: "compactBars", icon: .listFlat, title: "Compact Lists and Bars", on: settings.compactBars,
                  keys: [], section: nil) { setCompactBars(!settings.compactBars) }
    }

    @ViewBuilder private var layoutModeRows: some View {
        layoutRow(id: "zenMode", icon: .target, title: "Zen Mode", on: zenSaved != nil,
                  keys: ["⌘", "K", "Z"], section: "Modes") { toggleZen() }
        layoutRow(id: "centered", icon: .layoutCentered, title: "Centered Layout", on: settings.centeredLayout,
                  keys: [], section: nil) { setCentered(!settings.centeredLayout) }
    }

    // one of a group: a tap chooses it
    private func layoutChoice(_ id: String, _ icon: CI, _ title: String, _ on: Bool, section: String? = nil,
                              action: @escaping () -> Void) -> some View {
        LayoutMenuRow(icon: icon, title: title, on: on, keys: [], section: section, action: action)
            .agentControl("customizeLayout." + id, id.replacingOccurrences(of: ":", with: ": "), role: "radio", selected: on, action: action)
    }

    // split in small pieces: long SwiftUI expressions are too slow for the compiler on the Intel runner
    @ViewBuilder private var layoutVisibilityRows: some View {
        layoutRow(id: "menuBar", icon: .layoutMenubar, title: "Menu Bar", on: settings.showMenuBar,
                  keys: [], section: "Visibility") { settings.showMenuBar.toggle() }
        layoutRow(id: "activityBar", icon: settings.sideBarRight ? .layoutActivitybarRight : .layoutActivitybarLeft, title: "Activity Bar", on: settings.showActivityBar,
                  keys: [], section: nil) { withAnimation(.easeInOut(duration: 0.15)) { settings.showActivityBar.toggle() } }
        layoutRow(id: "primarySideBar", icon: settings.sideBarRight ? .layoutSidebarRight : .layoutSidebarLeft, title: "Primary Side Bar", on: showSidebar,
                  keys: ["⌘", "B"], section: nil) { toggleSidebar() }
        layoutRow(id: "secondarySideBar", icon: settings.sideBarRight ? .layoutSidebarLeft : .layoutSidebarRight, title: "Secondary Side Bar", on: secondaryOpen,
                  keys: ["⌥", "⌘", "B"], section: nil) { toggleSecondarySideBar() }
        layoutRow(id: "panel", icon: .layoutPanel, title: "Panel", on: showPanel,
                  keys: ["⌘", "J"], section: nil) { togglePanel(panelTab) }
        layoutRow(id: "statusBar", icon: .layoutStatusbar, title: "Status Bar", on: settings.showStatusBar,
                  keys: [], section: nil) { withAnimation(.easeInOut(duration: 0.15)) { settings.showStatusBar.toggle() } }
    }

    // the same switches in Settings › Layout
    var settingsLayoutRows: [SettingsLayoutRow] {
        [SettingsLayoutRow(id: "menuBar", icon: .layoutMenubar, title: "Menu Bar", keys: "", on: settings.showMenuBar) {
            settings.showMenuBar.toggle()
         },
         SettingsLayoutRow(id: "activityBar", icon: .layoutActivitybarLeft, title: "Activity Bar", keys: "", on: settings.showActivityBar) {
            settings.showActivityBar.toggle()
         },
         SettingsLayoutRow(id: "primarySideBar", icon: .layoutSidebarLeft, title: "Primary Side Bar", keys: "⌘B", on: showSidebar) {
            toggleSidebar()
         },
         SettingsLayoutRow(id: "secondarySideBar", icon: .layoutSidebarRight, title: "Secondary Side Bar", keys: "⌥⌘B", on: secondaryOpen) {
            toggleSecondarySideBar()
         },
         SettingsLayoutRow(id: "panel", icon: .layoutPanel, title: "Panel", keys: "⌘J", on: showPanel) {
            togglePanel(panelTab)
         },
         SettingsLayoutRow(id: "statusBar", icon: .layoutStatusbar, title: "Status Bar", keys: "", on: settings.showStatusBar) {
            settings.showStatusBar.toggle()
         },
         SettingsLayoutRow(id: "zenMode", icon: .target, title: "Zen Mode", keys: "⌘K Z", on: zenSaved != nil) {
            toggleZen()
         }]
    }

    private var layoutSeparator: some View {
        VS.border.frame(height: 1).padding(.vertical, 4).padding(.horizontal, 4)
    }

    private func layoutRow(id: String, icon: CI, title: String, on: Bool, keys: [String], section: String?,
                           action: @escaping () -> Void) -> some View {
        LayoutMenuRow(icon: icon, title: title, on: on, keys: keys, section: section, action: action)
            .agentToggle("customizeLayout.\(id)", title, isOn: Binding(get: { on }, set: { _ in action() }))
    }

    // the AI panel under the robot / logo of the title bar
    @ViewBuilder var aiMenuOverlay: some View {
        if showAIMenu {
            AIHubMenu {
                withAnimation(.easeOut(duration: 0.12)) { showAIMenu = false }
            }
            .transition(.opacity)
            .agentWindow("aiPanel", "AI connector") { showAIMenu = false }
        }
    }

    func closeLayoutMenu() {
        withAnimation(.easeOut(duration: 0.12)) { showLayoutMenu = false }
    }

    // the secondary side bar: closes it, or opens it with the chats (and the preview that was there)
    func toggleSecondarySideBar() {
        if secondaryOpen {
            previewWasOpen = showPreview
            withAnimation(.easeInOut(duration: 0.15)) {
                showChat = false; showPreview = false
            }
        } else {
            if previewWasOpen && LivePreview.shared.path != nil { showPreview = true }
            previewWasOpen = false
            openChat()
        }
    }

    // Reset Layout: everything shown and in its place, like a new install
    func resetLayout() {
        withAnimation(.easeInOut(duration: 0.15)) {
            settings.showMenuBar = true
            settings.showActivityBar = true
            settings.showStatusBar = true
            settings.sideBarRight = false
            settings.panelPosition = .bottom
            settings.panelAlignment = .center
            settings.quickInputCenter = false
            settings.compactTabs = false
            settings.compactBars = false
            settings.centeredLayout = false
            centeredRatio = ContentView.centeredDefault
            if zenSaved != nil { toggleZen() }
            showSidebar = !narrow
        }
    }
}

// One row: the icon, the title with ✓ when it is shown, the keys, the name of the group on the right
struct LayoutMenuRow: View {
    let icon: CI
    let title: String
    let on: Bool
    let keys: [String]
    let section: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Codicon(icon, size: 16)
                Text(title).font(.system(size: 13)).foregroundStyle(VS.fg)
                if on { Codicon(.check, size: 14) }
                Spacer(minLength: 8)
                keyChips
                if let s = section {
                    Text(s).font(.system(size: 12)).foregroundStyle(VS.descFg)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(hover ? VS.listActiveSel.opacity(0.6) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    private var keyChips: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                Text(k)
                    .font(.system(size: 11))
                    .foregroundStyle(VS.fg)
                    .frame(minWidth: 18, minHeight: 18)
                    .padding(.horizontal, 2)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(VS.widgetBorder, lineWidth: 1))
            }
        }
    }
}
