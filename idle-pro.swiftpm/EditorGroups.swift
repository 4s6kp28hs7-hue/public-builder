import SwiftUI

// MARK: - Editor groups (the split editors of VS Code) and the editor layout
// The focused group works on ws.openNames / ws.activeName like before (run, outline, breadcrumbs,
// status bar follow it); the other groups keep their tabs here until they get the focus again.

enum EditorLayout: String, CaseIterable {
    case single, twoColumns, threeColumns, twoRows, grid

    var title: String {
        switch self {
        case .single: return "Single"
        case .twoColumns: return "Two Columns"
        case .threeColumns: return "Three Columns"
        case .twoRows: return "Two Rows"
        case .grid: return "Grid (2x2)"
        }
    }

    var count: Int {
        switch self {
        case .single: return 1
        case .twoColumns, .twoRows: return 2
        case .threeColumns: return 3
        case .grid: return 4
        }
    }
}

struct EditorGroupState: Identifiable, Equatable {
    let id: UUID
    var openNames: [String]
    var active: String?
    // the tabs that aren't files (Cheat Sheet, Keyboard Shortcuts, settings.json…), in any group
    var specials: [SpecialTab] = []
    var activeSpecial: SpecialTab?

    init(openNames: [String] = [], active: String? = nil) {
        id = UUID()
        self.openNames = openNames
        self.active = active
    }
}

extension ContentView {

    // Copies the tabs of the focused group (kept in the workspace) into its slot.
    // A group whose last editor was closed disappears, like in VS Code.
    // A group closes when you close its last tab; a group left empty by "Open to the Side"
    // stays (with the welcome page) until you close it or open something in it.
    func syncFocusedGroup() {
        guard groups.indices.contains(focusedGroup) else { return }
        var g = groups[focusedGroup]
        let hadTabs = !g.openNames.isEmpty
        if g.openNames != ws.openNames || g.active != ws.activeName
            || g.specials != specials || g.activeSpecial != activeSpecial {
            g.openNames = ws.openNames
            g.active = ws.activeName
            g.specials = specials
            g.activeSpecial = activeSpecial
            groups[focusedGroup] = g
        }
        let holdsSpecials = !specials.isEmpty
        if hadTabs && ws.openNames.isEmpty && groups.count > 1 && !holdsSpecials {
            removeGroup(focusedGroup)
        }
    }

    private func saveFocused() {
        guard groups.indices.contains(focusedGroup) else { return }
        groups[focusedGroup].openNames = ws.openNames
        groups[focusedGroup].active = ws.activeName
        groups[focusedGroup].specials = specials
        groups[focusedGroup].activeSpecial = activeSpecial
    }

    // The groups of the last time in this folder. The focused one is already in the workspace (its tabs)
    func restoreGroups() {
        guard let s = ws.savedGroups, groups.count == 1, s.groups.indices.contains(s.focused) else { return }
        var gs: [EditorGroupState] = []
        var at = 0
        for (i, list) in s.groups.enumerated() {
            if i == s.focused {
                at = gs.count
                var g = groups[0]
                g.openNames = ws.openNames
                g.active = ws.activeName
                gs.append(g)
            } else if !list.isEmpty {
                gs.append(EditorGroupState(openNames: list, active: list.contains(s.active[i]) ? s.active[i] : list[0]))
            }
        }
        guard gs.count > 1 else { return }
        groups = gs
        focusedGroup = at
        let l = EditorLayout(rawValue: s.layout) ?? .twoColumns
        editorLayout = l.count == gs.count ? l : (gs.count == 2 ? .twoColumns : (gs.count == 3 ? .threeColumns : .grid))
    }

    func saveGroups() {
        ws.saveGroups(Workspace.SavedGroups(layout: editorLayout.rawValue, focused: focusedGroup,
                                            groups: groups.indices.map { openNames(of: $0) },
                                            active: groups.indices.map { activeName(of: $0) ?? "" }))
    }

    // The special tabs of a group (the focused one keeps them in specials / activeSpecial)
    func specials(of i: Int) -> [SpecialTab] {
        i == focusedGroup ? specials : (groups.indices.contains(i) ? groups[i].specials : [])
    }

    func activeSpecial(of i: Int) -> SpecialTab? {
        i == focusedGroup ? activeSpecial : (groups.indices.contains(i) ? groups[i].activeSpecial : nil)
    }

    func hasSpecials(_ i: Int) -> Bool { !specials(of: i).isEmpty }

    // Shows the tabs of group i in the workspace
    private func load(_ i: Int) {
        focusedGroup = i
        let existing = Set(ws.names + ws.documents)   // text files and the others (PDFs, images…)
        var g = groups[i]
        g.openNames = g.openNames.filter { existing.contains($0) }
        if let a = g.active, !existing.contains(a) { g.active = g.openNames.last }
        groups[i] = g
        if specials != g.specials { specials = g.specials }
        if activeSpecial != g.activeSpecial { activeSpecial = g.activeSpecial }
        if ws.openNames != g.openNames { ws.openNames = g.openNames }
        if ws.activeName != g.active {
            if let a = g.active { ws.open(a) } else { ws.activeName = nil }
        }
    }

