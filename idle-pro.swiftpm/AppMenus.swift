import SwiftUI

// Everything the menu bar (and its keyboard shortcuts) can ask the app to do
enum AppCommand {
    case newFile, newFolder, openFolder, save, closeTab, share, nextTab, previousTab
    case indent, outdent, toggleComment
    case run, debug, visualize, stop, clearTerminal, goToError
    case debugContinue, stepOver, stepInto, stepOut, stepBack, reverseContinue
    case toggleExplorer, toggleTerminal, toggleSymbols, togglePDF, cheatSheet, settings, browser
    case showExplorer, showSearch, showDebugView, showProblems, quickOpen, goToLine, goBack, goForward
    case showExtensions, find, replace, findNext, findPrevious, saveAll
    
    func send() {
        NotificationCenter.default.post(name: .appCommand, object: self)
    }
}

extension Notification.Name {
    static let appCommand = Notification.Name("app.command")
}

// The iPadOS menu bar (the row that appears at the top of the screen, or when holding ⌘)
struct AppMenus: Commands {
    var body: some Commands {
        // App menu
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { AppCommand.settings.send() }
                .keyboardShortcut(",", modifiers: .command)
        }
        
        // File menu
        CommandGroup(replacing: .newItem) {
            Button("New File") { AppCommand.newFile.send() }
                .keyboardShortcut("n", modifiers: .command)
            Button("New Folder") { AppCommand.newFolder.send() }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("Open Folder…") { AppCommand.openFolder.send() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") { AppCommand.save.send() }
                .keyboardShortcut("s", modifiers: .command)
            Button("Save All") { AppCommand.saveAll.send() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Close Tab") { AppCommand.closeTab.send() }
                .keyboardShortcut("w", modifiers: .command)
            Divider()
            Button("Share…") { AppCommand.share.send() }
        }
        
        // Edit menu (Undo, Redo, Copy, Paste, Find… come from the system)
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Indent Lines") { AppCommand.indent.send() }
                .keyboardShortcut("]", modifiers: .command)
            Button("Outdent Lines") { AppCommand.outdent.send() }
                .keyboardShortcut("[", modifiers: .command)
            Button("Toggle Comment") { AppCommand.toggleComment.send() }
                .keyboardShortcut("/", modifiers: .command)
        }
        
        // Find and Replace: the find widget of the editor (the system find bar is off)
        CommandGroup(replacing: .textEditing) {
            Button("Find") { AppCommand.find.send() }
                .keyboardShortcut("f", modifiers: .command)
            Button("Replace") { AppCommand.replace.send() }
                .keyboardShortcut("f", modifiers: [.command, .option])
            Button("Find Next") { AppCommand.findNext.send() }
                .keyboardShortcut("g", modifiers: .command)
            Button("Find Previous") { AppCommand.findPrevious.send() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
        
        // The Format menu (bold, italic…) means nothing in a code editor
        CommandGroup(replacing: .textFormatting) { }
        
        // View menu
        CommandGroup(after: .toolbar) {
            Button("Explorer") { AppCommand.showExplorer.send() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button("Search") { AppCommand.showSearch.send() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Run and Debug") { AppCommand.showDebugView.send() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Extensions") { AppCommand.showExtensions.send() }
                .keyboardShortcut("x", modifiers: [.command, .shift])
            Button("Problems") { AppCommand.showProblems.send() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Divider()
            Button("Toggle Primary Side Bar") { AppCommand.toggleExplorer.send() }
                .keyboardShortcut("b", modifiers: .command)
            Button("Toggle Panel") { AppCommand.toggleTerminal.send() }
                .keyboardShortcut("j", modifiers: .command)
            Button("Toggle Secondary Side Bar") { AppCommand.togglePDF.send() }
                .keyboardShortcut("b", modifiers: [.command, .option])
            Button("Toggle Symbol Bar") { AppCommand.toggleSymbols.send() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Cheat Sheet") { AppCommand.cheatSheet.send() }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Browser") { AppCommand.browser.send() }
                .keyboardShortcut("/", modifiers: [.command, .option])
            Divider()
            Button("Next Tab") { AppCommand.nextTab.send() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { AppCommand.previousTab.send() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
        }
        
        // Go menu
        CommandMenu("Go") {
            Button("Back") { AppCommand.goBack.send() }
                .keyboardShortcut("-", modifiers: .control)
            Button("Forward") { AppCommand.goForward.send() }
                .keyboardShortcut("-", modifiers: [.control, .shift])
            Divider()
            Button("Go to File…") { AppCommand.quickOpen.send() }
                .keyboardShortcut("p", modifiers: .command)
            Button("Go to Line…") { AppCommand.goToLine.send() }
                .keyboardShortcut("g", modifiers: .control)
        }
        
        // Run menu
        CommandMenu("Run") {
            Button("Run") { AppCommand.run.send() }
                .keyboardShortcut("r", modifiers: .command)
            Button("Debug") { AppCommand.debug.send() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Visualize Step by Step") { AppCommand.visualize.send() }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Button("Stop") { AppCommand.stop.send() }
                .keyboardShortcut(".", modifiers: .command)
            Divider()
            Button("Continue") { AppCommand.debugContinue.send() }
                .keyboardShortcut("y", modifiers: [.command, .control])
            Button("Step Over") { AppCommand.stepOver.send() }
                .keyboardShortcut("'", modifiers: .command)
            // ⌘;: Step Into while the debugger is paused, otherwise the Testing chords (⌘; A, ⌘; F…), like VS Code
            Button("Step Into") { ExtraCommand.testChord.send() }
                .keyboardShortcut(";", modifiers: .command)
            Button("Step Out") { AppCommand.stepOut.send() }
                .keyboardShortcut(";", modifiers: [.command, .shift])
            Button("Step Back") { AppCommand.stepBack.send() }
            Button("Reverse Continue") { AppCommand.reverseContinue.send() }
            Divider()
            Button("Go to Error") { AppCommand.goToError.send() }
                .keyboardShortcut("e", modifiers: [.command, .option])
            Button("Clear Terminal") { AppCommand.clearTerminal.send() }
            // ⌘K: the terminal in use is cleared, otherwise it waits for the second key (Z: Zen Mode), like VS Code
            Button("⌘K, then Z (Zen Mode), ⌘I, ⌘S…") { ExtraCommand.layoutChord.send() }
                .keyboardShortcut("k", modifiers: .command)
        }
        
        // Help menu
        CommandGroup(replacing: .help) {
            Button("How to Use") { HowToPresenter.shared.shown = true }
            Button("Cheat Sheet") { AppCommand.cheatSheet.send() }
        }
    }
}
