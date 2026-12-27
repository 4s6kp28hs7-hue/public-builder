import Foundation

// MARK: - What's New (About › What's New, Help › What's New)
// The newest first, in short sentences for who uses the app. A build that brings something the user can see adds a
// block at the top; the oldest ones go away (about 8 stay).

struct WhatsNew: Identifiable {
    let build: Int
    let title: String
    let lines: [String]
    var id: Int { build }

    static let all: [WhatsNew] = [
        WhatsNew(build: 163, title: "A real SSH terminal", lines: [
            "Connect to a computer and a real terminal opens next to the one of Run: vim, htop, tmux and Claude Code work.",
            "A bar with Esc, Tab, Ctrl, arrows and symbols. Settings › Layout says when it is shown.",
            "With tmux on the computer, what is running is found again after you leave the app.",
            "While you are connected, + asks whether to open an SSH terminal or a Python one."]),
        WhatsNew(build: 162, title: "MCP servers and formulas", lines: [
            "The chat can use tools on the internet: Settings › AI › MCP Servers. A few are ready to add, or write an address.",
            "You are asked before each new tool, and the chat says which server was used.",
            "Servers can have a token or a sign-in. Tokens stay in the Keychain.",
            "Formulas written in LaTeX are drawn in the chat, in notebooks and in the preview of Markdown files."]),
        WhatsNew(build: 161, title: "Skills", lines: [
            "Teach the AI how to do a task your way: Settings › AI › Skills.",
            "The AI chooses the right skill by itself, or you choose it with / or + in the chat.",
            "Five are ready: code review, debugging, explanations for students, tests, and one that creates skills.",
            "Import a skill from a folder, a SKILL.md or a zip: you see what is in it first."]),
        WhatsNew(build: 159, title: "Nothing in the way", lines: [
            "When the AI starts to work, Settings and the other windows left open close by themselves.",
            "Going back to the classic color also changes the icon on the Home Screen.",
            "About has the dark colors of the rest of the app."]),
        WhatsNew(build: 158, title: "Your color, also outside", lines: [
            "The icon on the Home Screen takes the accent color. You can turn it off in Settings › Appearance.",
            "A new About, with What's New and all the credits in their own page.",
            "Sticky Scroll no longer covers the start of the next function."]),
        WhatsNew(build: 157, title: "A new icon", lines: [
            "A new icon made of glass, and the new logo in the title bar and on the start page."]),
        WhatsNew(build: 156, title: "Faster in long files", lines: [
            "Typing in long files with docstrings is lighter.",
            "The number of errors counts only the open folder.",
            "The local AI leaves the memory sooner on iPads with little of it."]),
        WhatsNew(build: 155, title: "Safer notebooks", lines: [
            "A notebook that can't be read is never changed: you can open it as text and fix it.",
            "Tags, attachments and the outputs that aren't shown stay in the file.",
            "Only the tabs of the panel that don't fit go in the … menu."]),
        WhatsNew(build: 152, title: "Git", lines: [
            "Switching branch never writes over a file that was just changed.",
            "A stash keeps the name you give it, and never writes over your changes."]),
        WhatsNew(build: 149, title: "Your layout", lines: [
            "The side bar on the left or on the right, the panel on any side, compact lists and tabs, a centered editor: all in Customize Layout."]),
        WhatsNew(build: 142, title: "Explorer in your order", lines: [
            "Sort the files by name, by date, or move them where you want."]),
        WhatsNew(build: 141, title: "Shortcuts and Siri", lines: [
            "29 actions for the Shortcuts app: run a file, ask the local AI, commit and more."])
    ]
}