    func focusGroup(_ i: Int) {
        guard i != focusedGroup, groups.indices.contains(i) else { return }
        saveFocused()
        load(i)
    }

    // View › Editor Layout
    func setLayout(_ l: EditorLayout) {
        saveFocused()
        var gs = groups
        let n = l.count
        while gs.count < n {
            // a new group starts with the file you are on, like "Split Editor"
            let seed = ws.activeName
            gs.append(EditorGroupState(openNames: seed.map { [$0] } ?? [], active: seed))
        }
        if gs.count > n {
            // the editors of the groups that go away move to the last group that stays
            let moved = gs[n...].flatMap { $0.openNames }
            gs.removeLast(gs.count - n)
            for name in moved where !gs[n - 1].openNames.contains(name) {
                gs[n - 1].openNames.append(name)
            }
            if gs[n - 1].active == nil { gs[n - 1].active = gs[n - 1].openNames.first }
        }
        groups = gs
        editorLayout = l
        if focusedGroup >= n { load(n - 1) }
    }

    // ⌘\ — the file you are on opens in a new group on the right (or below, in rows)
    func splitEditor() {
        let next: EditorLayout?
        switch editorLayout {
        case .single: next = .twoColumns
        case .twoColumns: next = .threeColumns
        case .twoRows: next = .grid
        case .threeColumns, .grid: next = nil
        }
        guard let l = next else {
            ws.notice = "There are already \(editorLayout.count) editor groups: close one to split again."
            return
        }
        // the file (or the special tab) you are on moves to the new group (it isn't left open in both)
        let movingSpecial = activeSpecial
        let moving = movingSpecial == nil ? ws.activeName : nil
        let from = focusedGroup
        let before = groups.count
        setLayout(l)
        saveFocused()
        if let n = moving {
            removeTab(n, from: from)
            // only the last new group gets it (Two Rows → Grid adds two)
            for k in before..<max(before, groups.count - 1) { removeTab(n, from: k) }
        }
        if let s = movingSpecial {
            let t = l.count - 1
            groups[from].specials.removeAll { $0 == s }
            if groups[from].activeSpecial == s { groups[from].activeSpecial = groups[from].specials.last }
            for k in before..<groups.count { groups[k].openNames = []; groups[k].active = nil }
            if !groups[t].specials.contains(s) { groups[t].specials.append(s) }
            groups[t].activeSpecial = s
        }
        load(l.count - 1)
    }
    
    // takes a tab away from a group without closing the group (it may stay empty)
    private func removeTab(_ name: String, from i: Int) {
        guard groups.indices.contains(i) else { return }
        groups[i].openNames.removeAll { $0 == name }
        if groups[i].active == name { groups[i].active = groups[i].openNames.last }
    }

    func removeGroup(_ i: Int) {
        guard groups.count > 1, groups.indices.contains(i) else { return }
        let wasFocused = i == focusedGroup
        if !wasFocused { saveFocused() }
        groups.remove(at: i)
        editorLayout = layoutAfterRemoving(groups.count)
        if wasFocused {
            load(min(max(0, i - 1), groups.count - 1))
        } else if i < focusedGroup {
            focusedGroup -= 1
        }
    }
    
    // Rows stay rows, everything else goes back to columns
    private func layoutAfterRemoving(_ n: Int) -> EditorLayout {
        switch n {
        case 1: return .single
        case 2: return (editorLayout == .twoRows || editorLayout == .grid) ? .twoRows : .twoColumns
        default: return .threeColumns
        }
    }
    
    // Tabs of a group that is not focused
    func openNames(of i: Int) -> [String] {
        i == focusedGroup ? ws.openNames : (groups.indices.contains(i) ? groups[i].openNames : [])
    }

    func activeName(of i: Int) -> String? {
        i == focusedGroup ? ws.activeName : (groups.indices.contains(i) ? groups[i].active : nil)
    }

    func selectTab(_ name: String, in i: Int) {
        focusGroup(i)
        activate(name)
    }

    func closeTab(_ name: String, in i: Int) {
        closeTabs([name], in: i)
    }
    
    // Close / Close Others / Close All of a group: an emptied group goes away
    func closeTabs(_ names: [String], in i: Int) {
        if i == focusedGroup {
            names.forEach { ws.close($0) }
            return
        }
        guard groups.indices.contains(i) else { return }
        let gone = Set(names)
        groups[i].openNames.removeAll { gone.contains($0) }
        if let a = groups[i].active, gone.contains(a) { groups[i].active = groups[i].openNames.last }
        if groups[i].openNames.isEmpty && !hasSpecials(i) { removeGroup(i) }
    }
    
    // "Close Group": its editors close with it
    func closeGroup(_ i: Int) {
        guard groups.count > 1, groups.indices.contains(i) else { return }
        ws.flush()
        removeGroup(i)
    }
    
    // Dragging a tab onto another group moves it there
    func moveTab(_ name: String, from: Int, to: Int) {
        guard from != to, groups.indices.contains(from), groups.indices.contains(to) else { return }
        saveFocused()
        guard groups[from].openNames.contains(name) else { return }   // not a tab of that group (any text dropped)
        groups[from].openNames.removeAll { $0 == name }
        if groups[from].active == name { groups[from].active = groups[from].openNames.last }
        if !groups[to].openNames.contains(name) { groups[to].openNames.append(name) }
        groups[to].active = name
        groups[to].activeSpecial = nil
        let emptied = groups[from].openNames.isEmpty && groups[from].specials.isEmpty
        // reload what's in the workspace from the groups
        let target = to
        if emptied {
            groups.remove(at: from)
            editorLayout = layoutAfterRemoving(groups.count)
            load(from < target ? target - 1 : target)
        } else {
            load(target)
        }
    }

    // Files deleted (or renamed) disappear from the groups that are not in front
    func pruneGroups() {
        let existing = Set(ws.names + ws.documents)   // text files and the others (PDFs, images…)
        var changed = false
        var gs = groups
        for i in gs.indices where i != focusedGroup {
            let kept = gs[i].openNames.filter { existing.contains($0) }
            if kept != gs[i].openNames {
                gs[i].openNames = kept
                if let a = gs[i].active, !existing.contains(a) { gs[i].active = kept.last }
                changed = true
            }
        }
        guard changed else { return }
        groups = gs
        if let empty = groups.indices.first(where: { $0 != focusedGroup && groups[$0].openNames.isEmpty && groups[$0].specials.isEmpty }),
           groups.count > 1 {
            removeGroup(empty)
        }
    }
    
    // "Open to the Side": the file goes to the next group (a new one if needed)
    // "Open to the Side" (Explorer) and "Split Right" (tab): the file opens in the group next to
    // the one you're in (a new one if there's only one). If it was a tab of that group, it moves:
    // it's never left open in both.
    func openToSide(_ name: String, from: Int? = nil) {
        saveFocused()
        let src = from ?? focusedGroup
        guard groups.indices.contains(src) else { return }
        var target: Int
        if src + 1 < groups.count {
            target = src + 1                                   // the group on the right (or below)
        } else if groups.count < 3 && editorLayout != .twoRows {
            groups.append(EditorGroupState())                  // a new group on the right
            editorLayout = groups.count == 2 ? .twoColumns : .threeColumns
            target = groups.count - 1
        } else {
            target = src - 1                                   // no room: the one on the left
        }
        removeTab(name, from: src)
        if !groups[target].openNames.contains(name) { groups[target].openNames.append(name) }
        groups[target].active = name
        groups[target].activeSpecial = nil
        load(target)
    }

    // MARK: Special tabs (Cheat Sheet…) like the others: split, move, close

    // "Split Right" of a special tab
    func specialToSide(_ s: SpecialTab, from: Int) {
        saveFocused()
        guard groups.indices.contains(from) else { return }
        var target: Int
        if from + 1 < groups.count {
            target = from + 1
        } else if groups.count < 3 && editorLayout != .twoRows {
            groups.append(EditorGroupState())
            editorLayout = groups.count == 2 ? .twoColumns : .threeColumns
            target = groups.count - 1
        } else {
            target = from - 1
        }
        moveSpecial(s, from: from, to: target)
    }

    func moveSpecial(_ s: SpecialTab, from: Int, to: Int) {
        saveFocused()
        guard from != to, groups.indices.contains(from), groups.indices.contains(to) else { return }
        groups[from].specials.removeAll { $0 == s }
        if groups[from].activeSpecial == s { groups[from].activeSpecial = groups[from].specials.last }
        if !groups[to].specials.contains(s) { groups[to].specials.append(s) }
        groups[to].activeSpecial = s
        if groups[from].openNames.isEmpty && groups[from].specials.isEmpty && groups.count > 1 {
            groups.remove(at: from)
            editorLayout = layoutAfterRemoving(groups.count)
            load(from < to ? to - 1 : to)
        } else {
            load(to)
        }
    }

    func closeSpecial(_ s: SpecialTab, in i: Int) {
        if i == focusedGroup {
            closeSpecial(s)
        } else if groups.indices.contains(i) {
            groups[i].specials.removeAll { $0 == s }
            if groups[i].activeSpecial == s { groups[i].activeSpecial = groups[i].specials.last }
            if groups[i].openNames.isEmpty && groups[i].specials.isEmpty { removeGroup(i) }
        }
        browserTabClosed()
    }

    // a group left with no tab at all closes (like VS Code)
    func closeFocusedGroupIfEmpty() {
        if groups.count > 1 && ws.openNames.isEmpty && specials.isEmpty { removeGroup(focusedGroup) }
    }
}

// The split editors are saved at every change and found again at the next launch
struct GroupHooks: ViewModifier {
    let view: ContentView

    func body(content: Content) -> some View {
        content
            .onAppear { view.restoreGroups() }
            .onChange(of: view.ws.savedGroups) { _, _ in view.restoreGroups() }
            .onChange(of: view.groups) { _, _ in view.saveGroups() }
            .onChange(of: view.focusedGroup) { _, _ in view.saveGroups() }
            .onChange(of: view.editorLayout) { _, _ in view.saveGroups() }
    }
}
